// Stage 3 Commit C1 — tool/backfill.dart unit tests
//
// 用 mocktail mock 各 repository interface 與 AppDatabase 驗證 Backfiller 的行為：
// - Phase 順序正確
// - 單日失敗被記入 failedSymbols 但不中斷迴圈
// - RateLimitException / NetworkException 立即 rethrow
// - Dry-run 不呼叫任何 sync method
// - Symbols whitelist 優先於 stock master 查詢
//
// 不測試真實 API — 那些由 operational run 驗證。
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/repositories/fundamental_repository.dart';
import 'package:daredevil/domain/repositories/institutional_repository.dart';
import 'package:daredevil/domain/repositories/price_repository.dart';
import 'package:daredevil/domain/repositories/stock_repository.dart';
import 'package:daredevil/domain/repositories/trading_repository.dart';
import 'package:daredevil/domain/services/update/financial_statement_syncer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../tool/backfill.dart';

class _MockDb extends Mock implements AppDatabase {}

class _MockStockRepo extends Mock implements IStockRepository {}

class _MockPriceRepo extends Mock implements IPriceRepository {}

class _MockInstitutionalRepo extends Mock implements IInstitutionalRepository {}

class _MockFundamentalRepo extends Mock implements IFundamentalRepository {}

class _MockFinancials extends Mock implements FinancialStatementSyncer {}

class _MockTradingRepo extends Mock implements ITradingRepository {}

MarketDayBackfillResult _backfilled(int rows) =>
    MarketDayBackfillResult(rows: rows, basePrice: BasePriceStatus.skipped);

void main() {
  late _MockDb db;
  late _MockStockRepo stockRepo;
  late _MockPriceRepo priceRepo;
  late _MockInstitutionalRepo institutionalRepo;
  late _MockFundamentalRepo fundamentalRepo;
  late _MockFinancials financials;
  late _MockTradingRepo tradingRepo;
  late BackfillDeps deps;
  late List<String> logs;

  setUpAll(() {
    registerFallbackValue(DateTime(2024, 1, 1));
  });

  setUp(() {
    db = _MockDb();
    stockRepo = _MockStockRepo();
    priceRepo = _MockPriceRepo();
    institutionalRepo = _MockInstitutionalRepo();
    fundamentalRepo = _MockFundamentalRepo();
    financials = _MockFinancials();
    tradingRepo = _MockTradingRepo();

    deps = BackfillDeps(
      db: db,
      stockRepo: stockRepo,
      priceRepo: priceRepo,
      institutionalRepo: institutionalRepo,
      fundamentalRepo: fundamentalRepo,
      financials: financials,
      tradingRepo: tradingRepo,
    );

    logs = [];

    // Defaults — 各 sync method 回傳固定列數，供測試手算預期值
    when(() => stockRepo.syncStockList()).thenAnswer((_) async => 1300);
    when(
      () => priceRepo.syncStockPrices(
        any(),
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) async => 100);
    when(
      () => fundamentalRepo.syncRevenueFiles(catchUp: any(named: 'catchUp')),
    ).thenAnswer((_) async => 100);
    when(
      () => financials.syncIncome(any(), since: any(named: 'since')),
    ).thenAnswer(
      (inv) async => (
        companies: (inv.positionalArguments[0] as List).length,
        rows: (inv.positionalArguments[0] as List).length * 8,
        error: null,
      ),
    );
    when(
      () => fundamentalRepo.syncTwseValuationForDate(any()),
    ).thenAnswer((_) async => 500);
    when(
      () => fundamentalRepo.syncTpexValuationForDate(any()),
    ).thenAnswer((_) async => 300);
    when(() => db.getAllActiveStocks()).thenAnswer((_) async => const []);
    // Default: 該日尚無既有估值 rows → 不觸發 valuation per-day skip
    when(
      () => db.countValuationsByDateAndMarket(any(), any()),
    ).thenAnswer((_) async => 0);

    // Default: stock_master 沒 cache 任何 symbol → 全部 fallback 為 TWSE。
    // 個別測試需要 TPEx batch path 時自行 override。
    when(
      () => db.getStocksBatch(any()),
    ).thenAnswer((_) async => <String, StockMasterEntry>{});
    // Default: TWSE / TPEx batch backfill 預設 no-op（每天 0 rows）。
    // 個別測試要驗 batch path 時自行 override。
    when(
      () => priceRepo.backfillTwsePricesByDate(
        date: any(named: 'date'),
        targetSymbols: any(named: 'targetSymbols'),
        withBasePrices: any(named: 'withBasePrices'),
      ),
    ).thenAnswer((_) async => _backfilled(0));
    when(
      () => priceRepo.backfillTpexPricesByDate(
        date: any(named: 'date'),
        targetSymbols: any(named: 'targetSymbols'),
        withBasePrices: any(named: 'withBasePrices'),
      ),
    ).thenAnswer((_) async => _backfilled(0));
    // Default: institutional batch backfill 預設 no-op（每天 0 rows）。
    when(
      () => institutionalRepo.backfillInstitutionalByDate(
        date: any(named: 'date'),
        targetSymbols: any(named: 'targetSymbols'),
      ),
    ).thenAnswer((_) async => 0);
    // Default: 該日尚無既有價格 rows → 不觸發 per-day skip
    when(
      () => db.countPricesByDateAndMarket(any(), any()),
    ).thenAnswer((_) async => 0);
    // Default: 該日尚無既有法人 rows → 不觸發 institutional per-day skip
    when(
      () => db.countInstitutionalByDateAndMarket(any(), any()),
    ).thenAnswer((_) async => 0);
    // Default: 當沖 batch 預設 no-op（每天 0 rows），與 price/institutional
    // batch 的 stub 慣例一致。連續 0 會觸發 day_trading 的端點失效斷路器，
    // 由專屬測試驗證。
    when(
      () => tradingRepo.syncAllDayTradingFromTwse(
        date: any(named: 'date'),
        force: any(named: 'force'),
      ),
    ).thenAnswer((_) async => 0);
    // Default: 該日尚無既有當沖 rows → 不觸發 day_trading per-day skip
    when(
      () => db.getDayTradingCountForDateAndMarket(any(), any()),
    ).thenAnswer((_) async => 0);
  });

  BackfillConfig makeConfig({
    List<String>? symbols = const ['2330', '2317', '2454'],
    bool dryRun = false,
    DateTime? endDateOverride,
    DateTime? startDateOverride,
    bool skipDayTrading = false,
    bool onlyDayTrading = false,
    int dayTradingMaxDaysPerRun = 0,
    bool skipFundamentals = false,
    int interDayDelayMs = 0,
    bool skipStockListSync = true, // 避免 unit test 呼叫 stock master sync
  }) {
    return BackfillConfig(
      dbPath: ':memory:', // not actually opened in unit test
      years: 2,
      symbolsWhitelist: symbols,
      dryRun: dryRun,
      endDateOverride: endDateOverride,
      startDateOverride: startDateOverride,
      skipDayTrading: skipDayTrading,
      onlyDayTrading: onlyDayTrading,
      skipFundamentals: skipFundamentals,
      dayTradingMaxDaysPerRun: dayTradingMaxDaysPerRun,
      skipStockListSync: skipStockListSync,
      // 跳過 inter-day delay：500 trading days × 預設 5s 會讓單測 timeout
      interDayDelayMs: interDayDelayMs,
    );
  }

  Backfiller makeBackfiller(BackfillConfig config) {
    return Backfiller(config: config, deps: deps, logger: logs.add);
  }

  // 單一交易日，讓各 phase 只跑一天
  final oneDay = DateTime(2024, 1, 3);

  group('股票清單同步失敗', () {
    Backfiller failingWith(Exception error) {
      when(
        () => stockRepo.syncStockList(),
      ).thenAnswer((_) async => throw error);
      return makeBackfiller(
        makeConfig(
          startDateOverride: oneDay,
          endDateOverride: oneDay,
          skipStockListSync: false,
        ),
      );
    }

    test('網路錯誤：立即中止，讓 calibrate-retry.sh 認得並重試', () async {
      await expectLater(
        failingWith(const NetworkException('上市公司名冊抓取失敗')).run(),
        throwsA(isA<NetworkException>()),
      );
      verifyNever(
        () => institutionalRepo.backfillInstitutionalByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
        ),
      );
    });

    test('名冊不完整：沿用既有清單續跑，結果標為有失敗', () async {
      final result = await failingWith(const ParseException('上櫃公司名冊不完整')).run();
      expect(result.hasFailures, isTrue);
      expect(result.phases.first.phase, 'stock_list');
      expect(result.phases.map((p) => p.phase), contains('institutional'));
    });
  });

  group('法人 resume：兩個市場各自達到既有列數的門檻才跳過', () {
    final symbols = [
      for (var i = 0; i < 10; i++) ...['${1100 + i}', '${5000 + i}'],
    ];

    Future<int> fetches({
      required int twse,
      required int tpex,
      bool withTpex = true,
    }) async {
      when(() => db.getStocksBatch(any())).thenAnswer(
        (_) async => {
          for (final s in symbols)
            s: StockMasterEntry(
              symbol: s,
              name: s,
              market: withTpex && s.startsWith('5')
                  ? MarketCode.tpex
                  : MarketCode.twse,
              isActive: true,
              updatedAt: oneDay,
            ),
        },
      );
      when(
        () => db.countInstitutionalByDateAndMarket(oneDay, MarketCode.twse),
      ).thenAnswer((_) async => twse);
      when(
        () => db.countInstitutionalByDateAndMarket(oneDay, MarketCode.tpex),
      ).thenAnswer((_) async => tpex);
      var calls = 0;
      when(
        () => institutionalRepo.backfillInstitutionalByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
        ),
      ).thenAnswer((_) async {
        calls++;
        return 0;
      });
      await makeBackfiller(
        makeConfig(
          symbols: symbols,
          startDateOverride: oneDay,
          endDateOverride: oneDay,
        ),
      ).run();
      return calls;
    }

    test('上市齊、上櫃沒到：重抓（上市自己的列數不能替上櫃過關）', () async {
      expect(await fetches(twse: 20, tpex: 0), 1);
      expect(await fetches(twse: 0, tpex: 20), 1);
    });

    test('各達四成就跳過，差一筆就重抓', () async {
      expect(await fetches(twse: 4, tpex: 4), 0);
      expect(await fetches(twse: 4, tpex: 3), 1);
      expect(await fetches(twse: 3, tpex: 4), 1);
    });

    test('名單裡沒有上櫃股時不等上櫃', () async {
      expect(await fetches(twse: 8, tpex: 0, withTpex: false), 0);
    });
  });

  group('估值：一個市場一天一次', () {
    // 上市、上櫃各 10 檔
    final symbols = [
      for (var i = 0; i < 10; i++) ...['${1100 + i}', '${5000 + i}'],
    ];

    Future<BackfillResult> runWith({
      int twseRows = 0,
      int tpexRows = 0,
      DateTime? twseRowsOn,
      DateTime? endDate,
      List<String>? whitelist,
      int interDayDelayMs = 0,
    }) {
      final stocks = {
        for (final s in symbols)
          s: StockMasterEntry(
            symbol: s,
            name: s,
            market: s.startsWith('5') ? MarketCode.tpex : MarketCode.twse,
            isActive: true,
            updatedAt: oneDay,
          ),
      };
      when(() => db.getStocksBatch(any())).thenAnswer((_) async => stocks);
      when(
        () => db.getAllActiveStocks(),
      ).thenAnswer((_) async => stocks.values.toList());
      when(
        () => db.countValuationsByDateAndMarket(any(), MarketCode.twse),
      ).thenAnswer(
        (inv) async => inv.positionalArguments.first == twseRowsOn
            ? symbols.length
            : twseRows,
      );
      when(
        () => db.countValuationsByDateAndMarket(any(), MarketCode.tpex),
      ).thenAnswer((_) async => tpexRows);
      return makeBackfiller(
        makeConfig(
          symbols: whitelist ?? symbols,
          startDateOverride: oneDay,
          endDateOverride: endDate ?? oneDay,
          interDayDelayMs: interDayDelayMs,
        ),
      ).run();
    }

    test('兩個市場各用自己的來源', () async {
      final result = await runWith();

      verify(() => fundamentalRepo.syncTwseValuationForDate(oneDay)).called(1);
      verify(() => fundamentalRepo.syncTpexValuationForDate(oneDay)).called(1);
      expect(
        {for (final p in result.phases) p.phase: p.rowsInserted},
        allOf(
          containsPair('valuation:twse', 500),
          containsPair('valuation:tpex', 300),
        ),
      );
    });

    test('那天那個市場已有超過四成就跳過（算成功），剛好四成就重抓', () async {
      final result = await runWith(twseRows: 5, tpexRows: 4);

      verifyNever(() => fundamentalRepo.syncTwseValuationForDate(any()));
      verify(() => fundamentalRepo.syncTpexValuationForDate(oneDay)).called(1);
      final twse = result.phases.firstWhere((p) => p.phase == 'valuation:twse');
      expect((twse.symbolsProcessed, twse.symbolsSucceeded), (1, 1));
    });

    test('只指定一檔：那天別檔留著的資料不算抓過', () async {
      await runWith(twseRows: 1, whitelist: ['1100']);

      verify(() => fundamentalRepo.syncTwseValuationForDate(oneDay)).called(1);
      verifyNever(() => fundamentalRepo.syncTpexValuationForDate(any()));
    });

    test('每天之間隔設定的時間（避免被官方網站封鎖）', () async {
      final watch = Stopwatch()..start();
      final at = <int>[];
      when(() => fundamentalRepo.syncTwseValuationForDate(any())).thenAnswer((
        _,
      ) async {
        at.add(watch.elapsedMilliseconds);
        return 500;
      });

      await runWith(
        endDate: DateTime(2024, 1, 4),
        whitelist: ['1100'],
        interDayDelayMs: 40,
      );

      expect(at, hasLength(2));
      expect(at[1] - at[0], greaterThanOrEqualTo(35));
    });

    test('不抓當天的：還沒公布', () async {
      final original = DeviceTime.debugShift;
      addTearDown(() => DeviceTime.debugShift = original);
      // 現在是 2024/1/5（五）中午
      DeviceTime.debugShift =
          original + DateTime(2024, 1, 5, 12).difference(DeviceTime.now());

      await runWith(endDate: DateTime(2024, 1, 5));

      expect(
        verify(
          () => fundamentalRepo.syncTwseValuationForDate(captureAny()),
        ).captured,
        [oneDay, DateTime(2024, 1, 4)],
      );
    });

    test('連續 10 個交易日都失敗 → 一樣停掉那個市場', () async {
      when(
        () => fundamentalRepo.syncTwseValuationForDate(any()),
      ).thenAnswer((_) async => throw const DatabaseException('回應不可信'));

      final result = await runWith(endDate: DateTime(2024, 1, 31));

      verify(() => fundamentalRepo.syncTwseValuationForDate(any())).called(10);
      final phase = result.phases.firstWhere(
        (p) => p.phase == 'valuation:twse',
      );
      expect(phase.failedSymbols, hasLength(11));
    });

    test('一個市場連續 10 個交易日沒有資料 → 停掉它並記失敗，另一個照抓', () async {
      when(
        () => fundamentalRepo.syncTwseValuationForDate(any()),
      ).thenAnswer((_) async => 0);

      final result = await runWith(endDate: DateTime(2024, 1, 31));

      verify(() => fundamentalRepo.syncTwseValuationForDate(any())).called(10);
      final phases = {for (final p in result.phases) p.phase: p};
      expect(phases['valuation:twse']!.failedSymbols, hasLength(1));
      expect(phases['valuation:tpex']!.failedSymbols, isEmpty);
      expect(phases['valuation:tpex']!.symbolsProcessed, greaterThan(10));
    });

    test('中間有一天有資料 → 重新算起，不停', () async {
      // 1/3 起第 10 個交易日是 1/16
      when(() => fundamentalRepo.syncTwseValuationForDate(any())).thenAnswer(
        (inv) async =>
            inv.positionalArguments.single == DateTime(2024, 1, 16) ? 500 : 0,
      );

      final result = await runWith(endDate: DateTime(2024, 1, 26));

      final phase = result.phases.firstWhere(
        (p) => p.phase == 'valuation:twse',
      );
      expect(phase.failedSymbols, isEmpty);
      expect(phase.symbolsProcessed, 18);
    });

    test('中間有一天已經抓過而跳過 → 也重新算起', () async {
      when(
        () => fundamentalRepo.syncTwseValuationForDate(any()),
      ).thenAnswer((_) async => 0);

      final result = await runWith(
        endDate: DateTime(2024, 1, 26),
        twseRowsOn: DateTime(2024, 1, 16),
      );

      final phase = result.phases.firstWhere(
        (p) => p.phase == 'valuation:twse',
      );
      expect(phase.failedSymbols, isEmpty);
      expect(phase.symbolsProcessed, 18);
    });
  });

  group('Backfiller happy path', () {
    test('executes 6 phases in order with correct symbol whitelist', () async {
      final backfiller = makeBackfiller(makeConfig());
      final result = await backfiller.run();

      // Phase 1.5 後 prices:twse 也改 per-day batch（與 prices:tpex 對稱）。
      // 預設 stockMap 為空 → 全部 symbol 走 TWSE 路徑 → prices:tpex 不發。
      // day_trading 排在 institutional 之後、基本面之前：當沖比例的分母是
      // 同日 daily_price.volume，必須等價格 phase 落地後才算得出來。
      expect(result.phases.length, 6);
      expect(result.phases.map((p) => p.phase).toList(), [
        'prices:twse',
        'institutional',
        'day_trading',
        'revenue',
        'financial',
        'valuation:twse',
      ]);

      // prices:twse batch 應該以包含全部 3 個 symbol 的 targetSymbols 被呼叫
      final captured = verify(
        () => priceRepo.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: captureAny(named: 'targetSymbols'),
          withBasePrices: any(named: 'withBasePrices'),
        ),
      ).captured;
      expect(captured, isNotEmpty);
      final targets = captured.first as Set<String>;
      expect(targets, containsAll(['2330', '2317', '2454']));

      // 營收歷史要齊才判得出「創歷史新高」：沒抓過的檔案一次抓完
      verify(() => fundamentalRepo.syncRevenueFiles(catchUp: true)).called(1);
    });

    test('略過基本面：營收、財報、估值都不抓', () async {
      final result = await makeBackfiller(
        makeConfig(skipFundamentals: true),
      ).run();

      expect(result.phases.map((p) => p.phase), [
        'prices:twse',
        'institutional',
        'day_trading',
      ]);
      verifyNever(
        () => fundamentalRepo.syncRevenueFiles(catchUp: any(named: 'catchUp')),
      );
    });

    test('aggregates row counts across phases', () async {
      final result = await makeBackfiller(
        makeConfig(startDateOverride: oneDay, endDateOverride: oneDay),
      ).run();

      // 營收 100、財報 8/檔 × 3、估值一天 500；價格、法人、當沖預設回 0
      expect(result.totalRows, 100 + 24 + 500);
      expect(result.hasFailures, isFalse);
    });

    test('估值逐個交易日抓，範圍是設定的年數', () async {
      await makeBackfiller(makeConfig(symbols: const ['2330'])).run();

      final days = verify(
        () => fundamentalRepo.syncTwseValuationForDate(captureAny()),
      ).captured.cast<DateTime>();
      expect(days.every(TaiwanCalendar.isTradingDay), isTrue);
      expect(days.toSet(), hasLength(days.length));
      expect(
        days.last.difference(days.first).inDays,
        inInclusiveRange(710, 740),
      );
    });
  });

  group('Backfiller error isolation', () {
    test('營收有一個檔案內容不對：記失敗，後續 phase 照跑', () async {
      when(
        () => fundamentalRepo.syncRevenueFiles(catchUp: any(named: 'catchUp')),
      ).thenAnswer((_) async => throw const ParseException('2015/3 內容不對'));

      final result = await makeBackfiller(makeConfig()).run();

      final phase = result.phases.firstWhere((p) => p.phase == 'revenue');
      expect(phase.failedSymbols.single, contains('2015/3'));
      expect(phase.symbolsSucceeded, 0);
      expect(result.phases.map((p) => p.phase), contains('valuation:twse'));
    });

    test('估值有一天失敗：記下那天，其餘照抓', () async {
      final thu = DateTime(2024, 1, 4);
      when(
        () => fundamentalRepo.syncTwseValuationForDate(oneDay),
      ).thenAnswer((_) async => throw const DatabaseException('寫不進去'));

      final result = await makeBackfiller(
        makeConfig(startDateOverride: oneDay, endDateOverride: thu),
      ).run();

      final phase = result.phases.firstWhere(
        (p) => p.phase == 'valuation:twse',
      );
      expect(phase.failedSymbols, ['2024-01-03']);
      expect(phase.rowsInserted, 500);
      expect((phase.symbolsProcessed, phase.symbolsSucceeded), (2, 1));
    });

    for (final error in const [
      RateLimitException('限流'),
      NetworkException('斷線'),
    ]) {
      test('估值遇到 ${error.runtimeType}：中止整個 backfill', () async {
        when(
          () => fundamentalRepo.syncTwseValuationForDate(any()),
        ).thenAnswer((_) async => throw error);

        await expectLater(makeBackfiller(makeConfig()).run(), throwsA(error));
        verify(() => fundamentalRepo.syncTwseValuationForDate(any())).called(1);
      });
    }

    test('單季財報有一批不對：記失敗，寫進去的照算，後續 phase 照跑', () async {
      when(
        () => financials.syncIncome(any(), since: any(named: 'since')),
      ).thenAnswer(
        (_) async =>
            (companies: 1, rows: 8, error: const ParseException('格式不對')),
      );

      final result = await makeBackfiller(makeConfig()).run();

      final phase = result.phases.firstWhere((p) => p.phase == 'financial');
      expect(phase.failedSymbols, hasLength(1));
      expect(phase.symbolsSucceeded, 1);
      expect(phase.rowsInserted, 8);
      expect(result.phases.map((p) => p.phase), contains('valuation:twse'));
    });

    test('單季財報連不上：中止，不跑後續 phase', () async {
      when(
        () => financials.syncIncome(any(), since: any(named: 'since')),
      ).thenAnswer((_) async => throw const NetworkException('逾時'));

      await expectLater(
        makeBackfiller(makeConfig()).run(),
        throwsA(isA<NetworkException>()),
      );
      verifyNever(() => fundamentalRepo.syncTwseValuationForDate(any()));
    });

    test(
      'RateLimitException aborts immediately without running next phase',
      () async {
        // 用 revenue 模擬 RateLimit。financial / valuation 不應被執行。
        when(
          () =>
              fundamentalRepo.syncRevenueFiles(catchUp: any(named: 'catchUp')),
        ).thenAnswer((_) async => throw const RateLimitException('限流'));

        final backfiller = makeBackfiller(makeConfig());

        await expectLater(backfiller.run(), throwsA(isA<RateLimitException>()));

        verifyNever(
          () => financials.syncIncome(any(), since: any(named: 'since')),
        );
      },
    );

    test('NetworkException aborts immediately', () async {
      when(
        () => fundamentalRepo.syncRevenueFiles(catchUp: any(named: 'catchUp')),
      ).thenAnswer((_) async => throw const NetworkException('斷線'));

      final backfiller = makeBackfiller(makeConfig());

      await expectLater(backfiller.run(), throwsA(isA<NetworkException>()));
      verifyNever(
        () => financials.syncIncome(any(), since: any(named: 'since')),
      );
    });
  });

  group('Backfiller dry run', () {
    test(
      'prints plan and returns empty phases without calling sync methods',
      () async {
        final backfiller = makeBackfiller(makeConfig(dryRun: true));
        final result = await backfiller.run();

        expect(result.phases, isEmpty);
        expect(result.totalRows, 0);

        verifyNever(
          () => priceRepo.syncStockPrices(
            any(),
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        );
        verifyNever(
          () =>
              fundamentalRepo.syncRevenueFiles(catchUp: any(named: 'catchUp')),
        );

        // Dry run log 應包含 'DRY RUN PLAN' 或類似字串
        expect(logs.any((l) => l.contains('Dry run')), isTrue);
      },
    );
  });

  group('Backfiller symbol resolution', () {
    Set<String> institutionalTargets() =>
        verify(
              () => institutionalRepo.backfillInstitutionalByDate(
                date: any(named: 'date'),
                targetSymbols: captureAny(named: 'targetSymbols'),
              ),
            ).captured.first
            as Set<String>;

    test('uses whitelist when provided', () async {
      final backfiller = makeBackfiller(
        makeConfig(symbols: const ['2330', '2317']),
      );
      await backfiller.run();

      expect(institutionalTargets(), {'2330', '2317'});

      // Stock master getAllStocks 不該被呼叫
      verifyNever(() => stockRepo.getAllStocks());
    });

    test('falls back to stock master when whitelist is null', () async {
      when(() => stockRepo.getAllStocks()).thenAnswer(
        (_) async => [
          StockMasterEntry(
            symbol: '9999',
            name: 'Fallback',
            market: 'TWSE',
            industry: 'Test',
            isActive: true,
            updatedAt: DateTime(2026, 1, 1),
          ),
        ],
      );

      final backfiller = makeBackfiller(makeConfig(symbols: null));
      await backfiller.run();

      verify(() => stockRepo.getAllStocks()).called(1);
      expect(institutionalTargets(), {'9999'});
    });
  });

  // ============================================================
  // Stage 1 TPEx-batch refactor: prices phase 拆 TWSE / TPEx
  //
  // 確保正確性的核心測試：依市場分流是否真的走對路徑、
  // TPEx 不再呼叫 syncStockPrices（逐檔的路徑）。
  // ============================================================
  group('Backfiller TPEx batch path', () {
    test(
      'TWSE symbols go to backfillTwsePricesByDate batch (not syncStockPrices)',
      () async {
        // Phase 1.5 確保上市股票也走 per-day batch，不再 hit TWSE
        // per-symbol IP rate limit。
        when(
          () => priceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
            withBasePrices: any(named: 'withBasePrices'),
          ),
        ).thenAnswer((_) async => _backfilled(7));

        final backfiller = makeBackfiller(makeConfig(symbols: const ['2330']));
        final result = await backfiller.run();

        final pricePhase = result.phases.firstWhere(
          (p) => p.phase == 'prices:twse',
        );
        expect(
          pricePhase.rowsInserted,
          greaterThan(0),
          reason: 'batch path 真的有寫入',
        );

        // 核心保證：syncStockPrices 不再被 backfill 呼叫（TWSE 月度
        // per-symbol 端點會被限流）
        verifyNever(
          () => priceRepo.syncStockPrices(
            any(),
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        );

        // targetSymbols 包含我們指定的 symbol
        final captured = verify(
          () => priceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: captureAny(named: 'targetSymbols'),
            withBasePrices: any(named: 'withBasePrices'),
          ),
        ).captured;
        expect(captured, isNotEmpty);
        final targets = captured.first as Set<String>;
        expect(targets, contains('2330'));
      },
    );

    test(
      '🚨 校準 DB 不抓平盤價：backfillTwsePricesByDate 傳 withBasePrices: false、不傳 ledger',
      () async {
        final backfiller = makeBackfiller(makeConfig(symbols: const ['2330']));
        await backfiller.run();
        verify(
          () => priceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
            withBasePrices: false,
          ),
        ).called(greaterThan(0));
      },
    );

    test(
      'TWSE batch path RateLimitException aborts backfill (no institutional phase runs)',
      () async {
        when(
          () => priceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
            withBasePrices: any(named: 'withBasePrices'),
          ),
        ).thenThrow(const RateLimitException());

        final backfiller = makeBackfiller(makeConfig(symbols: const ['2330']));

        await expectLater(backfiller.run(), throwsA(isA<RateLimitException>()));

        // institutional / fundamental phases 都不該跑
        verifyNever(
          () => institutionalRepo.backfillInstitutionalByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        );
        verifyNever(
          () =>
              fundamentalRepo.syncRevenueFiles(catchUp: any(named: 'catchUp')),
        );
      },
    );

    test(
      '🚨 校準 DB 不抓平盤價：backfillTpexPricesByDate 傳 withBasePrices: false',
      () async {
        when(() => db.getStocksBatch(any())).thenAnswer(
          (_) async => {
            '4488': StockMasterEntry(
              symbol: '4488',
              name: 'TPEx Stock',
              market: 'TPEx',
              industry: 'Test',
              isActive: true,
              updatedAt: DateTime(2026, 1, 1),
            ),
          },
        );
        final backfiller = makeBackfiller(makeConfig(symbols: const ['4488']));
        await backfiller.run();
        verify(
          () => priceRepo.backfillTpexPricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
            withBasePrices: false,
          ),
        ).called(greaterThan(0));
      },
    );

    test(
      'TPEx symbols go to backfillTpexPricesByDate (not syncStockPrices)',
      () async {
        // stock_master 標記 4488 為 TPEx 上櫃，2330 為 TWSE 上市
        when(() => db.getStocksBatch(any())).thenAnswer(
          (_) async => {
            '4488': StockMasterEntry(
              symbol: '4488',
              name: 'TPEx Stock',
              market: 'TPEx',
              industry: 'Test',
              isActive: true,
              updatedAt: DateTime(2026, 1, 1),
            ),
            '2330': StockMasterEntry(
              symbol: '2330',
              name: 'TSMC',
              market: 'TWSE',
              industry: 'Test',
              isActive: true,
              updatedAt: DateTime(2026, 1, 1),
            ),
          },
        );

        when(
          () => priceRepo.backfillTpexPricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
            withBasePrices: any(named: 'withBasePrices'),
          ),
        ).thenAnswer((_) async => _backfilled(1));

        final backfiller = makeBackfiller(
          makeConfig(symbols: ['2330', '4488']),
        );
        final result = await backfiller.run();

        // 應該同時存在 prices:twse 與 prices:tpex 兩個 phase
        final phaseNames = result.phases.map((p) => p.phase).toList();
        expect(phaseNames, contains('prices:twse'));
        expect(phaseNames, contains('prices:tpex'));

        // Phase 1.5 後 2330 不再走 syncStockPrices，而是 batch 路徑
        verify(
          () => priceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
            withBasePrices: any(named: 'withBasePrices'),
          ),
        ).called(greaterThan(0));

        // 任何 symbol 都不該走 syncStockPrices（per-symbol、會被限流）
        verifyNever(
          () => priceRepo.syncStockPrices(
            any(),
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        );

        // TPEx batch 必須在 targetSymbols 中包含 4488
        final captured = verify(
          () => priceRepo.backfillTpexPricesByDate(
            date: any(named: 'date'),
            targetSymbols: captureAny(named: 'targetSymbols'),
            withBasePrices: any(named: 'withBasePrices'),
          ),
        ).captured;
        expect(captured, isNotEmpty);
        final targets = captured.first as Set<String>;
        expect(targets, contains('4488'));
        expect(
          targets.contains('2330'),
          isFalse,
          reason: 'TPEx batch 不該包含 TWSE symbol',
        );
      },
    );

    test(
      'TPEx batch only emits prices:twse phase when no TPEx symbols exist',
      () async {
        when(() => db.getStocksBatch(any())).thenAnswer(
          (_) async => {
            '2330': StockMasterEntry(
              symbol: '2330',
              name: 'TSMC',
              market: 'TWSE',
              industry: 'Test',
              isActive: true,
              updatedAt: DateTime(2026, 1, 1),
            ),
          },
        );

        final backfiller = makeBackfiller(makeConfig(symbols: ['2330']));
        final result = await backfiller.run();

        final phaseNames = result.phases.map((p) => p.phase).toList();
        expect(phaseNames, contains('prices:twse'));
        expect(
          phaseNames.contains('prices:tpex'),
          isFalse,
          reason: 'no TPEx symbols → no prices:tpex phase',
        );
        verifyNever(
          () => priceRepo.backfillTpexPricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
            withBasePrices: any(named: 'withBasePrices'),
          ),
        );
      },
    );

    test('institutional phase goes to backfillInstitutionalByDate', () async {
      // 每天回傳 5 筆，確認 batch path 是真實被呼叫且 result.totalRows 來自它
      when(
        () => institutionalRepo.backfillInstitutionalByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
        ),
      ).thenAnswer((_) async => 5);

      final backfiller = makeBackfiller(makeConfig(symbols: const ['2330']));
      final result = await backfiller.run();

      // 確認 institutional phase 出現且來自 batch path
      final instPhase = result.phases.firstWhere(
        (p) => p.phase == 'institutional',
      );
      expect(
        instPhase.rowsInserted,
        greaterThan(0),
        reason: 'batch path 真的有寫入',
      );

      // targetSymbols 應包含我們指定的 symbol
      final captured = verify(
        () => institutionalRepo.backfillInstitutionalByDate(
          date: any(named: 'date'),
          targetSymbols: captureAny(named: 'targetSymbols'),
        ),
      ).captured;
      expect(captured, isNotEmpty);
      final targets = captured.first as Set<String>;
      expect(targets, contains('2330'));
    });

    test(
      'institutional batch RateLimitException aborts backfill (no fundamental phases run)',
      () async {
        when(
          () => institutionalRepo.backfillInstitutionalByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        ).thenThrow(const RateLimitException());

        final backfiller = makeBackfiller(makeConfig());

        await expectLater(backfiller.run(), throwsA(isA<RateLimitException>()));

        // institutional 死掉後 revenue / financial / valuation 都不該跑
        verifyNever(
          () =>
              fundamentalRepo.syncRevenueFiles(catchUp: any(named: 'catchUp')),
        );
        verifyNever(
          () => financials.syncIncome(any(), since: any(named: 'since')),
        );
        verifyNever(() => fundamentalRepo.syncTwseValuationForDate(any()));
      },
    );

    test('TPEx batch path RateLimitException aborts backfill', () async {
      when(() => db.getStocksBatch(any())).thenAnswer(
        (_) async => {
          '4488': StockMasterEntry(
            symbol: '4488',
            name: 'TPEx',
            market: 'TPEx',
            industry: 'Test',
            isActive: true,
            updatedAt: DateTime(2026, 1, 1),
          ),
        },
      );
      when(
        () => priceRepo.backfillTpexPricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          withBasePrices: any(named: 'withBasePrices'),
        ),
      ).thenThrow(const RateLimitException());

      final backfiller = makeBackfiller(makeConfig(symbols: ['4488']));

      await expectLater(backfiller.run(), throwsA(isA<RateLimitException>()));

      // 不可進入下一個 phase (institutional)
      verifyNever(
        () => institutionalRepo.backfillInstitutionalByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
        ),
      );
    });
  });

  group('Backfiller per-day 日期正規化 + 端點失效 fail-fast', () {
    test('guard 與 API 呼叫的日期都是午夜（now 帶時間分量不得洩漏）', () async {
      // endDate 預設 DateTime.now() 帶時間分量；不正規化的話
      // countPricesByDateAndMarket 的 TEXT 等值比對永遠 miss → skip-guard 全滅
      final backfiller = makeBackfiller(
        makeConfig(endDateOverride: DateTime(2026, 7, 10, 13, 36, 19, 123)),
      );
      await backfiller.run();

      final guardDates = verify(
        () => db.countPricesByDateAndMarket(captureAny(), any()),
      ).captured.cast<DateTime>();
      expect(guardDates, isNotEmpty);
      for (final d in guardDates) {
        expect(
          (d.hour, d.minute, d.second, d.millisecond),
          (0, 0, 0, 0),
          reason: 'guard 日期必須正規化到午夜（實得 $d）',
        );
      }
    });

    test('連續多個交易日回 0 rows → abort phase（端點忽略 date 參數 fail-fast）', () async {
      // 預設 stub 每天回 0 → 2 年 ~500 個交易日不該全打一遍
      final backfiller = makeBackfiller(makeConfig());
      await backfiller.run();

      verify(
        () => priceRepo.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          withBasePrices: any(named: 'withBasePrices'),
        ),
      ).called(lessThanOrEqualTo(12)); // 閾值 10 + 邊際
      expect(logs.join('\n'), contains('連續'), reason: 'abort 時要留下可診斷的訊息');
    });
  });

  group('網址不存在：打一次就停掉那個 phase，記失敗，其他 phase 照跑', () {
    const missing = DatabaseException(
      'Failed to sync',
      ApiException('資料來源的網址已失效', 404),
    );
    final start = DateTime(2026, 6, 1);
    final end = DateTime(2026, 6, 30);

    PhaseResult phaseOf(BackfillResult result, String name) =>
        result.phases.singleWhere((p) => p.phase == name);

    test('上市價格', () async {
      when(
        () => priceRepo.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          withBasePrices: any(named: 'withBasePrices'),
        ),
      ).thenAnswer((_) async => throw missing);

      final result = await makeBackfiller(
        makeConfig(startDateOverride: start, endDateOverride: end),
      ).run();

      verify(
        () => priceRepo.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          withBasePrices: any(named: 'withBasePrices'),
        ),
      ).called(1);
      final phase = phaseOf(result, 'prices:twse');
      expect(phase.symbolsProcessed, 1);
      expect(phase.symbolsSucceeded, 0);
      expect(phase.failedSymbols, ['2026-06-01']);
      expect(result.phases.map((p) => p.phase), contains('institutional'));
    });

    test('上櫃價格', () async {
      when(() => db.getStocksBatch(any())).thenAnswer(
        (_) async => {
          '6488': StockMasterEntry(
            symbol: '6488',
            name: '6488',
            market: MarketCode.tpex,
            isActive: true,
            updatedAt: start,
          ),
        },
      );
      when(
        () => priceRepo.backfillTpexPricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          withBasePrices: any(named: 'withBasePrices'),
        ),
      ).thenAnswer((_) async => throw missing);

      final result = await makeBackfiller(
        makeConfig(
          symbols: ['6488'],
          startDateOverride: start,
          endDateOverride: end,
        ),
      ).run();

      verify(
        () => priceRepo.backfillTpexPricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          withBasePrices: any(named: 'withBasePrices'),
        ),
      ).called(1);
      final phase = phaseOf(result, 'prices:tpex');
      expect(phase.symbolsProcessed, 1);
      expect(phase.failedSymbols, ['2026-06-01']);
      expect(result.phases.map((p) => p.phase), contains('institutional'));
    });

    test('當沖（由新到舊）', () async {
      when(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
        ),
      ).thenAnswer((_) async => throw missing);

      final result = await makeBackfiller(
        makeConfig(startDateOverride: start, endDateOverride: end),
      ).run();

      verify(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
        ),
      ).called(1);
      final phase = phaseOf(result, 'day_trading');
      expect(phase.symbolsProcessed, 1);
      expect(phase.failedSymbols, ['2026-06-30']);
      expect(result.phases.map((p) => p.phase), contains('revenue'));
    });
  });

  group('價格與當沖：連續 10 天沒有資料或失敗就停，不把整段日期打完', () {
    const broken = DatabaseException(
      'Failed to sync',
      ParseException('TWSE 測試: 非預期資料型別'),
    );
    final start = DateTime(2026, 4, 1);
    final end = DateTime(2026, 6, 30);

    // 每個 phase 的每日抓取改由 [day] 決定：回筆數或拋錯
    final phases = <String, void Function(int Function() day)>{
      'prices:twse': (day) => when(
        () => priceRepo.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          withBasePrices: any(named: 'withBasePrices'),
        ),
      ).thenAnswer((_) async => _backfilled(day())),
      'prices:tpex': (day) => when(
        () => priceRepo.backfillTpexPricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          withBasePrices: any(named: 'withBasePrices'),
        ),
      ).thenAnswer((_) async => _backfilled(day())),
      'day_trading': (day) => when(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
        ),
      ).thenAnswer((_) async => day()),
    };

    for (final MapEntry(key: name, value: stub) in phases.entries) {
      Future<PhaseResult> run(int Function() day) async {
        stub(day);
        if (name == 'prices:tpex') {
          when(() => db.getStocksBatch(any())).thenAnswer(
            (_) async => {
              '6488': StockMasterEntry(
                symbol: '6488',
                name: '6488',
                market: MarketCode.tpex,
                isActive: true,
                updatedAt: start,
              ),
            },
          );
        }
        final result = await makeBackfiller(
          makeConfig(
            symbols: [if (name == 'prices:tpex') '6488' else '2330'],
            startDateOverride: start,
            endDateOverride: end,
          ),
        ).run();
        return result.phases.singleWhere((p) => p.phase == name);
      }

      final aborted = matches(RegExp('中止|abort'));

      test('$name：每天都失敗（例如官方改了格式）→ 停', () async {
        final phase = await run(() => throw broken);
        expect(phase.symbolsProcessed, 10);
        expect(phase.symbolsSucceeded, 0);
        expect(phase.failedSymbols, hasLength(11), reason: '10 天＋中止標記');
        expect(phase.failedSymbols.last, aborted);
      });

      test('$name：每天都沒有資料 → 停', () async {
        final phase = await run(() => 0);
        expect(phase.symbolsProcessed, 10);
        expect(phase.failedSymbols, [aborted]);
      });

      test('$name：中間有一天抓到 → 重新算起', () async {
        var calls = 0;
        final phase = await run(
          () => switch (++calls) {
            10 => 5,
            final n when n.isEven => 0,
            _ => throw broken,
          },
        );
        expect(phase.symbolsProcessed, 20, reason: '第 10 天抓到，再 10 天才停');
        expect(phase.failedSymbols.last, aborted);
      });

      test('$name：沒抓到的日子被已經有資料的日子隔開 → 不算連續', () async {
        var asked = 0;
        Future<int> existing(Invocation _) async => (asked++).isEven ? 0 : 5000;
        when(
          () => db.countPricesByDateAndMarket(any(), any()),
        ).thenAnswer(existing);
        when(
          () => db.getDayTradingCountForDateAndMarket(any(), any()),
        ).thenAnswer(existing);
        final phase = await run(() => throw broken);
        expect(phase.failedSymbols, isNot(anyElement(aborted)));
        expect(phase.failedSymbols.length, greaterThan(10));
      });
    }
  });

  group('Backfiller per-day skip-existing（resume 不重打 API）', () {
    test('該日該市場已有足量價格 rows → 跳過、完全不打 TWSE API', () async {
      // 3 個 target symbols、每天已有 3 筆（100% ≥ 80% 門檻）
      when(
        () => db.countPricesByDateAndMarket(any(), any()),
      ).thenAnswer((_) async => 3);

      final backfiller = makeBackfiller(makeConfig());
      await backfiller.run();

      verifyNever(
        () => priceRepo.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          withBasePrices: any(named: 'withBasePrices'),
        ),
      );
    });

    test('該日 rows 不足門檻 → 照常打 API', () async {
      // 只有 1/3（33% < 80%）→ 不能 skip（可能是 --symbols 只抓了幾檔）
      when(
        () => db.countPricesByDateAndMarket(any(), any()),
      ).thenAnswer((_) async => 1);

      final backfiller = makeBackfiller(makeConfig());
      await backfiller.run();

      verify(
        () => priceRepo.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          withBasePrices: any(named: 'withBasePrices'),
        ),
      ).called(greaterThan(0));
    });
  });

  group('Backfiller day_trading phase（當沖歷史回補）', () {
    /// 只跑 day_trading phase 的 config：把價格/法人/基本面都排除掉，
    /// 讓斷言聚焦在當沖迴圈本身。
    BackfillConfig dayTradingOnly({
      DateTime? start,
      DateTime? end,
      int maxDaysPerRun = 0,
    }) {
      return makeConfig(
        onlyDayTrading: true,
        startDateOverride: start ?? DateTime(2026, 6, 1),
        endDateOverride: end ?? DateTime(2026, 6, 30),
        dayTradingMaxDaysPerRun: maxDaysPerRun,
      );
    }

    test('逐交易日呼叫 syncAllDayTradingFromTwse，且跳過非交易日', () async {
      when(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
        ),
      ).thenAnswer((_) async => 900);

      final backfiller = makeBackfiller(dayTradingOnly());
      final result = await backfiller.run();

      final captured = verify(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: captureAny(named: 'date'),
          force: any(named: 'force'),
        ),
      ).captured.cast<DateTime>();

      expect(captured, isNotEmpty);
      // 2026-06-01 ~ 06-30 共 30 個日曆天，週末必須被 TaiwanCalendar 濾掉
      expect(captured.length, lessThan(30));
      for (final d in captured) {
        expect(
          d.weekday,
          isNot(anyOf(DateTime.saturday, DateTime.sunday)),
          reason: '$d 是週末，不該被抓',
        );
      }
      expect(result.phases.single.phase, 'day_trading');
      expect(result.phases.single.rowsInserted, 900 * captured.length);
    });

    test('onlyDayTrading 不跑價格/法人/基本面 phase', () async {
      final backfiller = makeBackfiller(dayTradingOnly());
      final result = await backfiller.run();

      expect(result.phases.map((p) => p.phase).toList(), ['day_trading']);
      verifyNever(
        () => priceRepo.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          withBasePrices: any(named: 'withBasePrices'),
        ),
      );
      verifyNever(
        () => institutionalRepo.backfillInstitutionalByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
        ),
      );
      verifyNever(
        () => fundamentalRepo.syncRevenueFiles(catchUp: any(named: 'catchUp')),
      );
    });

    test('skipDayTrading → 完全不跑當沖 phase', () async {
      final backfiller = makeBackfiller(makeConfig(skipDayTrading: true));
      final result = await backfiller.run();

      expect(result.phases.map((p) => p.phase), isNot(contains('day_trading')));
      verifyNever(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
        ),
      );
    });

    test('該日已有足量當沖 rows → 跳過、完全不打 API（resume）', () async {
      // > DataFreshness.twseBatchThreshold(100) → 視為該日已回補完成
      when(
        () => db.getDayTradingCountForDateAndMarket(any(), any()),
      ).thenAnswer((_) async => 950);

      final backfiller = makeBackfiller(dayTradingOnly());
      final result = await backfiller.run();

      verifyNever(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
        ),
      );
      // 跳過的日子仍算「成功」，否則 resume 後的 run 會誤報全失敗
      expect(result.phases.single.symbolsSucceeded, greaterThan(0));
      expect(result.phases.single.failedSymbols, isEmpty);
    });

    test('每輪上限 dayTradingMaxDaysPerRun 生效（分批回補）', () async {
      when(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
        ),
      ).thenAnswer((_) async => 900);

      final backfiller = makeBackfiller(dayTradingOnly(maxDaysPerRun: 3));
      final result = await backfiller.run();

      verify(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
        ),
      ).called(3);
      expect(result.phases.single.symbolsProcessed, 3);
    });

    test('由新到舊回補：先抓最近的交易日', () async {
      when(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
        ),
      ).thenAnswer((_) async => 900);

      final backfiller = makeBackfiller(dayTradingOnly(maxDaysPerRun: 3));
      await backfiller.run();

      final captured = verify(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: captureAny(named: 'date'),
          force: any(named: 'force'),
        ),
      ).captured.cast<DateTime>();

      // 由新至舊單向走訪（同 MarketIndexSyncer.backfillDeepHistory）：
      // 限流中止時優先保住「較近期、研究較常用」的區段
      expect(captured.length, 3);
      for (var i = 1; i < captured.length; i++) {
        expect(captured[i].isBefore(captured[i - 1]), isTrue);
      }
    });

    test('RateLimitException → 立即 rethrow（交由 CLI 回 exit 4）', () async {
      when(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
        ),
      ).thenThrow(const RateLimitException('限流'));

      final backfiller = makeBackfiller(dayTradingOnly());

      expect(() => backfiller.run(), throwsA(isA<RateLimitException>()));
    });

    test('NetworkException → 立即 rethrow', () async {
      when(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
        ),
      ).thenThrow(const NetworkException('斷線'));

      final backfiller = makeBackfiller(dayTradingOnly());

      expect(() => backfiller.run(), throwsA(isA<NetworkException>()));
    });

    test('單日其他例外 → 記入 failedSymbols 但不中斷迴圈', () async {
      var call = 0;
      when(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
        ),
      ).thenAnswer((_) async {
        call++;
        if (call == 2) throw Exception('parse boom');
        return 900;
      });

      final backfiller = makeBackfiller(dayTradingOnly(maxDaysPerRun: 4));
      final result = await backfiller.run();

      final phase = result.phases.single;
      expect(phase.failedSymbols.length, 1);
      expect(phase.symbolsProcessed, 4, reason: '單日失敗不該中斷整個 phase');
      expect(phase.symbolsSucceeded, 3);
    });

    test('失敗的日子一樣隔設定的時間才打下一天', () async {
      final calledAt = <Duration>[];
      final watch = Stopwatch()..start();
      when(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
        ),
      ).thenAnswer((_) async {
        calledAt.add(watch.elapsed);
        throw const DatabaseException('x');
      });

      await makeBackfiller(
        makeConfig(
          onlyDayTrading: true,
          startDateOverride: DateTime(2026, 6, 1),
          endDateOverride: DateTime(2026, 6, 3),
          interDayDelayMs: 40,
        ),
      ).run();

      expect(calledAt, hasLength(3));
      for (var i = 1; i < calledAt.length; i++) {
        expect(
          calledAt[i] - calledAt[i - 1],
          greaterThanOrEqualTo(const Duration(milliseconds: 35)),
        );
      }
    });

    test('連續 0 筆達門檻 → 判定端點失效並中止 phase（fail-fast）', () async {
      // TwseClient 對 TWTB4U 有 fail-closed 日期守衛：端點若像 STOCK_DAY_ALL
      // 一樣開始忽略 date 參數，會整批丟棄回 0 筆。斷路器就是為了讓這種
      // 靜默失效在 ~1 分鐘內現形，而不是燒 3 小時抓空氣。
      when(
        () => tradingRepo.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
        ),
      ).thenAnswer((_) async => 0);

      final backfiller = makeBackfiller(
        // 給足 60 天空間，確認是斷路器而非日期範圍讓它停下來
        dayTradingOnly(start: DateTime(2026, 4, 1), end: DateTime(2026, 6, 30)),
      );
      final result = await backfiller.run();

      final phase = result.phases.single;
      // 門檻 10：必須 > 春節連假群集（~8 個平日）才不會誤殺
      expect(phase.symbolsProcessed, 10);
      expect(phase.failedSymbols, isNotEmpty);
      expect(logs.any((l) => l.contains('連續')), isTrue);
    });

    test('tradingRepo 未注入 → 略過 phase 而非 crash（fail-soft）', () async {
      final depsNoTrading = BackfillDeps(
        db: db,
        stockRepo: stockRepo,
        priceRepo: priceRepo,
        institutionalRepo: institutionalRepo,
        fundamentalRepo: fundamentalRepo,
        financials: financials,
      );
      final backfiller = Backfiller(
        config: makeConfig(),
        deps: depsNoTrading,
        logger: logs.add,
      );

      final result = await backfiller.run();

      expect(result.phases.map((p) => p.phase), isNot(contains('day_trading')));
      expect(logs.any((l) => l.contains('day_trading')), isTrue);
    });
  });
}
