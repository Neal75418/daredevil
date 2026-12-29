import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/market_dataset.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/exceptions/error_kind.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/core/utils/market_day_finality.dart';
import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/market_day_fetch_ledger.dart';
import 'package:daredevil/data/repositories/shareholding_repository.dart';
import 'package:daredevil/domain/repositories/institutional_repository.dart';
import 'package:daredevil/domain/repositories/price_repository.dart';
import 'package:daredevil/domain/repositories/trading_repository.dart';

/// 回補窗起點：[today] 往回 [ApiConfig.tradingBackfillLookbackDays] 個日曆天
/// （不含時分秒；[today] 不必先正規化）。
DateTime refetchWindowStart(DateTime today) {
  final todayDay = DateTime(today.year, today.month, today.day);
  return DateTime(
    todayDay.year,
    todayDay.month,
    todayDay.day - ApiConfig.tradingBackfillLookbackDays,
  );
}

/// 重抓候選日：早於台北今天、不早於追蹤起始日、在回補窗（日曆天）內的
/// 交易日，新→舊。當天的資料交給每日路徑，避免同一輪用歷史端點再抓一次。
List<DateTime> refetchCandidateDays({
  required DateTime today,
  required DateTime trackingSince,
}) {
  final todayDay = DateTime(today.year, today.month, today.day);
  final windowStart = refetchWindowStart(todayDay);
  final since = DateTime(
    trackingSince.year,
    trackingSince.month,
    trackingSince.day,
  );
  final from = since.isAfter(windowStart) ? since : windowStart;
  return [
    for (
      var d = DateTime(todayDay.year, todayDay.month, todayDay.day - 1);
      !d.isBefore(from);
      d = DateTime(d.year, d.month, d.day - 1)
    )
      if (TaiwanCalendar.isTradingDay(d)) d,
  ];
}

String _key(String dataset, String market, DateTime day) =>
    '$dataset|$market|${DateContext.formatYmd(day)}';

/// 每組（資料集, 市場）要重抓的日子：候選日中沒有定案狀態列者（含完全
/// 沒有狀態列），每組最多 [maxPerGroup] 天，取最新的。
Map<FinalityGroup, List<DateTime>> selectRefetchDays({
  required List<DateTime> candidateDays,
  required List<MarketDayFetchEntry> fetches,
  required int maxPerGroup,
}) {
  final fetchedAt = {
    for (final f in fetches) _key(f.dataset, f.market, f.date): f.fetchedAt,
  };
  return {
    for (final g in finalityGroups)
      g: [
        for (final day in candidateDays)
          if (!_isFinal(fetchedAt[_key(g.dataset.code, g.market, day)], day))
            day,
      ].take(maxPerGroup).toList(),
  };
}

bool _isFinal(DateTime? fetchedAt, DateTime day) =>
    fetchedAt != null &&
    isFetchFinal(dataDate: day, fetchedAtTaipei: fetchedAt);

/// 一次重抓的結果（進更新日誌與 UpdateResult）
class RefetchSummary {
  final Map<FinalityGroup, int> attempted = {};
  final Map<FinalityGroup, int> finalized = {};

  /// 超過每輪上限、留給下一輪的天數
  final Map<FinalityGroup, int> deferred = {};

  /// 沒抓成的日子，依（資料集, 市場）分組：同一組每一天通常是同一個原因
  final Map<FinalityGroup, List<String>> errorsByGroup = {};
  List<String> get errors => [for (final e in errorsByGroup.values) ...e];

  /// 追蹤起始日以後、已超出回補窗仍未定案的（資料集/市場 日期）
  final List<String> staleOutOfWindow = [];
  Object? rateLimitError;

  /// 因限流、網路錯誤或網址不存在而中止的那一天；沒有中止時為 null。
  ///
  /// 只記第一次發生的（`??=`），已有值就不覆寫。呼叫端（`tool/
  /// refetch_market_days.dart` 的 `computeNotAttempted`）用它直接標出
  /// 「哪一天沒抓完」，不再從 [attempted] 次數回推——次數推算在中止發生於
  /// 候選範圍內最舊那一天時會失準（`attempted == days.length`，看起來像
  /// 「全部嘗試完畢」，但那一天其實沒有成功）。
  ///
  /// 法人的兩個市場可能停在不同天：一天一天由新到舊輪流抓，第一次就是較新的
  /// 那天，從那天往回重跑兩邊沒抓完的都在範圍內。⚠️ 每輪更新的
  /// [MarketDayRefetcher.refetchPending] 依序抓好幾個資料集，沒有這個保證。
  ///
  /// 語意是「第一個沒抓完的日子」：價格的平盤價限流發生在已定案的那天時，
  /// 那天已抓完，這裡記的是清單上下一個要抓的日子（days 新→舊，即更舊的
  /// 那天；沒有就 null）。
  DateTime? stoppedAt;

  bool get rateLimited => rateLimitError != null;

  String toLogLine() {
    final parts = [
      for (final g in finalityGroups)
        if ((attempted[g] ?? 0) > 0 || (deferred[g] ?? 0) > 0)
          '${g.dataset.code}/${g.market} ${finalized[g] ?? 0}/${attempted[g] ?? 0}${(deferred[g] ?? 0) > 0 ? '（剩 ${deferred[g]} 天）' : ''}',
    ];
    return '未定案重抓: ${parts.isEmpty ? '無' : parts.join(', ')}'
        '${errors.isEmpty ? '' : '；失敗 ${errors.length}'}'
        '${rateLimited ? '；限流中止' : ''}';
  }
}

/// 重抓未定案的日子（spec §4.5(b)）
///
/// 每輪更新在當日路徑與既有回補之後執行；修復工具以 [refetchRange] 重用
/// 同一套抓取邏輯。每個抓取都傳 [MarketDayFetchLedger]，由 repository 在
/// 寫入時回報，這裡只負責挑日子與依序呼叫。
class MarketDayRefetcher {
  MarketDayRefetcher({
    required AppDatabase database,
    required IPriceRepository priceRepository,
    IInstitutionalRepository? institutionalRepository,
    ITradingRepository? tradingRepository,
    ShareholdingRepository? shareholdingRepository,
    this.callDelay = const Duration(
      milliseconds: ApiConfig.finalityRefetchCallDelayMs,
    ),
  }) : _db = database,
       _priceRepo = priceRepository,
       _institutionalRepo = institutionalRepository,
       _tradingRepo = tradingRepository,
       _shareholdingRepo = shareholdingRepository;

  /// app_settings key：第一次執行更新的台北日期，之後不再變動
  static const String trackingSinceKey = 'finality_tracking_since';

  final AppDatabase _db;
  final IPriceRepository _priceRepo;
  final IInstitutionalRepository? _institutionalRepo;
  final ITradingRepository? _tradingRepo;
  final ShareholdingRepository? _shareholdingRepo;
  final Duration callDelay;

  Future<RefetchSummary> refetchPending({
    required DateTime today,
    required MarketDayFetchLedger ledger,
  }) async {
    final todayDay = DateContext.normalize(today);
    final sinceRaw = await _db.getOrInitSetting(
      trackingSinceKey,
      DateContext.formatYmd(todayDay),
    );
    var since = DateTime.tryParse(sinceRaw);
    if (since == null) {
      // 設定值損壞（非預期手動編輯／舊版格式）：解析失敗不能讓每一輪都
      // 拋例外失敗，修復成今天（原值已不可用，不算違反「已存在不覆寫」）、
      // 本輪視為沒有候選日，下一輪起照常追蹤。
      AppLogger.warning(
        'MarketDayRefetcher',
        'finality_tracking_since 格式錯誤（$sinceRaw），重設為今天',
      );
      since = todayDay;
      await _db.setSetting(trackingSinceKey, DateContext.formatYmd(todayDay));
    }
    final candidates = refetchCandidateDays(
      today: todayDay,
      trackingSince: since,
    );
    final summary = RefetchSummary();
    final fetches = await _db.getMarketDayFetchesSince(since);

    // 追蹤起始日以後、已滑出回補窗仍未定案（含完全沒有狀態列）的日子：
    // 這些資料會一直停在初值，必須看得見。只記 warning、不進 errors——
    // 它們不會自己消失，進 errors 會讓之後每一輪 launchd 都 exit 1。
    final windowStart = refetchWindowStart(todayDay);
    final outOfWindow = <DateTime>[
      for (
        var d = DateTime(
          windowStart.year,
          windowStart.month,
          windowStart.day - 1,
        );
        !d.isBefore(since);
        d = DateTime(d.year, d.month, d.day - 1)
      )
        if (TaiwanCalendar.isTradingDay(d)) d,
    ];
    const noCap = 1 << 30;
    for (final e in selectRefetchDays(
      candidateDays: outOfWindow,
      fetches: fetches,
      maxPerGroup: noCap,
    ).entries) {
      for (final d in e.value) {
        summary.staleOutOfWindow.add(
          '${e.key.dataset.code}/${e.key.market} ${DateContext.formatYmd(d)}',
        );
      }
    }
    if (summary.staleOutOfWindow.isNotEmpty) {
      // 這些日子會一直留著，只印筆數與前 10 筆，避免日誌行無限變長
      final list = summary.staleOutOfWindow;
      AppLogger.warning(
        'MarketDayRefetcher',
        '超出回補窗仍未定案 ${list.length} 筆（會停在初值，需用 '
            'tool/refetch_market_days.dart 修）: ${list.take(10).join(', ')}'
            '${list.length > 10 ? ' …' : ''}',
      );
    }

    final plan = selectRefetchDays(
      candidateDays: candidates,
      fetches: fetches,
      maxPerGroup: ApiConfig.finalityRefetchMaxDaysPerRun,
    );
    // 超過每輪上限、留給下一輪的天數（進摘要）
    final all = selectRefetchDays(
      candidateDays: candidates,
      fetches: fetches,
      maxPerGroup: noCap,
    );
    for (final g in finalityGroups) {
      summary.deferred[g] = (all[g]?.length ?? 0) - (plan[g]?.length ?? 0);
    }
    await _execute(plan, ledger, summary);
    return summary;
  }

  /// 修復工具用：[from]～[to] 的交易日不論狀態一律重抓，不受每輪上限、
  /// 回補窗與追蹤起始日限制。法人兩個市場都抓，[market] 被忽略。
  Future<RefetchSummary> refetchRange({
    required MarketDataset dataset,
    required String market,
    required DateTime from,
    required DateTime to,
    required MarketDayFetchLedger ledger,
  }) async {
    final days = <DateTime>[
      for (
        var d = DateContext.normalize(to);
        !d.isBefore(DateContext.normalize(from));
        d = DateTime(d.year, d.month, d.day - 1)
      )
        if (TaiwanCalendar.isTradingDay(d)) d,
    ];
    final plan = <FinalityGroup, List<DateTime>>{
      if (dataset == MarketDataset.institutional) ...{
        (dataset: dataset, market: MarketCode.twse): days,
        (dataset: dataset, market: MarketCode.tpex): days,
      } else
        (dataset: dataset, market: market): days,
    };
    final summary = RefetchSummary();
    await _execute(plan, ledger, summary);
    return summary;
  }

  Future<void> _execute(
    Map<FinalityGroup, List<DateTime>> plan,
    MarketDayFetchLedger ledger,
    RefetchSummary summary,
  ) async {
    // M6：repository 未注入不是錯誤（呼叫端刻意精簡依賴），但被略過的
    // 資料集必須看得見，否則「這組一直不定案」會被誤判成別的原因。只在
    // 本次 _execute（即一輪重抓）記一次，不逐天重複洗版。
    final skipped = <String>[
      if (_institutionalRepo == null) '法人',
      if (_tradingRepo == null) '當沖/融資券',
      if (_shareholdingRepo == null) '外資持股',
    ];
    if (skipped.isNotEmpty) {
      AppLogger.warning(
        'MarketDayRefetcher',
        '本輪未注入以下 repository，略過對應資料集的未定案重抓: ${skipped.join('、')}',
      );
    }

    var calls = 0;
    // [fetch] 回 `MarketDayBackfillResult`（價格）時另看平盤價狀態；其他
    // 資料集的回傳值不看。用 dynamic 而不改七個呼叫點的閉包型別。
    Future<_AttemptOutcome> attempt(
      FinalityGroup group,
      DateTime day,
      Future<dynamic> Function() fetch,
    ) async {
      if (calls > 0) await Future<void>.delayed(callDelay);
      calls++;
      summary.attempted[group] = (summary.attempted[group] ?? 0) + 1;
      final label =
          '${marketNameZh(group.market)}${group.dataset.label} '
          '${DateContext.formatYmd(day)}';
      void fail(String message, [Object? error]) {
        // 更新結果同一組只列第一天，每一天的原因留在日誌
        AppLogger.warning('MarketDayRefetcher', message, error);
        (summary.errorsByGroup[group] ??= []).add(message);
      }

      BasePriceStatus? basePrice;
      try {
        final result = await fetch();
        if (result is MarketDayBackfillResult) basePrice = result.basePrice;
      } on RateLimitException catch (e) {
        summary.rateLimitError = e;
        summary.stoppedAt ??= day;
        return _AttemptOutcome.rateLimitAbort;
      } on NetworkException catch (e) {
        // 網路異常：單一（資料集, 市場, 日）失敗不代表整輪都會失敗（可能是
        // 該日 4xx／逾時，executeRequest 不會重試）。只停這一組之後的天數，
        // 其餘組別照常執行；下一輪自然再試（spec §6）
        fail('$label: ${describeFailure(e)}', e);
        summary.stoppedAt ??= day;
        return _AttemptOutcome.groupStop;
      } on Exception catch (e) {
        fail('$label: ${describeFailure(e)}', e);
        // 網址不存在：這組的每一天都是同一個網址，再打也一樣
        if (isMissingEndpoint(e)) {
          summary.stoppedAt ??= day;
          return _AttemptOutcome.groupStop;
        }
      }
      var finalizedToday = false;
      // 🚨 M1：有回報不等於已定案——回報只代表這次寫入達到覆蓋率門檻，
      // 定案仍要看抓取時間是否晚於資料日（isFetchFinal，spec §4.1）。
      // 同日抓到的初值即使覆蓋率達標也可能被稽核更正。
      final done = ledger.recorded.any(
        (r) =>
            r.dataset == group.dataset &&
            r.market == group.market &&
            DateContext.isSameDay(r.date, day),
      );
      if (done &&
          isFetchFinal(dataDate: day, fetchedAtTaipei: ledger.fetchedAt)) {
        summary.finalized[group] = (summary.finalized[group] ?? 0) + 1;
        finalizedToday = true;
      }
      // 平盤價狀態（除權息漲跌修正 spec 第 3 節呼叫端表）：先算完定案數再處理。
      // 限流 → 同價格限流中止；stoppedAt 只在這天沒定案時才設，否則修復工具的
      // 續跑提示會把已定案的這天誤列成沒抓完。缺 → 記 errors，這天沒定案、
      // 下一輪再抓。
      if (basePrice != null) {
        if (basePrice.rateLimited) {
          final error = basePrice.error;
          summary.rateLimitError = error is RateLimitException
              ? error
              : RateLimitException('平盤價限流', error);
          if (!finalizedToday) summary.stoppedAt ??= day;
          return _AttemptOutcome.rateLimitAbort;
        }
        if (basePrice.shouldRecordError) {
          fail(
            '$label: 平盤價缺 ${basePrice.missing} 列，'
            '漲跌暫存空值（${basePrice.reason}）',
          );
        }
      }
      return _AttemptOutcome.ok;
    }

    List<DateTime> daysOf(MarketDataset ds, String market) =>
        plan[(dataset: ds, market: market)] ?? const [];

    // 1. 價格（當沖比例的分母，必須先於當沖）
    for (final market in [MarketCode.twse, MarketCode.tpex]) {
      final days = daysOf(MarketDataset.prices, market);
      if (days.isEmpty) continue;
      final symbols = {
        for (final s in await _db.getStocksByMarket(market)) s.symbol,
      };
      for (var i = 0; i < days.length; i++) {
        final day = days[i];
        final outcome = await attempt(
          (dataset: MarketDataset.prices, market: market),
          day,
          () => market == MarketCode.twse
              ? _priceRepo.backfillTwsePricesByDate(
                  date: day,
                  targetSymbols: symbols,
                  ledger: ledger,
                )
              : _priceRepo.backfillTpexPricesByDate(
                  date: day,
                  targetSymbols: symbols,
                  ledger: ledger,
                ),
        );
        if (outcome == _AttemptOutcome.rateLimitAbort) {
          // 平盤價限流而這天已定案時 attempt 不設 stoppedAt（這天已抓完）：
          // 續跑提示要從清單上下一個日子（days 新→舊，即更舊的那天）列起；
          // 沒有下一個就維持 null，修復工具的後備
          // 算法（attempted == days.length）會算成已全部嘗試，正確。
          if (summary.stoppedAt == null && i + 1 < days.length) {
            summary.stoppedAt = days[i + 1];
          }
          return;
        }
        if (outcome == _AttemptOutcome.groupStop) break;
      }
    }

    // 2. 法人：一天一天抓、每天先上市再上櫃，一個市場停下時另一個照抓。
    // 不能先抓完一個市場再抓另一個：前者被限流時，後者較新的日子也沒抓，
    // stoppedAt 卻是前者停下的那天
    final inst = _institutionalRepo;
    if (inst != null) {
      final twseDays = daysOf(MarketDataset.institutional, MarketCode.twse);
      final tpexDays = daysOf(MarketDataset.institutional, MarketCode.tpex);
      final union = {...twseDays, ...tpexDays}.toList()
        ..sort((a, b) => b.compareTo(a));
      final stopped = <String>{};
      for (final day in union) {
        for (final (market, days) in [
          (MarketCode.twse, twseDays),
          (MarketCode.tpex, tpexDays),
        ]) {
          if (stopped.contains(market) || !days.contains(day)) continue;
          final outcome = await attempt(
            (dataset: MarketDataset.institutional, market: market),
            day,
            () => inst.syncAllMarketInstitutional(
              day,
              markets: {market},
              force: true,
              ledger: ledger,
            ),
          );
          if (outcome == _AttemptOutcome.rateLimitAbort) return;
          if (outcome == _AttemptOutcome.groupStop) stopped.add(market);
        }
      }
    }

    // 3. 當沖、4. 融資券
    final trading = _tradingRepo;
    if (trading != null) {
      for (final market in [MarketCode.twse, MarketCode.tpex]) {
        for (final day in daysOf(MarketDataset.dayTrading, market)) {
          final outcome = await attempt(
            (dataset: MarketDataset.dayTrading, market: market),
            day,
            () => market == MarketCode.twse
                ? trading.syncAllDayTradingFromTwse(
                    date: day,
                    force: true,
                    ledger: ledger,
                  )
                : trading.syncAllDayTradingFromTpex(
                    date: day,
                    force: true,
                    ledger: ledger,
                  ),
          );
          if (outcome == _AttemptOutcome.rateLimitAbort) return;
          if (outcome == _AttemptOutcome.groupStop) break;
        }
      }
      for (final market in [MarketCode.twse, MarketCode.tpex]) {
        for (final day in daysOf(MarketDataset.margin, market)) {
          final outcome = await attempt(
            (dataset: MarketDataset.margin, market: market),
            day,
            () async {
              final result = await trading.backfillMarginTradingByDate(
                date: day,
                markets: {market},
                ledger: ledger,
              );
              final error = result.error;
              if (error != null) {
                throw DatabaseException('融資融券抓取失敗', error);
              }
            },
          );
          if (outcome == _AttemptOutcome.rateLimitAbort) return;
          if (outcome == _AttemptOutcome.groupStop) break;
        }
      }
    }

    // 5. 外資持股
    final sh = _shareholdingRepo;
    if (sh != null) {
      for (final market in [MarketCode.twse, MarketCode.tpex]) {
        for (final day in daysOf(MarketDataset.foreignShareholding, market)) {
          final outcome = await attempt(
            (dataset: MarketDataset.foreignShareholding, market: market),
            day,
            () => sh.syncAllMarketShareholding(
              market: market,
              date: day,
              force: true,
              ledger: ledger,
            ),
          );
          if (outcome == _AttemptOutcome.rateLimitAbort) return;
          if (outcome == _AttemptOutcome.groupStop) break;
        }
      }
    }
  }
}

/// [MarketDayRefetcher._execute] 內單次抓取的結果：`ok` 繼續下一天、
/// `groupStop` 只停那一組（其他組別照常執行）、
/// `rateLimitAbort` 中止整輪剩餘重抓
enum _AttemptOutcome { ok, groupStop, rateLimitAbort }
