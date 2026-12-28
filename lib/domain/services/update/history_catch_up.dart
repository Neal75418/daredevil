import 'package:meta/meta.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/core/constants/stock_patterns.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/calendar_month.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/market_day_fetch_ledger.dart';
import 'package:daredevil/domain/repositories/fundamental_repository.dart';
import 'package:daredevil/domain/services/update/dividend_backfiller.dart';
import 'package:daredevil/domain/services/update/dividend_coverage.dart';
import 'package:daredevil/domain/services/update/financial_statement_syncer.dart';
import 'package:daredevil/domain/services/update/historical_price_syncer.dart';
import 'package:daredevil/domain/services/update/history_coverage.dart';
import 'package:daredevil/domain/services/update/market_index_syncer.dart';

/// 一次抓完的階段，依執行順序。
///
/// 每個單位要幾秒、下載多少 KB 是 2026-12 用全新資料庫量的，只用來估還要
/// 多久、多大。
enum HistoryCatchUpStage {
  /// 單位：一個市場一天
  prices(seconds: 1.8, kilobytes: 245, feedsScoring: true, fromExchanges: true),

  /// 評分用得到的除權息。單位：一個市場一個月，上市含配股或現金增資的
  /// 要逐筆查明細
  recentDividends(
    seconds: 13,
    kilobytes: 10,
    feedsScoring: true,
    fromExchanges: true,
  ),

  /// 單位：一個月營收檔案
  revenue(
    seconds: 1.2,
    kilobytes: 65,
    feedsScoring: true,
    fromExchanges: false,
  ),

  /// 單季財報與過去各季的權益。單位：一家公司
  financials(
    seconds: 0.12,
    kilobytes: 1,
    feedsScoring: true,
    fromExchanges: false,
  ),

  /// 大盤指數。單位：一天
  indices(
    seconds: 1.2,
    kilobytes: 15,
    feedsScoring: false,
    fromExchanges: true,
  ),

  /// 更早的除權息，只有畫面用
  dividends(
    seconds: 13,
    kilobytes: 10,
    feedsScoring: false,
    fromExchanges: true,
  );

  const HistoryCatchUpStage({
    required this.seconds,
    required this.kilobytes,
    required this.feedsScoring,
    required this.fromExchanges,
  });

  final double seconds;
  final double kilobytes;

  /// 規則會用到這份資料，補完要重新評分
  final bool feedsScoring;

  /// 來源是證交所與櫃買的網站。其餘兩個階段是公開資訊觀測站與財務比較網站
  final bool fromExchanges;
}

/// 各階段還剩多少
class HistoryCatchUpWork {
  const HistoryCatchUpWork(this._units);

  final Map<HistoryCatchUpStage, ({int remaining, int total})> _units;

  int remaining(HistoryCatchUpStage stage) => _units[stage]!.remaining;
  int total(HistoryCatchUpStage stage) => _units[stage]!.total;

  int get remainingUnits =>
      _units.values.fold(0, (sum, units) => sum + units.remaining);

  Duration get timeLeft =>
      Duration(seconds: _seconds((units) => units.remaining).round());

  /// 無條件進位：還有東西要下載時不會是 0
  int get megabytesLeft =>
      (_units.entries.fold(
                0.0,
                (sum, e) => sum + e.key.kilobytes * e.value.remaining,
              ) /
              1024)
          .ceil();

  /// 已完成的比例，以時間計
  double get fraction {
    final all = _seconds((units) => units.total);
    return all == 0 ? 1 : 1 - _seconds((units) => units.remaining) / all;
  }

  double _seconds(int Function(({int remaining, int total})) count) =>
      _units.entries.fold(0, (sum, e) => sum + e.key.seconds * count(e.value));

  /// 超過一輪每日更新補得完的量。沒超過的留給每日更新：來源本來就沒有的
  /// 日子會一直算缺，看「有沒有缺」的話每次打開 App 都會跑。
  bool get exceedsDailyUpdate =>
      remaining(HistoryCatchUpStage.prices) >
          ApiConfig.historicalMarketDayMaxCallsPerRun ||
      remaining(HistoryCatchUpStage.revenue) >
          ApiConfig.mopsRevenueMissingPerRun ||
      remaining(HistoryCatchUpStage.recentDividends) +
              remaining(HistoryCatchUpStage.dividends) >
          ApiConfig.historyCatchUpMinDividendUnits;

  HistoryCatchUpWork withRemaining(HistoryCatchUpStage stage, int remaining) =>
      HistoryCatchUpWork({
        ..._units,
        stage: (
          remaining: remaining.clamp(0, total(stage)),
          total: total(stage),
        ),
      });
}

class HistoryCatchUpProgress {
  const HistoryCatchUpProgress({
    required this.stage,
    required this.work,
    this.day,
  });

  final HistoryCatchUpStage stage;
  final HistoryCatchUpWork work;

  /// 行情補到哪一天（只有 [HistoryCatchUpStage.prices] 有）
  final DateTime? day;
}

enum HistoryCatchUpOutcome {
  /// 每個階段都跑完了。來源本來就沒有、或內容不對的，留給之後的每日更新
  completed,

  /// 被喊停
  stopped,

  /// 有來源被限流或連不上，等一陣子再叫一次會接著補
  blocked,

  /// 跟 [blocked] 一樣，而且這一次什麼都沒補到
  stuck,
}

/// 一次抓完過去的資料
///
/// 每日更新一輪只補一部分歷史（各來源都有每輪上限），新安裝要跑十幾次才齊。
/// 這裡把同一批回補函式接連跑到底：
/// - 由近到遠。補到夠算季線、行情補完、評分要用的都補完，各重新評分一次，
///   不必等全部結束才有訊號
/// - 一個階段連不上時先做下一個；證交所或櫃買說太頻繁時，這一次不再打
///   這兩站，只做其他網站的。最後都回報 [HistoryCatchUpOutcome.blocked] 或
///   [HistoryCatchUpOutcome.stuck]
/// - 不記做到哪裡：要補什麼每次都從資料庫算，中斷了下次自然接著補。只記
///   「補了還沒重新評分」（[DataFreshness.historyCatchUpUnscoredKey]）
///
/// 每日更新在跑的時候不要同時跑：兩邊一起打，證交所比較容易擋。
class HistoryCatchUp {
  HistoryCatchUp({
    required AppDatabase database,
    required HistoricalPriceSyncer prices,
    required IFundamentalRepository revenue,
    required FinancialStatementSyncer financials,
    required MarketIndexSyncer indices,
    required DividendBackfiller dividends,
    required Future<bool> Function(DateTime dataDate) rescore,
    required List<String> popularStocks,
    AppClock clock = const SystemClock(),
  }) : _db = database,
       _prices = prices,
       _revenue = revenue,
       _financials = financials,
       _indices = indices,
       _dividends = dividends,
       _rescoreDate = rescore,
       _popularStocks = popularStocks,
       _clock = clock;

  static const _tag = 'HistoryCatchUp';

  /// 除權息與財報不照每輪上限
  static const _unlimited = 1 << 30;

  final AppDatabase _db;
  final HistoricalPriceSyncer _prices;
  final IFundamentalRepository _revenue;
  final FinancialStatementSyncer _financials;
  final MarketIndexSyncer _indices;
  final DividendBackfiller _dividends;

  /// 有更新在跑、沒有評分時回 false
  final Future<bool> Function(DateTime dataDate) _rescoreDate;
  final List<String> _popularStocks;
  final AppClock _clock;

  @visibleForTesting
  MarketIndexSyncer get indices => _indices;

  /// 還有多少要補；不必連續補（見 [HistoryCatchUpWork.exceedsDailyUpdate]）
  /// 或還沒做過第一次更新時回 null。上次補了還沒重新評分的話，沒有東西要補
  /// 也不回 null。
  Future<HistoryCatchUpWork?> plan() async {
    final dataDate = await _db.getLatestDataDate();
    if (dataDate == null) return null;
    final work = await _measure(dataDate);
    return work.exceedsDailyUpdate || await _isUnscored() ? work : null;
  }

  /// 從頭到尾跑一次。[shouldStop] 每一小步開始前問，喊停後手上那一步還會
  /// 做完（最多幾個請求）；[onRescored] 在重新評分寫進資料庫之後叫，畫面要
  /// 重讀。
  ///
  /// 上次補了還沒評分、或有新的一天還沒評分的話先評分：手機每次只開幾分鐘時，
  /// 每次都還沒補到下一個評分的時機就停了。
  ///
  /// 資料庫被關掉時（App 要結束）可能拋錯，[plan] 也是，呼叫端要接。
  Future<HistoryCatchUpOutcome> run({
    required bool Function() shouldStop,
    required void Function(HistoryCatchUpProgress progress) onProgress,
    required void Function() onRescored,
  }) async {
    final dataDate = await _db.getLatestDataDate();
    if (dataDate == null) return HistoryCatchUpOutcome.completed;
    final before = await _measure(dataDate);
    final run = _Run(
      dataDate: dataDate,
      work: before,
      shouldStop: shouldStop,
      onProgress: onProgress,
      onRescored: onRescored,
      ledger: MarketDayFetchLedger(database: _db, fetchedAt: _clock.now()),
    );
    if (await _isUnscored() ||
        await _scoringDate(dataDate) != await _db.getLatestAnalysisDate()) {
      await _markUnscored(run);
    }
    AppLogger.info(
      _tag,
      '開始：約 ${before.timeLeft.inMinutes} 分鐘、${before.megabytesLeft} MB',
    );

    await _rescoreIfNeeded(run);
    var blocked = false;
    var exchangesLimited = false;
    for (final stage in HistoryCatchUpStage.values) {
      if (!stage.feedsScoring) await _rescoreIfNeeded(run);
      if (shouldStop()) break;
      if (run.work.remaining(stage) == 0) continue;
      if (exchangesLimited && stage.fromExchanges) continue;
      run.report(stage, run.work.remaining(stage));
      try {
        if (stage.feedsScoring) await _markUnscored(run);
        await _runStage(stage, run);
      } catch (e, st) {
        // 喊停可能是因為 App 要關了，資料庫已經關掉
        if (shouldStop()) break;
        if (e is RateLimitException || e is NetworkException) {
          blocked = true;
          // 另外兩個網站被限流時改拋 NetworkException，這裡一定是交易所
          if (e is RateLimitException) exchangesLimited = true;
          AppLogger.warning(_tag, '${stage.name} 被擋，先做下一個', e);
        } else if (e is AppException) {
          AppLogger.warning(_tag, '${stage.name} 沒補齊，留給每日更新', e);
        } else {
          AppLogger.error(_tag, '${stage.name} 失敗', e, st);
        }
      }
    }
    if (shouldStop()) {
      AppLogger.info(_tag, '停在 ${run.stage?.name}');
      return HistoryCatchUpOutcome.stopped;
    }

    final after = await _measure(dataDate);
    AppLogger.info(
      _tag,
      '${blocked ? '有來源被擋' : '跑完'}：'
      '剩 ${{for (final s in HistoryCatchUpStage.values) s.name: after.remaining(s)}}',
    );
    if (!blocked) return HistoryCatchUpOutcome.completed;
    return after.remainingUnits < before.remainingUnits
        ? HistoryCatchUpOutcome.blocked
        : HistoryCatchUpOutcome.stuck;
  }

  Future<void> _runStage(HistoryCatchUpStage stage, _Run run) =>
      switch (stage) {
        HistoryCatchUpStage.prices => _syncPrices(run),
        HistoryCatchUpStage.revenue => _syncRevenue(run),
        HistoryCatchUpStage.financials => _syncFinancials(run),
        HistoryCatchUpStage.indices => _syncIndices(run),
        HistoryCatchUpStage.recentDividends ||
        HistoryCatchUpStage.dividends => _syncDividends(run, stage),
      };

  Future<void> _syncPrices(_Run run) async {
    const stage = HistoryCatchUpStage.prices;
    final remaining = run.work.remaining(stage);
    var scoredEarly = false;
    final result = await _prices.syncMissingMarketDays(
      // 跟剩餘數用同一個窗
      date: historyEndDay(_clock.now(), dataDate: run.dataDate),
      maxCalls: run.work.total(stage),
      shouldStop: run.shouldStop,
      ledger: run.ledger,
      onProgress: (done, _, day) async {
        run.report(stage, remaining - done, day: day);
        if (scoredEarly || done <= ApiConfig.historyCatchUpFirstScoreCalls) {
          return;
        }
        scoredEarly = true;
        await _rescoreIfNeeded(run);
        await _markUnscored(run);
      },
    );
    // 一個市場被擋時，另一個市場補到的也要評分
    await _rescoreIfNeeded(run);
    final error = result.error;
    if (error != null) throw error;
  }

  Future<void> _syncRevenue(_Run run) => _revenue.syncRevenueFiles(
    catchUp: true,
    shouldStop: run.shouldStop,
    onProgress: (done, total) =>
        run.report(HistoryCatchUpStage.revenue, total - done),
  );

  Future<void> _syncFinancials(_Run run) async {
    const stage = HistoryCatchUpStage.financials;
    final priority = {
      for (final w in await _db.getWatchlist()) w.symbol,
      ..._popularStocks,
    };
    // 兩個網站，一個失敗時另一個照補。連不上的要重試，優先回報
    AppException? error;
    try {
      await _financials.syncMissingIncome(
        date: run.dataDate,
        priority: priority,
        maxBatches: _unlimited,
        shouldStop: run.shouldStop,
        onProgress: (done, total) => run.report(stage, total - done),
      );
    } on AppException catch (e) {
      error = e;
    }
    try {
      while (!run.shouldStop()) {
        if (await _financials.syncEquityHistory(date: run.dataDate) == 0) break;
      }
    } on AppException catch (e) {
      if (error is! NetworkException) error = e;
    }
    if (error != null) throw error;
  }

  Future<void> _syncIndices(_Run run) => _indices.backfillDeepHistory(
    maxDays: run.work.total(HistoryCatchUpStage.indices),
    shouldStop: run.shouldStop,
    onProgress: (done, total) =>
        run.report(HistoryCatchUpStage.indices, total - done),
  );

  Future<void> _syncDividends(_Run run, HistoryCatchUpStage stage) async {
    final recentFrom = _recentDividendsFrom(run.dataDate);
    final summary = await _dividends.backfill(
      now: _clock.now(),
      maxCalls: _unlimited,
      // 兩個階段不重疊：近的在更早的那個階段才補到的話，不會再評分
      scope: stage == HistoryCatchUpStage.recentDividends
          ? DividendBackfillScope(from: recentFrom)
          : DividendBackfillScope(to: recentFrom.previous),
      shouldStop: run.shouldStop,
      onProgress: (done, total) => run.report(stage, total - done),
    );
    final limited = summary.rateLimitError;
    if (limited != null) throw limited;
    if (summary.unreachable) throw const NetworkException('除權息來源連不上');
  }

  /// 要評哪一天：最近評過的那天；[dataDate] 為止還有更新、兩個市場的行情都
  /// 到齊的一天時，評那一天。從來沒評過時評到齊的最新一天，沒有一天到齊才評
  /// [dataDate]。每次都重查：補到一半時，排程可能已經評了新的一天。
  ///
  /// - 不直接用最新的行情日：下午上櫃先到、上市還沒到時，會寫出只有上櫃的
  ///   清單、蓋掉完整的
  /// - 不只看最近評過的那天：每日更新寫完行情、還沒評分就被關掉時，新的一天
  ///   要等下一次更新才有人評
  /// - 只看到 [dataDate]（這一次開始時的最新行情日）：之後才寫進來的新一天，
  ///   是排程正在更新，它自己會評
  Future<DateTime> _scoringDate(DateTime dataDate) async {
    final scored = await _db.getLatestAnalysisDate();
    final complete = await loadLatestCompleteDay(
      _db,
      from:
          scored ??
          dataDate.subtract(
            const Duration(days: RuleParams.historyRequiredDays),
          ),
      to: dataDate,
    );
    return complete ?? scored ?? dataDate;
  }

  /// 補了評分要用的資料、還沒重新評分。記下之後排程評過更新的一天就不算：
  /// 那次評分用上了在它之前補的。在它之後才補、還沒評分就停下來的那一點，
  /// 等下一次每日更新
  Future<bool> _isUnscored() async {
    final marked = await _db.getSetting(
      DataFreshness.historyCatchUpUnscoredKey,
    );
    if (marked == null || marked.isEmpty) return false;
    final scored = await _db.getLatestAnalysisDate();
    return scored == null ||
        DateContext.formatYmd(scored).compareTo(marked) <= 0;
  }

  /// 補評分要用的資料、或評還沒評過的一天之前先記下來：中途被關掉或評分
  /// 失敗，下次才知道要評分
  Future<void> _markUnscored(_Run run) async {
    run.unscored = true;
    await _db.setSetting(
      DataFreshness.historyCatchUpUnscoredKey,
      DateContext.formatYmd(await _scoringDate(run.dataDate)),
    );
  }

  Future<void> _rescoreIfNeeded(_Run run) async {
    if (!run.unscored || run.shouldStop()) return;
    try {
      if (!await _rescoreDate(await _scoringDate(run.dataDate))) return;
      run.unscored = false;
      run.onRescored();
      await _db.setSetting(DataFreshness.historyCatchUpUnscoredKey, '');
    } catch (e, st) {
      if (run.shouldStop()) return;
      // 同一份資料再算一次也會失敗：這次等補了新的再試，記號留給下次
      run.unscored = false;
      AppLogger.error(_tag, '重新評分失敗', e, st);
    }
  }

  /// 評分從資料日往回看這麼多天，更早的除權息只有畫面用
  CalendarMonth _recentDividendsFrom(DateTime dataDate) => CalendarMonth.of(
    dataDate.subtract(const Duration(days: RuleParams.historyRequiredDays)),
  );

  Future<HistoryCatchUpWork> _measure(DateTime dataDate) async {
    final prices = await loadHistoryCoverage(
      _db,
      _clock.now(),
      dataDate: dataDate,
    );
    final revenue = await _revenue.revenueFileCoverage();
    final companies = {
      for (final stock in await _db.getAllActiveStocks())
        if (StockPatterns.isValidCode(stock.symbol) &&
            !StockPatterns.isEtfCode(stock.symbol))
          stock.symbol,
    };
    final withIncome = await _db.getLatestEpsDatesByOrigin(
      FinancialStatementSyncer.incomeOrigin,
    );
    final indices = await _indices.deepHistoryCoverage();
    return HistoryCatchUpWork({
      HistoryCatchUpStage.prices: (
        remaining: prices.missing,
        total: prices.total,
      ),
      HistoryCatchUpStage.revenue: (
        remaining: revenue.missing,
        total: revenue.total,
      ),
      HistoryCatchUpStage.financials: (
        remaining: companies.where((s) => !withIncome.containsKey(s)).length,
        total: companies.length,
      ),
      HistoryCatchUpStage.indices: (
        remaining: indices.missing,
        total: indices.total,
      ),
      ..._dividendUnits(
        await loadDividendCoverage(_db, now: _clock.now()),
        recentFrom: _recentDividendsFrom(dataDate),
      ),
    });
  }

  /// 除權息的兩個階段。退避中的月份不算剩下的：這幾天再試也一樣
  Map<HistoryCatchUpStage, ({int remaining, int total})> _dividendUnits(
    DividendCoverage coverage, {
    required CalendarMonth recentFrom,
  }) {
    final units = coverage.plan();
    ({int remaining, int total}) count(bool Function(CalendarMonth) inStage) {
      final own = units.where((u) => inStage(u.key.month));
      return (
        remaining: own
            .where((u) => u.action == DividendUnitAction.process)
            .length,
        total: own.length,
      );
    }

    return {
      HistoryCatchUpStage.recentDividends: count(
        (month) => !month.isBefore(recentFrom),
      ),
      HistoryCatchUpStage.dividends: count(
        (month) => month.isBefore(recentFrom),
      ),
    };
  }
}

class _Run {
  _Run({
    required this.dataDate,
    required this.work,
    required this.shouldStop,
    required this.onProgress,
    required this.onRescored,
    required this.ledger,
  });

  final DateTime dataDate;
  final bool Function() shouldStop;
  final void Function(HistoryCatchUpProgress progress) onProgress;
  final void Function() onRescored;
  final MarketDayFetchLedger ledger;
  HistoryCatchUpWork work;
  HistoryCatchUpStage? stage;

  /// 補了評分要用的資料、還沒重新評分
  bool unscored = false;

  void report(HistoryCatchUpStage stage, int remaining, {DateTime? day}) {
    this.stage = stage;
    work = work.withRemaining(stage, remaining);
    onProgress(HistoryCatchUpProgress(stage: stage, work: work, day: day));
  }
}
