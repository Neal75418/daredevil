import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/core/constants/rule_params_institutional.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/exceptions/error_kind.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/insider_repository.dart';
import 'package:daredevil/data/repositories/market_day_fetch_ledger.dart';
import 'package:daredevil/data/repositories/shareholding_repository.dart';
import 'package:daredevil/data/repositories/trading_repository.dart';
import 'package:daredevil/data/repositories/warning_repository.dart';

/// 市場籌碼資料更新器
///
/// 負責同步當沖、融資融券、外資持股、警示、董監持股等資料
class MarketDataUpdater {
  MarketDataUpdater({
    required AppDatabase database,
    required TradingRepository tradingRepository,
    required ShareholdingRepository shareholdingRepository,
    required WarningRepository warningRepository,
    required InsiderRepository insiderRepository,
    this.backfillCallDelay = const Duration(
      milliseconds: ApiConfig.priceRequestDelayMs,
    ),
  }) : _db = database,
       _tradingRepo = tradingRepository,
       _shareholdingRepo = shareholdingRepository,
       _warningRepo = warningRepository,
       _insiderRepo = insiderRepository;

  final AppDatabase _db;
  final TradingRepository _tradingRepo;
  final ShareholdingRepository _shareholdingRepo;
  final WarningRepository _warningRepo;
  final InsiderRepository _insiderRepo;

  /// 缺漏日回補的呼叫間隔（測試注入 [Duration.zero]）
  final Duration backfillCallDelay;

  /// 同步全市場籌碼資料（TWSE + TPEX 批次 API）
  ///
  /// 包含當沖和融資融券資料。
  /// 使用官方免費 API。
  Future<MarketDataSyncResult> syncMarketWideData({
    required DateTime date,
    bool force = false,
    MarketDayFetchLedger? ledger,
  }) async {
    var twseDayTradingCount = 0;
    var tpexDayTradingCount = 0;
    var tpexDayTradingGaps = 0;
    int? marginCount = 0;
    var foreignShareholdingCount = 0;
    final errors = <String>[];

    // 從 TWSE 批次同步上市當沖資料（上櫃對等見 syncAllDayTradingFromTpex；
    // 先前記載的「被 Cloudflare 擋」指舊站路徑，櫃買改版後已 302）
    try {
      twseDayTradingCount = await _tradingRepo.syncAllDayTradingFromTwse(
        date: date,
        force: force,
        ledger: ledger,
      );
    } on RateLimitException {
      rethrow;
    } on NetworkException {
      rethrow;
    } catch (e) {
      AppLogger.warning('MarketDataUpdater', '上市當沖資料同步失敗', e);
      errors.add('上市當沖: ${describeFailure(e)}');
    }

    // 上櫃當沖：除了限流，任何失敗都不往上拋（網路錯誤也是，跟另外三個來源
    // 不同）——這是最不關鍵的一個，中止整段會連帶犧牲融資融券與外資持股。
    // 日期由回應決定、價格覆蓋不足會自行整批跳過——見 syncAllDayTradingFromTpex。
    try {
      tpexDayTradingCount = await _tradingRepo.syncAllDayTradingFromTpex(
        force: force,
        ledger: ledger,
      );
    } on RateLimitException {
      // coordinator 用它設 rateLimitedAbort；而且下面的融資融券同樣打 TPEx、
      // 照樣會死，吞了只是讓中止晚一點發生、少一個來源的線索
      rethrow;
    } catch (e) {
      AppLogger.warning('MarketDataUpdater', '上櫃當沖同步失敗（續跑）', e);
      errors.add('上櫃當沖: ${describeFailure(e)}');
    }

    // 從 TWSE/TPEX 批次同步融資融券資料
    //
    // force 必須傳(2026-08-16):漏傳時 trading_repository 的
    // `if (!force)` 新鮮度檢查永遠生效,強制更新對融資融券完全無感——
    // 實機兩次強制更新都印「已快取,跳過同步」。上面的當沖有傳、這裡沒傳,
    // 兩行相隔四行,肉眼掃過去像是一致的。
    try {
      marginCount = await _tradingRepo.syncAllMarginTrading(
        date: date,
        force: force,
        ledger: ledger,
      );
    } on RateLimitException {
      rethrow;
    } on NetworkException {
      rethrow;
    } catch (e) {
      AppLogger.warning('MarketDataUpdater', '融資融券資料同步失敗', e);
      errors.add('融資融券: ${describeFailure(e)}');
    }

    // 上市外資持股(MI_QFIIS,免費、一次全市場);上櫃見
    // [syncTpexForeignShareholding]
    try {
      foreignShareholdingCount = await _shareholdingRepo
          .syncAllMarketShareholding(
            market: MarketCode.twse,
            date: date,
            force: force,
            ledger: ledger,
          );
    } on RateLimitException {
      rethrow;
    } on NetworkException {
      rethrow;
    } catch (e) {
      AppLogger.warning('MarketDataUpdater', '上市外資持股同步失敗', e);
      errors.add('上市外資持股: ${describeFailure(e)}');
    }

    // 外資持股歷史回補:變化量規則要比 foreignShareholdingLookbackDays 個
    // 交易日前的水位,只有當日一筆時規則仍然沉默——覆蓋補上了、訊號沒有,
    // 只是換個原因。MI_QFIIS 支援 date 參數,補幾天就能讓規則立刻生效。
    try {
      await _shareholdingRepo.backfillForeignShareholding(
        market: MarketCode.twse,
        asOf: date,
        days: InstitutionalParams.foreignShareholdingLookbackDays + 1,
        ledger: ledger,
      );
    } on RateLimitException {
      rethrow;
    } catch (e) {
      AppLogger.warning('MarketDataUpdater', '外資持股回補失敗', e);
    }

    // 回補缺漏日（今日同步完才跑，確保當日資料不被回補預算排擠）
    final backfilledDays = await _backfillMissingTradingDays(date, ledger);

    // 上櫃當沖缺口偵測（純 DB 查詢、零 API 額度）
    //
    // 回補後仍缺的日子計入摘要——兩市場都在上面的 40 天窗內回補（皆要求
    // 該日價格覆蓋達門檻），此處只回報回補後上櫃仍未補到的天數。
    try {
      final gaps = await _db.findDayTradingGapDates(
        market: MarketCode.tpex,
        since: DateContext.normalize(
          date,
        ).subtract(const Duration(days: ApiConfig.tradingBackfillLookbackDays)),
      );
      if (gaps.isNotEmpty) {
        tpexDayTradingGaps = gaps.length;
        AppLogger.warning(
          'MarketDataUpdater',
          '上櫃當沖回補後仍缺 ${gaps.length} 個交易日'
              '（最近: ${DateContext.formatYmd(gaps.last)}）；價格覆蓋不足的日子'
              '會等價格補齊後再回補',
        );
      }
    } catch (e) {
      // fail-soft：偵測本身絕不能成為更新失敗的原因
      AppLogger.warning('MarketDataUpdater', '上櫃當沖缺口偵測失敗', e);
    }

    return MarketDataSyncResult(
      dayTradingCount: twseDayTradingCount,
      tpexDayTradingCount: tpexDayTradingCount,
      tpexDayTradingGaps: tpexDayTradingGaps,
      marginCount: marginCount,
      foreignShareholdingCount: foreignShareholdingCount,
      backfilledDays: backfilledDays,
      errors: errors,
    );
  }

  /// 回補當沖 / 融資融券的缺漏交易日
  ///
  /// 這兩類資料台交所約 21:00 後才發布，使用者在那之前更新就抓不到；
  /// 而每日路徑只抓「更新當下那一天」，錯過即永久缺漏（2026-07-14 實測：
  /// 近 30 交易日當沖缺 12 天、融資缺 10 天；法人因有回補迴圈而 0 缺漏）。
  ///
  /// 掃 `[date - lookback, date - 1]` 內的交易日（[TaiwanCalendar]，新→舊），
  /// 以**四個獨立來源**（上市當沖、上櫃當沖、上市融資、上櫃融資）分別判斷缺漏與進度：
  /// - **當沖**（兩市場，各自要求價格覆蓋達門檻）上市走
  ///   [TradingRepository.syncAllDayTradingFromTwse]、上櫃走
  ///   [TradingRepository.syncAllDayTradingFromTpex]（皆 force 略過新鮮度檢查）。
  ///   前提：該日價格覆蓋須達門檻——當沖比例以價格表的成交量為分母，半覆蓋日
  ///   會把沒價格的股票全寫成 ratio 0（假資料），且之後筆數已足、永不重抓。
  /// - **融資融券**走 [TradingRepository.backfillMarginTradingByDate]，**逐市場**
  ///   判斷（合併門檻是上市+上櫃合計校準的，上市單邊約 1,280 筆低於門檻，
  ///   上櫃失敗時會讓該日永遠被判缺漏）。
  ///
  /// **收斂性**（三道設計，缺一就會卡死）：
  /// 1. **價格表當 ground truth**：行事曆是靜態表，未預期停市（颱風）會謊報為
  ///    交易日。零價格日直接跳過，不浪費呼叫、也不吃斷路器額度。
  /// 2. **進度 = 跨過缺漏偵測的門檻**（不是「有寫入列」）。某來源若持續回
  ///    「非零但不足額」，用 rows > 0 判進度會無限重試。
  /// 3. **斷路器 per-source**：某來源連續 N 天沒進度即在本次 run 標記 dead、
  ///    不再嘗試，**也不再阻擋其他來源**。合併成 day-level 會讓單一來源永久
  ///    失效時餓死整個掃描（頭部日子的唯一缺口就是它 → 連續零筆 → 中止 →
  ///    更舊、原本補得到的日子永遠掃不到）。
  ///
  /// 其餘防護：單次上限 [ApiConfig.tradingBackfillMaxDaysPerRun]、單日一般
  /// 錯誤不中斷後續日子。RateLimit / Network 往上拋——與本層每日路徑一致，
  /// 讓 UpdateService 設 `rateLimitedAbort` 停掉後續 TWSE 呼叫。
  ///
  /// 回傳實際有進度的天數。
  Future<int> _backfillMissingTradingDays(
    DateTime date,
    MarketDayFetchLedger? ledger,
  ) async {
    final endDay = DateContext.normalize(date);
    final windowStart = endDay.subtract(
      const Duration(days: ApiConfig.tradingBackfillLookbackDays),
    );

    final twseStocks = await _db.countStocksByMarket(MarketCode.twse);
    final tpexStocks = await _db.countStocksByMarket(MarketCode.tpex);
    if (twseStocks == 0 && tpexStocks == 0) return 0; // fresh DB：主檔未同步

    const ratio = ApiConfig.tradingBackfillMinCoverageRatio;
    final twseThreshold = (twseStocks * ratio).ceil();
    final tpexThreshold = (tpexStocks * ratio).ceil();

    // 四個獨立來源的連續失敗計數；達門檻即在本次 run 標記 dead
    const srcDayTrading = 'dayTrading';
    const srcTpexDayTrading = 'tpexDayTrading';
    final failures = <String, int>{};
    final dead = <String>{};
    void recordAttempt(String source, {required bool progressed}) {
      if (progressed) {
        failures[source] = 0;
        return;
      }
      final n = (failures[source] ?? 0) + 1;
      failures[source] = n;
      if (n >= ApiConfig.tradingBackfillMaxConsecutiveZeroDays) {
        dead.add(source);
        AppLogger.warning(
          'MarketDataUpdater',
          '$source 連續 $n 天無進度，本次更新不再嘗試（其他來源照常回補）',
        );
      }
    }

    // 一次預載三張表的 (日, 市場) 筆數(2026-08-29 效能稽核 #4):40 天窗
    // 逐日 COUNT 每輪每日更新累積 ~140 次查詢,單次有索引但次數 × in-app
    // isolate roundtrip 貴(countPricesByDateAndMarket 批次化前例同因)。
    // 快照只餵「該日是否已完整」的前置判斷;進度判定用 API 回傳列數,
    // 不讀過期快照——迴圈中的回補寫入不影響本輪判斷正確性。
    final priceCounts = await _db.getPriceCountsByDayAndMarket(
      startDate: windowStart,
      endDate: endDay,
    );
    final dayTradingCounts = await _db.getDayTradingCountsByDayAndMarket(
      startDate: windowStart,
      endDate: endDay,
    );
    final marginCounts = await _db.getMarginTradingCountsByDayAndMarket(
      startDate: windowStart,
      endDate: endDay,
    );
    int countOf(Map<String, Map<String, int>> m, DateTime day, String market) =>
        m[market]?[DateContext.formatYmd(day)] ?? 0;

    var backfilledDays = 0;
    var apiDays = 0;

    for (
      var day = endDay.subtract(const Duration(days: 1));
      !day.isBefore(windowStart) &&
          backfilledDays < ApiConfig.tradingBackfillMaxDaysPerRun;
      day = day.subtract(const Duration(days: 1))
    ) {
      if (!TaiwanCalendar.isTradingDay(day)) continue;

      // 收斂設計 1：價格表 = 「那天到底有沒有開市」的 ground truth
      final twsePrices = twseStocks > 0
          ? countOf(priceCounts, day, MarketCode.twse)
          : 0;
      var hasPrices = twsePrices > 0;
      if (!hasPrices && tpexStocks > 0) {
        hasPrices = countOf(priceCounts, day, MarketCode.tpex) > 0;
      }
      if (!hasPrices) {
        AppLogger.debug(
          'MarketDataUpdater',
          '${DateContext.formatYmd(day)} 無任何價格資料，視為非交易日，跳過',
        );
        continue;
      }

      // 當沖（上市）
      var canBackfillDayTrading = false;
      if (!dead.contains(srcDayTrading) &&
          twseStocks > 0 &&
          countOf(dayTradingCounts, day, MarketCode.twse) <=
              DataFreshness.twseBatchThreshold) {
        canBackfillDayTrading = twsePrices >= twseThreshold;
        if (!canBackfillDayTrading) {
          AppLogger.debug(
            'MarketDataUpdater',
            '${DateContext.formatYmd(day)} 價格覆蓋不足 '
                '($twsePrices < $twseThreshold)，跳過當沖回補（比例會失真）',
          );
        }
      }

      // 當沖（上櫃）：端點帶 date 可取歷史（2026-09-26 實測）。與上市同樣
      // 要求該日上櫃價格覆蓋達門檻，否則比例整片是 0
      var canBackfillTpexDayTrading = false;
      if (!dead.contains(srcTpexDayTrading) &&
          tpexStocks > 0 &&
          countOf(dayTradingCounts, day, MarketCode.tpex) <=
              DataFreshness.twseBatchThreshold) {
        canBackfillTpexDayTrading =
            countOf(priceCounts, day, MarketCode.tpex) >= tpexThreshold;
      }

      // 融資融券（per-market）
      final missingMarkets = <String>{
        if (!dead.contains(MarketCode.twse) &&
            twseStocks > 0 &&
            countOf(marginCounts, day, MarketCode.twse) < twseThreshold)
          MarketCode.twse,
        if (!dead.contains(MarketCode.tpex) &&
            tpexStocks > 0 &&
            countOf(marginCounts, day, MarketCode.tpex) < tpexThreshold)
          MarketCode.tpex,
      };

      if (!canBackfillDayTrading &&
          !canBackfillTpexDayTrading &&
          missingMarkets.isEmpty) {
        continue;
      }

      if (apiDays > 0) await Future.delayed(backfillCallDelay);
      apiDays++;

      var dayProgressed = false;

      if (canBackfillDayTrading) {
        var rows = 0;
        try {
          rows = await _tradingRepo.syncAllDayTradingFromTwse(
            date: day,
            force: true,
            ledger: ledger,
          );
        } on RateLimitException {
          rethrow;
        } on NetworkException {
          rethrow;
        } on Exception catch (e) {
          AppLogger.warning(
            'MarketDataUpdater',
            '當沖回補失敗 ${DateContext.formatYmd(day)}',
            e,
          );
        }
        // 收斂設計 2：進度 = 跨過缺漏偵測的門檻（與上方偵測條件互為補集）
        final progressed = rows > DataFreshness.twseBatchThreshold;
        recordAttempt(srcDayTrading, progressed: progressed);
        dayProgressed |= progressed;
      }

      if (canBackfillTpexDayTrading) {
        var rows = 0;
        try {
          rows = await _tradingRepo.syncAllDayTradingFromTpex(
            date: day,
            force: true,
            ledger: ledger,
          );
        } on RateLimitException {
          rethrow;
        } on NetworkException {
          rethrow;
        } on Exception catch (e) {
          AppLogger.warning(
            'MarketDataUpdater',
            '上櫃當沖回補失敗 ${DateContext.formatYmd(day)}',
            e,
          );
        }
        final progressed = rows > DataFreshness.twseBatchThreshold;
        recordAttempt(srcTpexDayTrading, progressed: progressed);
        dayProgressed |= progressed;
      }

      if (missingMarkets.isNotEmpty) {
        ({int twseRows, int tpexRows, Object? error}) result = (
          twseRows: 0,
          tpexRows: 0,
          error: null,
        );
        try {
          result = await _tradingRepo.backfillMarginTradingByDate(
            date: day,
            markets: missingMarkets,
            ledger: ledger,
          );
          if (result.error case final error?) {
            AppLogger.warning(
              'MarketDataUpdater',
              '融資融券回補失敗 ${DateContext.formatYmd(day)}',
              error,
            );
          }
        } on RateLimitException {
          rethrow;
        } on NetworkException {
          rethrow;
        } on Exception catch (e) {
          AppLogger.warning(
            'MarketDataUpdater',
            '融資融券回補失敗 ${DateContext.formatYmd(day)}',
            e,
          );
        }
        if (missingMarkets.contains(MarketCode.twse)) {
          final progressed = result.twseRows >= twseThreshold;
          recordAttempt(MarketCode.twse, progressed: progressed);
          dayProgressed |= progressed;
        }
        if (missingMarkets.contains(MarketCode.tpex)) {
          final progressed = result.tpexRows >= tpexThreshold;
          recordAttempt(MarketCode.tpex, progressed: progressed);
          dayProgressed |= progressed;
        }
      }

      if (dayProgressed) backfilledDays++;
    }

    if (apiDays > 0) {
      AppLogger.info(
        'MarketDataUpdater',
        '籌碼缺漏日回補: $backfilledDays/$apiDays 天'
            '${dead.isEmpty ? "" : "（失效來源: ${dead.join(", ")}）"}',
      );
    }
    return backfilledDays;
  }

  /// 上櫃外資持股：抓當天，再補最近幾個不完整的交易日（變化量規則要跟
  /// [InstitutionalParams.foreignShareholdingLookbackDays] 天前比）
  ///
  /// 跟 [syncMarketWideData] 分開呼叫：那裡任一個上市來源斷線就整段中止，
  /// 不該連帶跳過上櫃。當天抓取失敗與任何限流往上拋，由呼叫端記錄；回補的
  /// 單日失敗只記 warning（見 `backfillForeignShareholding`）。
  Future<int> syncTpexForeignShareholding({
    required DateTime date,
    MarketDayFetchLedger? ledger,
  }) async {
    final count = await _shareholdingRepo.syncAllMarketShareholding(
      market: MarketCode.tpex,
      date: date,
      force: true,
      ledger: ledger,
    );
    await _shareholdingRepo.backfillForeignShareholding(
      market: MarketCode.tpex,
      asOf: date,
      days: InstitutionalParams.foreignShareholdingLookbackDays + 1,
      ledger: ledger,
    );
    return count;
  }

  // ==================================================
  // Killer Features 同步方法
  // ==================================================

  /// 同步 Killer Features 資料（警示、董監持股）
  ///
  /// 警示資料每日更新，董監持股資料每月更新。
  /// 兩者為獨立操作，即使一項同步失敗另一項仍繼續執行（部分成功模式）。
  ///
  /// 序列化執行（非平行），避免同時對 TPEX 伺服器發起過多連線，
  /// 減少 "Connection closed" / "Connection reset" 錯誤。
  Future<KillerFeaturesSyncResult> syncKillerFeaturesData({
    bool force = false,
  }) async {
    int warningCount = 0;
    int insiderCount = 0;
    Object? warningError;
    Object? insiderError;

    // 先同步警示資料（內部包含 TWSE + TPEX 請求）
    try {
      warningCount = await _warningRepo.syncAllMarketWarnings(force: force);
      AppLogger.info('MarketDataUpdater', '警示資料同步完成: $warningCount 筆');
    } on RateLimitException {
      rethrow;
    } on NetworkException {
      rethrow;
    } catch (e) {
      AppLogger.warning('MarketDataUpdater', '警示資料同步失敗', e);
      warningError = e;
    }

    // 再同步董監持股資料（內部包含 TWSE + TPEX 請求）
    try {
      insiderCount = await _insiderRepo.syncAllInsiderHoldings(force: force);
      AppLogger.info('MarketDataUpdater', '董監持股資料同步完成: $insiderCount 筆');
    } on RateLimitException {
      rethrow;
    } on NetworkException {
      rethrow;
    } catch (e) {
      AppLogger.warning('MarketDataUpdater', '董監持股資料同步失敗', e);
      insiderError = e;
    }

    return KillerFeaturesSyncResult(
      warningCount: warningCount,
      insiderCount: insiderCount,
      warningError: warningError,
      insiderError: insiderError,
    );
  }
}

/// 市場籌碼同步結果
class MarketDataSyncResult {
  const MarketDataSyncResult({
    required this.dayTradingCount,
    this.tpexDayTradingCount = 0,
    this.tpexDayTradingGaps = 0,
    required this.marginCount,
    this.foreignShareholdingCount = 0,
    this.backfilledDays = 0,
    this.errors = const [],
  });

  /// 上市當沖同步筆數
  final int dayTradingCount;

  /// 上櫃當沖同步筆數
  ///
  /// **與上市分開記**：相加會讓「某一邊整批掛掉」被另一邊的筆數蓋過去，
  /// 而那正是最需要看見的訊號。
  final int tpexDayTradingCount;

  /// 上櫃當沖缺資料的交易日數（40 天窗內，**回補後仍缺**）
  ///
  /// 兩市場在 40 天窗內都會自動回補（見 [_backfillMissingTradingDays]：
  /// 上市走 [TradingRepository.syncAllDayTradingFromTwse]、上櫃走
  /// [TradingRepository.syncAllDayTradingFromTpex]，皆帶 `date` 取歷史）。
  /// 此欄位量的是回補跑完之後、上櫃當沖仍缺資料的交易日數——多半是該日
  /// 上櫃價格覆蓋未達門檻（回補會整批跳過，見 `canBackfillTpexDayTrading`），
  /// 等價格補齊後下一輪會再嘗試；亦可能是單輪回補天數上限
  /// （[ApiConfig.tradingBackfillMaxDaysPerRun]）尚未輪到的較舊缺口。
  final int tpexDayTradingGaps;

  /// 融資融券同步筆數。null 表示已快取（跳過同步）。
  final int? marginCount;

  /// 上市外資持股同步筆數(MI_QFIIS)
  final int foreignShareholdingCount;

  /// 回補成功的缺漏交易日天數（當沖或融資任一**跨過缺漏偵測門檻**才計
  /// 1 天——與收斂設計第 2 條一致，非「有寫入列」即計）
  final int backfilledDays;

  /// 沒抓到的來源與原因（如「上市當沖: …」），由呼叫端記錯
  final List<String> errors;

  int get total => dayTradingCount + tpexDayTradingCount + (marginCount ?? 0);
}

/// Killer Features 同步結果
class KillerFeaturesSyncResult {
  const KillerFeaturesSyncResult({
    required this.warningCount,
    required this.insiderCount,
    this.warningError,
    this.insiderError,
  });

  final int warningCount;
  final int insiderCount;

  /// 警示同步錯誤（若有）
  final Object? warningError;

  /// 董監持股同步錯誤（若有）
  final Object? insiderError;

  int get total => warningCount + insiderCount;

  /// 是否有任何同步錯誤
  bool get hasErrors => warningError != null || insiderError != null;
}
