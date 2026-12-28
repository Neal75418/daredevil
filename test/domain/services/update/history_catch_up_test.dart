// 一次抓完（HistoryCatchUp）：還缺多少由真的 in-memory DB 算，會連外部網站的
// 五個元件換成假的，記錄被叫的順序與參數；行情與除權息補到的會寫進 DB。
import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/calendar_month.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/market_day_fetch_ledger.dart';
import 'package:daredevil/domain/repositories/fundamental_repository.dart';
import 'package:daredevil/domain/services/update/dividend_backfiller.dart';
import 'package:daredevil/domain/services/update/dividend_coverage.dart';
import 'package:daredevil/domain/services/update/financial_statement_syncer.dart';
import 'package:daredevil/domain/services/update/historical_price_syncer.dart';
import 'package:daredevil/domain/services/update/history_catch_up.dart';
import 'package:daredevil/domain/services/update/history_coverage.dart';
import 'package:daredevil/domain/services/update/market_index_syncer.dart';

class _FakeClock implements AppClock {
  _FakeClock(this.value);
  DateTime value;
  @override
  DateTime now() => value;
}

/// 每個假元件把自己被叫的樣子記進同一份 [log]，順序才看得出來
class _World {
  final log = <String>[];

  /// 名稱 → 那個元件要拋的例外
  final errors = <String, Object>{};

  void call(String name, [String args = '']) {
    log.add(args.isEmpty ? name : '$name $args');
    final error = errors[name];
    if (error != null) throw error;
  }
}

class _Prices extends Fake implements HistoricalPriceSyncer {
  _Prices(this.world, this.db);
  final _World world;
  final AppDatabase db;

  /// 每次呼叫前叫，參數是第幾個
  void Function(int done)? onCall;

  /// 這幾個市場被擋：一筆都補不到，不影響另一個
  Set<String> blockedMarkets = {};
  Object error = const RateLimitException();

  /// 照真的行為：一天一天補，補到的馬上寫進資料庫，喊停也是一天問一次
  @override
  Future<({int rows, Object? error})> syncMissingMarketDays({
    required DateTime date,
    int maxCalls = ApiConfig.historicalMarketDayMaxCallsPerRun,
    bool Function()? shouldStop,
    FutureOr<void> Function(int done, int total, DateTime day)? onProgress,
    MarketDayFetchLedger? ledger,
  }) async {
    world.call('行情', '$maxCalls');
    expect(ledger, isNotNull);
    const symbols = {MarketCode.twse: '2330', MarketCode.tpex: '6488'};
    final counts = await db.getPriceCountsByDayAndMarket(
      startDate: DateTime(2020),
      endDate: date,
    );
    final missing = [
      for (final unit in findMissingMarketDays(
        endDay: date,
        thresholds: {for (final market in symbols.keys) market: 1},
        dayCounts: counts,
      ).take(maxCalls))
        if (!blockedMarkets.contains(unit.$2)) unit,
    ];
    var rows = 0;
    DateTime? current;
    for (final (i, (day, market)) in missing.indexed) {
      if (day != current && shouldStop!()) break;
      current = day;
      await onProgress!(i + 1, missing.length, day);
      onCall?.call(i + 1);
      await db.insertPrices([
        DailyPriceCompanion.insert(symbol: symbols[market]!, date: day),
      ]);
      rows++;
    }
    return (rows: rows, error: blockedMarkets.isEmpty ? null : error);
  }
}

class _Revenue extends Fake implements IFundamentalRepository {
  _Revenue(this.world);
  final _World world;
  int missing = 0;

  @override
  Future<({int missing, int total})> revenueFileCoverage() async =>
      (missing: missing, total: 300);

  @override
  Future<int> syncRevenueFiles({
    bool catchUp = false,
    bool Function()? shouldStop,
    void Function(int done, int total)? onProgress,
  }) async {
    world.call('月營收', catchUp ? '全部' : '一輪');
    expect(shouldStop, isNotNull);
    // 真的清單比「缺幾個」多：最新月與重抓的也在裡面
    for (var i = 1; i <= missing + 4; i++) {
      onProgress!(i, missing + 4);
    }
    missing = 0;
    return 1;
  }
}

class _Financials extends Fake implements FinancialStatementSyncer {
  _Financials(this.world);
  final _World world;

  /// 要查幾家
  int companies = 0;

  /// 每次呼叫寫入幾季，用完回 0
  List<int> equity = [];
  Set<String>? priority;

  @override
  Future<int> syncMissingIncome({
    required DateTime date,
    Set<String> priority = const {},
    int maxBatches = ApiConfig.financialMaxBatchesPerRun,
    bool Function()? shouldStop,
    void Function(int done, int total)? onProgress,
  }) async {
    world.call('財報');
    expect(maxBatches, greaterThan(100000));
    expect(shouldStop, isNotNull);
    this.priority = priority;
    for (var i = 1; i <= companies; i++) {
      onProgress!(i, companies);
    }
    return companies;
  }

  @override
  Future<int> syncEquityHistory({required DateTime date}) async {
    world.call('權益');
    return equity.isEmpty ? 0 : equity.removeAt(0);
  }
}

class _Indices extends Fake implements MarketIndexSyncer {
  _Indices(this.world);
  final _World world;
  int missing = 0;

  @override
  Future<({int missing, int total})> deepHistoryCoverage() async =>
      (missing: missing, total: 250);

  @override
  Future<int> backfillDeepHistory({
    int maxDays = ApiConfig.indexBackfillMaxDaysPerRun,
    bool Function()? shouldStop,
    void Function(int done, int total)? onProgress,
  }) async {
    world.call('指數', '$maxDays');
    expect(shouldStop, isNotNull);
    for (var i = 1; i <= missing; i++) {
      onProgress!(i, missing);
    }
    missing = 0;
    return 1;
  }
}

class _Dividends extends Fake implements DividendBackfiller {
  _Dividends(this.world, this.db);
  final _World world;
  final AppDatabase db;

  RateLimitException? rateLimit;
  bool unreachable = false;

  @override
  Future<DividendBackfillSummary> backfill({
    required DateTime now,
    required int maxCalls,
    DividendBackfillScope scope = const DividendBackfillScope(),
    DividendBackfillBreaker? breaker,
    bool Function()? shouldStop,
    void Function(int done, int total)? onProgress,
  }) async {
    world.call('除權息', '${scope.from ?? ''}～${scope.to ?? ''}');
    expect(maxCalls, greaterThan(100000));
    expect(shouldStop, isNotNull);
    final todo = [
      for (final unit in (await loadDividendCoverage(
        db,
        now: now,
      )).plan(from: scope.from, to: scope.to))
        if (unit.action == DividendUnitAction.process) unit.key,
    ];
    if (rateLimit == null && !unreachable) {
      await _complete(db, todo);
      for (var i = 1; i <= todo.length; i++) {
        onProgress!(i, todo.length);
      }
    }
    return DividendBackfillSummary(
      calls: 1,
      maxCalls: maxCalls,
      completed: const [],
      failures: const [],
      marketStops: const {},
      rateLimitError: rateLimit,
      stoppedAt: null,
      unreachable: unreachable,
      coverage: await loadDividendCoverage(db, now: now),
    );
  }
}

Future<void> _complete(AppDatabase db, Iterable<DividendMonthKey> units) =>
    db.batch((batch) {
      for (final (:market, :month) in units) {
        batch.insert(
          db.dividendMonthLedger,
          DividendMonthLedgerEntry(
            market: market,
            year: month.year,
            month: month.month,
            completedAt: DateTime(2026, 12, 26),
            listedRows: 1,
            knownRows: 1,
            skippedSymbols: '',
            pricesRecorded: true,
          ),
        );
      }
    });

void main() {
  final now = DateTime(2026, 12, 26, 12);
  final dataDate = DateTime(2026, 12, 24);
  // 評分往回看 400 天落在 2025-11
  const recentFrom = CalendarMonth(2025, 11);

  late AppDatabase db;
  late _World world;
  late _Prices prices;
  late _Revenue revenue;
  late _Financials financials;
  late _Indices indices;
  late _Dividends dividends;
  late HistoryCatchUp catchUp;
  late List<HistoryCatchUpProgress> progress;
  late bool stop;
  late _FakeClock clock;

  /// 評分的回傳值；false＝有更新在跑，沒有評分
  late bool rescored;

  /// 評分了哪幾天
  late List<DateTime> scoredDates;

  /// 評分當下叫
  void Function()? onRescore;

  void build() {
    db = AppDatabase.forTesting();
    prices = _Prices(world, db);
    dividends = _Dividends(world, db);
    catchUp = HistoryCatchUp(
      database: db,
      prices: prices,
      revenue: revenue,
      financials: financials,
      indices: indices,
      dividends: dividends,
      rescore: (date) async {
        scoredDates.add(date);
        onRescore?.call();
        world.call('評分');
        return rescored;
      },
      popularStocks: const ['2317'],
      clock: clock,
    );
  }

  setUp(() {
    world = _World();
    revenue = _Revenue(world);
    financials = _Financials(world);
    indices = _Indices(world);
    progress = [];
    stop = false;
    rescored = true;
    scoredDates = [];
    onRescore = null;
    clock = _FakeClock(now);
    build();
  });
  tearDown(() => db.close());

  Future<HistoryCatchUpOutcome> run() => catchUp.run(
    shouldStop: () => stop,
    onProgress: progress.add,
    onRescored: () => world.log.add('重讀'),
  );

  Future<void> addStocks() => db.upsertStocks([
    StockMasterCompanion.insert(
      symbol: '2330',
      name: '2330',
      market: MarketCode.twse,
    ),
    StockMasterCompanion.insert(
      symbol: '6488',
      name: '6488',
      market: MarketCode.tpex,
    ),
    // 財報只算四碼、非 ETF 的公司。一個市場只多一檔：行情有一半的檔數就算
    // 齊，再多的話下面每天一檔的行情會不夠
    for (final (symbol, market) in [
      ('0050', MarketCode.twse),
      ('2881A', MarketCode.tpex),
    ])
      StockMasterCompanion.insert(symbol: symbol, name: symbol, market: market),
  ]);

  Future<void> addPrices(
    DateTime day, {
    List<String> symbols = const ['2330', '6488'],
  }) => db.insertPrices([
    for (final symbol in symbols)
      DailyPriceCompanion.insert(symbol: symbol, date: day),
  ]);

  Future<void> addAnalysis(DateTime day) => db.insertAnalysis(
    DailyAnalysisCompanion.insert(symbol: '2330', date: day, trendState: 'UP'),
  );

  Future<void> addIncome() => db.insertFinancialData([
    for (final symbol in ['2330', '6488'])
      FinancialDataCompanion.insert(
        symbol: symbol,
        date: DateTime(2026, 9, 30),
        statementType: 'INCOME',
        dataType: 'EPS',
        originName: const Value(FinancialStatementSyncer.incomeOrigin),
      ),
  ]);

  /// 除了指定的以外都補齊。[missingPrices] 從最舊的開始缺，一定是偶數
  /// （一天兩個市場）。[scored] 是評分過的那一天，null 時沒有評分過。
  /// [tpexOnlyToday]：現在是 12/24 下午，上櫃有當天的行情、上市還沒有。
  Future<void> prepare({
    int missingPrices = 0,
    int missingRevenue = 0,
    int missingIndices = 0,
    int missingRecentDividends = 0,
    int missingOldDividends = 0,
    bool hasIncome = true,
    int? scored = 24,
    bool tpexOnlyToday = false,
  }) async {
    if (tpexOnlyToday) clock.value = DateTime(2026, 12, 24, 15);
    await addStocks();
    await addPrices(dataDate, symbols: ['6488', if (!tpexOnlyToday) '2330']);
    if (scored != null) await addAnalysis(DateTime(2026, 12, scored));
    final all = findMissingMarketDays(
      endDay: historyEndDay(clock.value, dataDate: dataDate),
      thresholds: {MarketCode.twse: 1, MarketCode.tpex: 1},
      dayCounts: const {},
    );
    final have = {
      for (final (day, _) in all.take(all.length - missingPrices)) day,
    };
    await db.insertPrices([
      for (final day in have)
        for (final symbol in ['2330', '6488'])
          DailyPriceCompanion.insert(symbol: symbol, date: day),
    ]);
    revenue.missing = missingRevenue;
    indices.missing = missingIndices;
    final units = [
      for (final unit in (await loadDividendCoverage(db, now: now)).plan())
        unit.key,
    ];
    final recent = units.where((u) => !u.month.isBefore(recentFrom));
    final old = units.where((u) => u.month.isBefore(recentFrom));
    await _complete(db, [
      ...recent.skip(missingRecentDividends),
      ...old.skip(missingOldDividends),
    ]);
    if (hasIncome) await addIncome();
  }

  group('要不要連續補（plan）', () {
    test('還沒有任何行情：不跑', () async {
      await addStocks();
      expect(await catchUp.plan(), isNull);
    });

    test('全新安裝：每個階段都回報還剩多少', () async {
      await prepare(
        missingPrices: 200,
        missingRevenue: 290,
        missingIndices: 180,
        missingRecentDividends: 20,
        missingOldDividends: 90,
        hasIncome: false,
      );
      final work = (await catchUp.plan())!;
      expect(
        {
          for (final stage in HistoryCatchUpStage.values)
            stage: work.remaining(stage),
        },
        {
          HistoryCatchUpStage.prices: 200,
          HistoryCatchUpStage.recentDividends: 20,
          HistoryCatchUpStage.revenue: 290,
          HistoryCatchUpStage.financials: 2,
          HistoryCatchUpStage.indices: 180,
          HistoryCatchUpStage.dividends: 90,
        },
      );
      expect(work.total(HistoryCatchUpStage.prices), greaterThan(500));
      // 2025-11～2026-11 共 13 個月、兩個市場
      expect(work.total(HistoryCatchUpStage.recentDividends), 26);
      expect(work.total(HistoryCatchUpStage.financials), 2);
    });

    const runs = ApiConfig.historicalMarketDayMaxCallsPerRun;
    const files = ApiConfig.mopsRevenueMissingPerRun;
    const units = ApiConfig.historyCatchUpMinDividendUnits;
    for (final (name, limit, setup) in [
      ('行情', runs, (int n) => prepare(missingPrices: n)),
      ('月營收', files, (int n) => prepare(missingRevenue: n)),
      (
        '除權息（近的與更早的合計）',
        units,
        (int n) =>
            prepare(missingRecentDividends: 6, missingOldDividends: n - 6),
      ),
    ]) {
      test('$name：每日更新補得完的量不跑，超過才跑', () async {
        await setup(limit);
        expect(await catchUp.plan(), isNull);
        await db.close();

        build();
        await setup(limit + 2);
        expect(await catchUp.plan(), isNotNull);
      });
    }

    test('新的一天還沒評分、沒有東西要補：不跑，排程可能正在更新', () async {
      await prepare(scored: 23);
      expect(await catchUp.plan(), isNull);
    });

    test('只缺指數或財報：留給每日更新', () async {
      await prepare(missingIndices: 200, hasIncome: false);
      expect(await catchUp.plan(), isNull);
    });

    test('退避中的除權息月份不算：這幾天再試也一樣', () async {
      await prepare(missingRecentDividends: 20);
      expect(await catchUp.plan(), isNotNull);
      final units = (await loadDividendCoverage(db, now: now)).plan();
      await db.batch((batch) {
        for (final (:key, :action) in units) {
          if (action != DividendUnitAction.process) continue;
          batch.insert(
            db.dividendMonthFailure,
            DividendMonthFailureEntry(
              market: key.market,
              year: key.month.year,
              month: key.month.month,
              failCount: ApiConfig.dividendBackfillBackoffAfterFailures,
              lastFailedAt: now.subtract(const Duration(hours: 1)),
              lastError: 'x',
              failedSymbols: '',
              listOk: false,
            ),
          );
        }
      });
      expect(await catchUp.plan(), isNull);
    });
  });

  group('順序與重新評分', () {
    test('全新安裝：由近到遠，三個時機各評分一次', () async {
      await prepare(
        missingPrices: 200,
        missingRevenue: 290,
        missingIndices: 180,
        missingRecentDividends: 20,
        missingOldDividends: 90,
        hasIncome: false,
      );
      final total = (await catchUp.plan())!.total(HistoryCatchUpStage.prices);

      final result = await run();

      expect(world.log, [
        '行情 $total',
        '評分',
        '重讀',
        '評分',
        '重讀',
        '除權息 2025-11～',
        '月營收 全部',
        '財報',
        '權益',
        '評分',
        '重讀',
        '指數 250',
        '除權息 ～2025-10',
      ]);
      expect(result, HistoryCatchUpOutcome.completed);
    });

    test('行情補了一段就先評分，評分完才繼續補', () async {
      const first = ApiConfig.historyCatchUpFirstScoreCalls;
      await prepare(missingPrices: first + 2);
      prices.onCall = (done) => world.log.add('第 $done 個');
      await run();
      final steps = world.log.skip(first - 1).toList();
      expect(steps, [
        '第 ${first - 1} 個',
        '第 $first 個',
        '評分',
        '重讀',
        '第 ${first + 1} 個',
        '第 ${first + 2} 個',
        '評分',
        '重讀',
      ]);
    });

    test('行情缺得不多：補完才評分一次', () async {
      await prepare(missingPrices: ApiConfig.historyCatchUpFirstScoreCalls);
      await run();
      expect(world.log, [startsWith('行情 '), '評分', '重讀']);
    });

    test('評分時先前補到的行情都已經在資料庫裡', () async {
      const first = ApiConfig.historyCatchUpFirstScoreCalls;
      await prepare(missingPrices: first + 40);
      final before = (await catchUp.plan())!;
      final left = <Future<int>>[];
      onRescore = () => left.add(
        loadHistoryCoverage(
          db,
          now,
          dataDate: dataDate,
        ).then((coverage) => coverage.missing),
      );
      await run();
      expect(before.remaining(HistoryCatchUpStage.prices), first + 40);
      expect(await Future.wait(left), [40, 0]);
    });

    group('評分哪一天', () {
      test('上櫃有今天的行情、上市還沒有：評最近評過的那天', () async {
        await prepare(missingRevenue: 30, scored: 23, tpexOnlyToday: true);
        await run();
        expect(scoredDates, [DateTime(2026, 12, 23)]);
      });

      test('每日更新寫完行情、還沒評分就被關掉：一開始就評新的那天', () async {
        await prepare(missingRevenue: 30, scored: 22);
        await addPrices(DateTime(2026, 12, 23));
        await run();
        expect(world.log.take(3), ['評分', '重讀', '月營收 全部']);
        expect(scoredDates.toSet(), {dataDate});
      });

      test('最近評過的那天只有一個市場的行情：還是評那天', () async {
        await prepare(missingRevenue: 30, tpexOnlyToday: true);
        await run();
        expect(scoredDates, [dataDate]);
      });

      test('從來沒有評分過：一開始就評，評兩個市場都到齊的最新一天', () async {
        await prepare(missingRevenue: 30, scored: null, tpexOnlyToday: true);
        await run();
        expect(world.log.take(3), ['評分', '重讀', '月營收 全部']);
        expect(scoredDates.toSet(), {DateTime(2026, 12, 23)});
      });

      test('從來沒有評分過，也沒有一天到齊：先評最新的行情日', () async {
        await addStocks();
        await addPrices(dataDate, symbols: ['6488']);
        await run();
        expect(scoredDates.first, dataDate);
      });

      test('補到一半，排程寫完新一天的行情、還沒評分：不搶著評，排程會評', () async {
        await prepare(
          missingPrices: ApiConfig.historyCatchUpFirstScoreCalls + 6,
        );
        final written = <Future<void>>[];
        prices.onCall = (done) {
          if (done == 1) written.add(addPrices(DateTime(2026, 12, 25)));
        };
        await run();
        await Future.wait(written);
        expect(scoredDates.toSet(), {dataDate});
      });

      test('補到一半，排程更新到新的一天：改評新的那天', () async {
        await prepare(
          missingPrices: ApiConfig.historyCatchUpFirstScoreCalls + 6,
        );
        final next = DateTime(2026, 12, 25);
        final written = <Future<void>>[];
        prices.onCall = (done) {
          if (done == ApiConfig.historyCatchUpFirstScoreCalls + 2) {
            written.add(addPrices(next).then((_) => addAnalysis(next)));
          }
        };
        await run();
        await Future.wait(written);
        expect(scoredDates, [dataDate, next]);
        expect(await catchUp.plan(), isNull);
      });
    });

    test('隔一陣子才打開：評分用得到的除權息從資料日往回算', () async {
      // 從今天算的話 2025-11 會被當成只有畫面用
      clock.value = DateTime(2027, 1, 10);
      await prepare(missingRecentDividends: 26);
      final work = (await catchUp.plan())!;
      expect(work.remaining(HistoryCatchUpStage.recentDividends), 28);
      await run();
      expect(world.log, ['除權息 2025-11～', '評分', '重讀']);
    });

    test('只缺畫面用的資料：不重新評分', () async {
      await prepare(missingIndices: 10, missingOldDividends: 20);
      await run();
      expect(world.log, ['指數 250', '除權息 ～2025-10']);
    });

    test('都齊了：什麼都不做', () async {
      await prepare();
      final result = await run();
      expect(world.log, isEmpty);
      expect(result, HistoryCatchUpOutcome.completed);
    });

    for (final (name, setup) in [
      ('評分失敗', () => world.errors['評分'] = StateError('x')),
      ('有更新在跑、沒有評分', () => rescored = false),
    ]) {
      test('$name：不叫畫面重讀，其餘照補，下次再評分', () async {
        await prepare(missingPrices: 40, missingRevenue: 30);
        setup();
        expect(await run(), HistoryCatchUpOutcome.completed);
        expect(world.log.first, startsWith('行情 '));
        expect(world.log, contains('月營收 全部'));
        expect(world.log.where((l) => l == '評分').length, greaterThan(1));
        expect(world.log, isNot(contains('重讀')));

        world
          ..errors.clear()
          ..log.clear();
        rescored = true;
        expect((await catchUp.plan())!.remainingUnits, 0);
        await run();
        expect(world.log, ['評分', '重讀']);
        expect(await catchUp.plan(), isNull);
      });
    }

    for (final (name, scored, revenue, dividends) in [
      ('新的一天', 23, 30, 0),
      ('新的一天（只剩畫面用的要補）', 23, 0, 20),
      ('第一次', null, 30, 0),
    ]) {
      test('$name的評分失敗、資料都補完了：下次還會評分', () async {
        await prepare(
          missingRevenue: revenue,
          missingOldDividends: dividends,
          scored: scored,
        );
        world.errors['評分'] = StateError('x');
        expect(await run(), HistoryCatchUpOutcome.completed);
        expect((await catchUp.plan())!.remainingUnits, 0);
      });
    }

    test('每家公司的財報查一次，權益補到沒有為止；自選與熱門排前面', () async {
      await prepare(hasIncome: false);
      await db.addToWatchlist('6488');
      financials
        ..companies = 2
        ..equity = [2];
      await run();
      expect(world.log.take(4), ['財報', '權益', '權益', '評分']);
      expect(financials.priority, {'6488', '2317'});
    });
  });

  group('來源失敗', () {
    Future<void> everything() => prepare(
      missingPrices: 40,
      missingRevenue: 30,
      missingIndices: 10,
      missingRecentDividends: 2,
      missingOldDividends: 2,
      hasIncome: false,
    );
    const stages = [
      '行情',
      '除權息 2025-11～',
      '月營收',
      '財報',
      '權益',
      '指數',
      '除權息 ～2025-10',
    ];
    List<String> called() => [
      for (final stage in stages)
        if (world.log.any((l) => l.startsWith(stage))) stage,
    ];

    for (final (stage, setup) in [
      (
        '行情',
        () => prices
          ..blockedMarkets = {MarketCode.twse}
          ..error = const NetworkException('x'),
      ),
      ('除權息', () => dividends.unreachable = true),
      ('月營收', () => world.errors['月營收'] = const NetworkException('x')),
      ('財報', () => world.errors['財報'] = const NetworkException('x')),
      ('權益', () => world.errors['權益'] = const NetworkException('x')),
      ('指數', () => world.errors['指數'] = const NetworkException('x')),
    ]) {
      test('$stage連不上：其餘照補，最後回報被擋', () async {
        await everything();
        setup();
        expect(await run(), HistoryCatchUpOutcome.blocked);
        expect(called(), stages);
      });
    }

    for (final (stage, setup, skipped) in [
      (
        '行情',
        () => prices.blockedMarkets = {MarketCode.twse},
        {'除權息 2025-11～', '指數', '除權息 ～2025-10'},
      ),
      (
        '除權息',
        () => dividends.rateLimit = const RateLimitException(),
        {'指數', '除權息 ～2025-10'},
      ),
      (
        '指數',
        () => world.errors['指數'] = const RateLimitException(),
        {'除權息 ～2025-10'},
      ),
    ]) {
      test('$stage被限流：這次不再打證交所與櫃買，其他網站照補、照評分', () async {
        await everything();
        setup();
        expect(await run(), HistoryCatchUpOutcome.blocked);
        expect(called(), [
          for (final s in stages)
            if (!skipped.contains(s)) s,
        ]);
        expect(
          world.log.lastIndexOf('評分'),
          greaterThan(world.log.indexOf('權益')),
        );
      });
    }

    test('一個市場的行情被擋：另一個補到底，照樣馬上評分', () async {
      await prepare(missingPrices: 400, missingRevenue: 30);
      prices.blockedMarkets = {MarketCode.twse};
      expect(await run(), HistoryCatchUpOutcome.blocked);
      expect(world.log, [
        startsWith('行情 '),
        '評分',
        '重讀',
        '評分',
        '重讀',
        '月營收 全部',
        '評分',
        '重讀',
      ]);
      expect(
        (await catchUp.plan())!.remaining(HistoryCatchUpStage.prices),
        200,
      );
    });

    test('單季財報與權益都失敗：後面的階段照補', () async {
      await everything();
      world.errors['財報'] = const ParseException('x');
      world.errors['權益'] = const NetworkException('x');
      expect(await run(), HistoryCatchUpOutcome.blocked);
      expect(called(), stages);
    });

    test('單季財報連不上、權益內容不對：還是要回報被擋', () async {
      await everything();
      world.errors['財報'] = const NetworkException('x');
      world.errors['權益'] = const ParseException('x');
      expect(await run(), HistoryCatchUpOutcome.blocked);
    });

    for (final error in [const ParseException('x'), StateError('x')]) {
      test('${error.runtimeType}：不算被擋，等也沒用', () async {
        await everything();
        world.errors['月營收'] = error;
        final result = await run();
        expect(result, HistoryCatchUpOutcome.completed);
        expect(called(), stages);
      });
    }

    test('什麼都沒補到：回報 stuck', () async {
      await prepare(missingPrices: 40);
      prices.blockedMarkets = {MarketCode.twse, MarketCode.tpex};
      final result = await run();
      expect(result, HistoryCatchUpOutcome.stuck);
    });
  });

  group('喊停', () {
    test('補行情到一半：不評分、不做後面的', () async {
      await prepare(missingPrices: 200, missingRevenue: 30);
      prices.onCall = (done) => stop = done >= 3;
      final result = await run();
      expect(result, HistoryCatchUpOutcome.stopped);
      expect(world.log, [startsWith('行情 ')]);
    });

    /// 喊停後剩下的由每日更新補完，或本來就不多
    Future<void> expectScoredNextTime() async {
      stop = false;
      world.log.clear();
      expect(await catchUp.plan(), isNotNull);
      expect(await run(), HistoryCatchUpOutcome.completed);
      expect(world.log.reversed.take(2), ['重讀', '評分']);
      expect(await catchUp.plan(), isNull);
    }

    test('月營收補完、財報補到一半：下次會接著補並評分', () async {
      await prepare(missingRevenue: 30, hasIncome: false);
      final result = await catchUp.run(
        shouldStop: () => world.log.contains('財報'),
        onProgress: progress.add,
        onRescored: () {},
      );
      expect(result, HistoryCatchUpOutcome.stopped);
      expect(world.log, ['月營收 全部', '財報']);
      await expectScoredNextTime();
    });

    test('第一次評分之後又補了一些：剩下的不多，下次也會評分', () async {
      await prepare(missingPrices: ApiConfig.historyCatchUpFirstScoreCalls + 6);
      prices.onCall = (done) =>
          stop = done >= ApiConfig.historyCatchUpFirstScoreCalls + 2;
      expect(await run(), HistoryCatchUpOutcome.stopped);
      expect(world.log, [startsWith('行情 '), '評分', '重讀']);
      await expectScoredNextTime();
    });

    test('每次只補一小段就被喊停：下次一開始就評分', () async {
      const each = ApiConfig.historyCatchUpFirstScoreCalls - 10;
      await prepare(missingPrices: 500);
      for (final left in [500 - each, 500 - each * 2]) {
        stop = false;
        world.log.clear();
        prices.onCall = (done) => stop = done >= each;
        expect(await run(), HistoryCatchUpOutcome.stopped);
        final work = (await catchUp.plan())!;
        expect(work.remaining(HistoryCatchUpStage.prices), left);
      }
      expect(world.log, ['評分', '重讀', startsWith('行情 ')]);
    });

    test('上市還沒有今天的行情：補到一半停下來，下次一樣會評分', () async {
      await prepare(missingRevenue: 30, scored: 23, tpexOnlyToday: true);
      await catchUp.run(
        shouldStop: () => world.log.isNotEmpty,
        onProgress: progress.add,
        onRescored: () {},
      );
      expect(world.log, ['月營收 全部']);
      await expectScoredNextTime();
      expect(scoredDates, [DateTime(2026, 12, 23)]);
    });

    test('補到一半停下來，之後每日更新寫完行情、還沒評分就被關掉：下次評新的那天', () async {
      await prepare(missingRevenue: 30, scored: 23, tpexOnlyToday: true);
      await catchUp.run(
        shouldStop: () => world.log.isNotEmpty,
        onProgress: progress.add,
        onRescored: () {},
      );
      clock.value = now;
      await addPrices(dataDate);
      await expectScoredNextTime();
      expect(scoredDates, [dataDate]);
    });

    test('只補了畫面用的：下次不必評分', () async {
      await prepare(missingIndices: 10, missingOldDividends: 6);
      await catchUp.run(
        shouldStop: () => world.log.isNotEmpty,
        onProgress: progress.add,
        onRescored: () {},
      );
      expect(world.log, ['指數 250']);
      expect(await catchUp.plan(), isNull);
    });

    test('補到一半停下來，之後每日更新評了新的一天：已經用上了，不必再評', () async {
      await prepare(missingRevenue: 30, scored: 23, tpexOnlyToday: true);
      await catchUp.run(
        shouldStop: () => world.log.isNotEmpty,
        onProgress: progress.add,
        onRescored: () {},
      );
      await addPrices(dataDate);
      await addAnalysis(dataDate);
      world.log.clear();
      expect(await catchUp.plan(), isNull);
      await run();
      expect(world.log, isEmpty);
    });

    test('評完了、卻沒有寫出任何分析：不會每次打開都重跑', () async {
      await prepare(missingRevenue: 30, scored: null);
      expect(await run(), HistoryCatchUpOutcome.completed);
      expect(await catchUp.plan(), isNull);
    });

    // App 要關時資料庫會先關掉，做到一半的那一步一定會拋錯
    for (final step in ['月營收', '評分']) {
      test('喊停後$step拋出的錯誤：不送錯誤報告，也不算被擋', () async {
        final reported = <Object>[];
        AppLogger.setSentryDelegates(
          capture: (error, _, _, _) => reported.add(error),
        );
        addTearDown(AppLogger.setSentryDelegates);
        await prepare(missingRevenue: 30, missingIndices: 5);
        world.errors[step] = StateError('資料庫已經關掉');
        Future<HistoryCatchUpOutcome> runUntil(bool Function() shouldStop) =>
            catchUp.run(
              shouldStop: shouldStop,
              onProgress: progress.add,
              onRescored: () {},
            );

        final stopped = await runUntil(
          () => world.log.any((l) => l.startsWith(step)),
        );
        expect(stopped, HistoryCatchUpOutcome.stopped);
        expect(world.log.last, startsWith(step));
        expect(reported, isEmpty);

        // 對照：沒有喊停時同一個錯誤要送出去
        world.log.clear();
        revenue.missing = 30;
        expect(await runUntil(() => false), HistoryCatchUpOutcome.completed);
        expect(reported, everyElement(isA<StateError>()));
        expect(reported, isNotEmpty);
      });
    }

    test('財報補到一半喊停：不評分', () async {
      await prepare(missingIndices: 5, hasIncome: false);
      final result = await catchUp.run(
        shouldStop: () => world.log.isNotEmpty,
        onProgress: progress.add,
        onRescored: () {},
      );
      expect(result, HistoryCatchUpOutcome.stopped);
      expect(world.log, ['財報']);
    });

    test('下一次從資料庫算起，接著補', () async {
      await prepare(missingPrices: 200);
      prices.onCall = (done) => stop = done >= 40;
      await run();
      stop = false;
      final work = (await catchUp.plan())!;
      expect(work.remaining(HistoryCatchUpStage.prices), 160);
    });
  });

  group('進度', () {
    test('行情回報補到哪一天，剩餘一路減到 0', () async {
      await prepare(missingPrices: 120);
      await run();
      final reported = progress.where((p) => p.day != null).toList();
      expect(reported, hasLength(120));
      expect(
        [
          for (final p in reported)
            p.work.remaining(HistoryCatchUpStage.prices),
        ],
        [for (var left = 119; left >= 0; left--) left],
      );
      final days = [for (final p in reported) p.day!];
      expect(days, [...days]..sort((a, b) => b.compareTo(a)));
    });

    test('每個階段一開始就回報，剩餘不會超過或低於實際範圍', () async {
      await prepare(
        missingRevenue: 30,
        missingIndices: 3,
        missingRecentDividends: 4,
        hasIncome: false,
      );
      financials.companies = 5;
      await run();
      expect(
        {for (final p in progress) p.stage},
        {
          HistoryCatchUpStage.recentDividends,
          HistoryCatchUpStage.revenue,
          HistoryCatchUpStage.financials,
          HistoryCatchUpStage.indices,
        },
      );
      final first = {
        for (final p in progress.reversed) p.stage: p.work.remaining(p.stage),
      };
      expect(first, {
        HistoryCatchUpStage.recentDividends: 4,
        HistoryCatchUpStage.revenue: 30,
        HistoryCatchUpStage.financials: 2,
        HistoryCatchUpStage.indices: 3,
      });
      expect(progress.last.work.remainingUnits, 0);
      expect(
        [
          for (final p in progress)
            if (p.stage == HistoryCatchUpStage.financials)
              p.work.remaining(p.stage),
        ],
        // 要查的比「一筆都沒有的」多：缺最新一季的也在裡面
        [2, 2, 2, 2, 1, 0],
      );
    });

    test('除權息一個月一個月減', () async {
      await prepare(missingRecentDividends: 3, missingOldDividends: 2);
      await run();
      List<int> reported(HistoryCatchUpStage stage) => [
        for (final p in progress)
          if (p.stage == stage) p.work.remaining(stage),
      ];
      expect(reported(HistoryCatchUpStage.recentDividends), [3, 2, 1, 0]);
      expect(reported(HistoryCatchUpStage.dividends), [2, 1, 0]);
    });
  });

  group('HistoryCatchUpWork', () {
    HistoryCatchUpWork work(Map<HistoryCatchUpStage, (int, int)> units) =>
        HistoryCatchUpWork({
          for (final stage in HistoryCatchUpStage.values)
            stage: (
              remaining: units[stage]?.$1 ?? 0,
              total: units[stage]?.$2 ?? 0,
            ),
        });

    test('還要多久、多大、完成幾成都照各階段的量測值換算', () {
      final w = work({
        HistoryCatchUpStage.prices: (500, 500),
        HistoryCatchUpStage.dividends: (0, 100),
      });
      // 500 × 1.8 秒＝900 秒；500 × 245 KB ≈ 120 MB
      expect(w.timeLeft, const Duration(minutes: 15));
      expect(w.megabytesLeft, 120);
      // 除權息的 1300 秒已完成、行情的 900 秒還沒
      expect(w.fraction, closeTo(1300 / 2200, 1e-9));
    });

    test('剩不到 1 MB 也說 1 MB', () {
      final w = work({HistoryCatchUpStage.dividends: (45, 60)});
      expect(w.megabytesLeft, 1);
      expect(work({}).megabytesLeft, 0);
    });

    test('沒有東西要補：0 秒、完成', () {
      expect(work({}).timeLeft, Duration.zero);
      expect(work({}).fraction, 1);
    });
  });
}
