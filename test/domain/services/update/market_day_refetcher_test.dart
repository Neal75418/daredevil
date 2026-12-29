import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/market_dataset.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/market_day_fetch_ledger.dart';
import 'package:daredevil/data/repositories/shareholding_repository.dart';
import 'package:daredevil/domain/repositories/institutional_repository.dart';
import 'package:daredevil/domain/repositories/price_repository.dart';
import 'package:daredevil/domain/repositories/trading_repository.dart';
import 'package:daredevil/domain/services/update/market_day_refetcher.dart';

class MockPriceRepository extends Mock implements IPriceRepository {}

class MockInstitutionalRepository extends Mock
    implements IInstitutionalRepository {}

class MockTradingRepository extends Mock implements ITradingRepository {}

class MockShareholdingRepository extends Mock
    implements ShareholdingRepository {}

MarketDayBackfillResult _backfilled(int rows) =>
    MarketDayBackfillResult(rows: rows, basePrice: BasePriceStatus.skipped);

void main() {
  group('refetchCandidateDays', () {
    test('早於今天、不早於追蹤起始日、只含交易日，新→舊', () {
      final days = refetchCandidateDays(
        today: DateTime(2026, 9, 29, 15, 30),
        trackingSince: DateTime(2026, 9, 23),
      );
      // 9/25 中秋、9/26–27 週末、9/28 教師節
      expect(days, [DateTime(2026, 9, 24), DateTime(2026, 9, 23)]);
    });

    test('追蹤起始日早於 40 日曆天窗時以窗口為界', () {
      final days = refetchCandidateDays(
        today: DateTime(2026, 9, 29),
        trackingSince: DateTime(2026, 1, 1),
      );
      expect(days.last.isBefore(DateTime(2026, 8, 20)), isFalse);
      // 窗口起點＝9/29 往回 40 日曆天＝8/20（交易日，精確落在邊界上）
      expect(days.last, DateTime(2026, 8, 20));
    });

    test('第一次執行（起始日＝今天）沒有候選日', () {
      expect(
        refetchCandidateDays(
          today: DateTime(2026, 9, 29),
          trackingSince: DateTime(2026, 9, 29),
        ),
        isEmpty,
      );
    });
  });

  group('selectRefetchDays', () {
    MarketDayFetchEntry fetch(
      MarketDataset ds,
      String m,
      DateTime d,
      DateTime at,
    ) => MarketDayFetchEntry(
      dataset: ds.code,
      market: m,
      date: d,
      fetchedAt: at,
      rowCount: 1,
    );

    final d1 = DateTime(2026, 9, 24);
    final d2 = DateTime(2026, 9, 23);

    test('沒有狀態列或未定案的日子入選；已定案的不入選', () {
      final plan = selectRefetchDays(
        candidateDays: [d1, d2],
        fetches: [
          fetch(
            MarketDataset.prices,
            MarketCode.twse,
            d1,
            DateTime(2026, 9, 24, 21, 30),
          ),
          fetch(
            MarketDataset.prices,
            MarketCode.twse,
            d2,
            DateTime(2026, 9, 24, 15, 30),
          ),
        ],
        maxPerGroup: 10,
      );
      expect(plan[(dataset: MarketDataset.prices, market: MarketCode.twse)], [
        d1,
      ]);
      expect(plan[(dataset: MarketDataset.prices, market: MarketCode.tpex)], [
        d1,
        d2,
      ]);
    });

    test('每組最多 maxPerGroup 天（取最新的）', () {
      final plan = selectRefetchDays(
        candidateDays: [d1, d2],
        fetches: const [],
        maxPerGroup: 1,
      );
      expect(plan[(dataset: MarketDataset.margin, market: MarketCode.tpex)], [
        d1,
      ]);
    });

    test('五個資料集 × 兩市場共 10 組都有計畫', () {
      final plan = selectRefetchDays(
        candidateDays: [d1],
        fetches: const [],
        maxPerGroup: 10,
      );
      expect(plan.keys, {
        for (final ds in MarketDataset.values)
          for (final m in [MarketCode.twse, MarketCode.tpex])
            (dataset: ds, market: m),
      });
    });
  });

  group('MarketDayRefetcher', () {
    late AppDatabase db;
    late MockPriceRepository price;
    late MockInstitutionalRepository inst;
    late MockTradingRepository trading;
    late MockShareholdingRepository sh;
    late MarketDayRefetcher refetcher;
    late MarketDayFetchLedger ledger;
    const missing = DatabaseException(
      'Failed to sync',
      ApiException('資料來源的網址已失效', 404),
    );
    final today = DateTime(2026, 9, 29, 15, 30);
    final d = DateTime(2026, 9, 24);
    final calls = <String>[];

    setUpAll(() {
      registerFallbackValue(DateTime(2026));
      registerFallbackValue(<String>{});
    });

    setUp(() async {
      db = AppDatabase.forTesting();
      await db.upsertStocks([
        StockMasterCompanion.insert(
          symbol: '1101',
          name: 'a',
          market: MarketCode.twse,
        ),
        StockMasterCompanion.insert(
          symbol: '3624',
          name: 'b',
          market: MarketCode.tpex,
        ),
      ]);
      await db.setSetting(MarketDayRefetcher.trackingSinceKey, '2026-09-24');
      price = MockPriceRepository();
      inst = MockInstitutionalRepository();
      trading = MockTradingRepository();
      sh = MockShareholdingRepository();
      calls.clear();
      when(
        () => price.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async {
        calls.add('prices/TWSE');
        return _backfilled(1);
      });
      when(
        () => price.backfillTpexPricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async {
        calls.add('prices/TPEx');
        return _backfilled(1);
      });
      when(
        () => inst.syncAllMarketInstitutional(
          any(),
          markets: any(named: 'markets'),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((inv) async {
        final markets = inv.namedArguments[#markets] as Set<String>;
        calls.add('institutional/${markets.join('+')}');
        return 1;
      });
      when(
        () => trading.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async {
        calls.add('dayTrading/TWSE');
        return 1;
      });
      when(
        () => trading.syncAllDayTradingFromTpex(
          date: any(named: 'date'),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async {
        calls.add('dayTrading/TPEx');
        return 1;
      });
      when(
        () => trading.backfillMarginTradingByDate(
          date: any(named: 'date'),
          markets: any(named: 'markets'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async {
        calls.add('margin');
        return (twseRows: 1, tpexRows: 1, error: null);
      });
      when(
        () => sh.syncAllMarketShareholding(
          market: any(named: 'market'),
          date: any(named: 'date'),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((inv) async {
        calls.add('foreignShareholding/${inv.namedArguments[#market]}');
        return 1;
      });
      refetcher = MarketDayRefetcher(
        database: db,
        priceRepository: price,
        institutionalRepository: inst,
        tradingRepository: trading,
        shareholdingRepository: sh,
        callDelay: Duration.zero,
      );
      ledger = MarketDayFetchLedger(database: db, fetchedAt: today);
    });

    tearDown(() => db.close());

    test('順序：價格 → 法人 → 當沖 → 融資券 → 外資持股（完整序列）', () async {
      await refetcher.refetchPending(today: today, ledger: ledger);
      // 候選日只有 9/24 一天，故每組恰一次呼叫：完整序列可以逐項比對
      expect(calls, [
        'prices/TWSE',
        'prices/TPEx',
        'institutional/TWSE',
        'institutional/TPEx',
        'dayTrading/TWSE',
        'dayTrading/TPEx',
        'margin',
        'margin',
        'foreignShareholding/TWSE',
        'foreignShareholding/TPEx',
      ]);

      // 🚨 I1a：只比對呼叫序列會漏掉「傳錯 ledger」「force 沒開」「日期錯位」
      // 這類參數層級的錯誤，逐一釘住每個 repository 呼叫的實際參數。
      // backfillTwse/TpexPricesByDate 介面本身沒有 force 參數（回補語意本就
      // 隱含強制），故這兩個呼叫只釘 date/targetSymbols/ledger。
      verify(
        () => price.backfillTwsePricesByDate(
          date: d,
          targetSymbols: any(named: 'targetSymbols', that: isNotEmpty),
          ledger: any(named: 'ledger', that: same(ledger)),
        ),
      ).called(1);
      verify(
        () => price.backfillTpexPricesByDate(
          date: d,
          targetSymbols: any(named: 'targetSymbols', that: isNotEmpty),
          ledger: any(named: 'ledger', that: same(ledger)),
        ),
      ).called(1);
      for (final market in [MarketCode.twse, MarketCode.tpex]) {
        verify(
          () => inst.syncAllMarketInstitutional(
            d,
            markets: any(named: 'markets', that: equals({market})),
            force: true,
            ledger: any(named: 'ledger', that: same(ledger)),
          ),
        ).called(1);
      }
      verify(
        () => trading.syncAllDayTradingFromTwse(
          date: d,
          force: true,
          ledger: any(named: 'ledger', that: same(ledger)),
        ),
      ).called(1);
      verify(
        () => trading.syncAllDayTradingFromTpex(
          date: d,
          force: true,
          ledger: any(named: 'ledger', that: same(ledger)),
        ),
      ).called(1);
      verify(
        () => trading.backfillMarginTradingByDate(
          date: d,
          markets: any(named: 'markets', that: equals({MarketCode.twse})),
          ledger: any(named: 'ledger', that: same(ledger)),
        ),
      ).called(1);
      verify(
        () => trading.backfillMarginTradingByDate(
          date: d,
          markets: any(named: 'markets', that: equals({MarketCode.tpex})),
          ledger: any(named: 'ledger', that: same(ledger)),
        ),
      ).called(1);
      for (final market in [MarketCode.twse, MarketCode.tpex]) {
        verify(
          () => sh.syncAllMarketShareholding(
            market: market,
            date: d,
            force: true,
            ledger: any(named: 'ledger', that: same(ledger)),
          ),
        ).called(1);
      }
    });

    test('已定案的組不重抓', () async {
      await db.upsertMarketDayFetch(
        dataset: MarketDataset.prices.code,
        market: MarketCode.twse,
        date: d,
        fetchedAt: DateTime(2026, 9, 25),
        rowCount: 1,
      );
      await refetcher.refetchPending(today: today, ledger: ledger);
      expect(calls, isNot(contains('prices/TWSE')));
      expect(calls, contains('prices/TPEx'));
    });

    test('追蹤起始日不存在時寫入今天，且不回頭抓舊日子', () async {
      await db.delete(db.appSettings).go();
      await refetcher.refetchPending(today: today, ledger: ledger);
      expect(calls, isEmpty);
      expect(
        await db.getSetting(MarketDayRefetcher.trackingSinceKey),
        '2026-09-29',
      );
    });

    test('追蹤起始日設定值損壞時，不拋例外、重設為今天、本輪無候選日', () async {
      await db.setSetting(MarketDayRefetcher.trackingSinceKey, 'garbage');
      await refetcher.refetchPending(today: today, ledger: ledger);
      expect(calls, isEmpty);
      expect(
        await db.getSetting(MarketDayRefetcher.trackingSinceKey),
        '2026-09-29',
      );
    });

    test('限流：中止其餘重抓並回報', () async {
      when(
        () => price.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          ledger: any(named: 'ledger'),
        ),
      ).thenThrow(const RateLimitException('429'));
      final s = await refetcher.refetchPending(today: today, ledger: ledger);
      expect(s.rateLimited, isTrue);
      expect(calls, isEmpty);
    });

    test('🚨 限流中止時 stoppedAt 記下出事的那一天（不是用次數回推）', () async {
      when(
        () => price.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          ledger: any(named: 'ledger'),
        ),
      ).thenThrow(const RateLimitException('429'));
      // 候選日只有 9/24 一天（見「順序」測試的註解），限流就發生在這天上
      final s = await refetcher.refetchPending(today: today, ledger: ledger);
      expect(s.stoppedAt, d);
    });

    test('上市外資持股斷線：上櫃外資持股照抓', () async {
      when(
        () => sh.syncAllMarketShareholding(
          market: MarketCode.twse,
          date: any(named: 'date'),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async => throw const NetworkException('x'));
      final s = await refetcher.refetchPending(today: today, ledger: ledger);
      expect(calls, contains('foreignShareholding/TPEx'));
      expect(s.errors.single, startsWith('上市外資持股 '));
    });

    test('上市外資持股限流：不再打上櫃外資持股', () async {
      when(
        () => sh.syncAllMarketShareholding(
          market: MarketCode.twse,
          date: any(named: 'date'),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async => throw const RateLimitException('429'));
      final s = await refetcher.refetchPending(today: today, ledger: ledger);
      expect(s.rateLimited, isTrue);
      expect(calls, isNot(contains('foreignShareholding/TPEx')));
    });

    test('正常跑完（沒有中止）時 stoppedAt 為 null', () async {
      final s = await refetcher.refetchPending(today: today, ledger: ledger);
      expect(s.stoppedAt, isNull);
    });

    test('失敗的清單只寫原因的種類，原文留在日誌', () async {
      final logged = <String>[];
      AppLogger.setSentryDelegates(
        breadcrumb: (_, _, _, data) => logged.add('${data?['error']}'),
      );
      addTearDown(AppLogger.setSentryDelegates);
      when(
        () => price.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          ledger: any(named: 'ledger'),
        ),
      ).thenThrow(const NetworkException('TWSE network error'));
      final s = await refetcher.refetchPending(today: today, ledger: ledger);
      expect(s.errors.single, matches(r'^上市價格 \d{4}-\d\d-\d\d: 網路連線失敗$'));
      expect(logged, anyElement(contains('TWSE network error')));
    });

    test('網路異常：只中止該組其餘天數，其他組照常執行', () async {
      when(
        () => price.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          ledger: any(named: 'ledger'),
        ),
      ).thenThrow(const NetworkException('x'));
      final s = await refetcher.refetchPending(today: today, ledger: ledger);
      expect(calls, contains('prices/TPEx'));
      expect(calls, contains('foreignShareholding/TWSE'));
      expect(s.errors, isNotEmpty);
      expect(s.errors.single, startsWith('上市價格 '));
      expect(s.rateLimited, isFalse);
      // 🚨 網路錯誤那條 stoppedAt 寫入路徑：候選日只有 9/24 一天，出事就
      // 在這天
      expect(s.stoppedAt, d);
    });

    test(
      '🚨 價格 attempt：平盤價缺 → summary.errors 一筆、這天不算 finalized、其他組照常',
      () async {
        when(
          () => price.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
            ledger: any(named: 'ledger'),
          ),
        ).thenAnswer((_) async {
          calls.add('prices/TWSE');
          return const MarketDayBackfillResult(
            rows: 1,
            basePrice: BasePriceStatus(
              fetch: BasePriceFetch.failed,
              missing: 2,
              withheld: true,
              reason: '網路錯誤',
            ),
          );
        });
        final s = await refetcher.refetchPending(today: today, ledger: ledger);
        expect(
          s.errors.single,
          allOf(startsWith('上市價格 '), contains('平盤價缺 2 列')),
        );
        expect(
          s.finalized[(
                dataset: MarketDataset.prices,
                market: MarketCode.twse,
              )] ??
              0,
          0,
        );
        expect(s.rateLimited, isFalse);
        expect(calls, contains('prices/TPEx'));
      },
    );

    test(
      '🚨 價格 attempt：平盤價限流、N=0（已定案）→ finalized 計入、stoppedAt 不是這一天、回 rateLimitAbort',
      () async {
        when(
          () => price.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
            ledger: any(named: 'ledger'),
          ),
        ).thenAnswer((_) async {
          calls.add('prices/TWSE');
          await ledger.report(
            dataset: MarketDataset.prices,
            market: MarketCode.twse,
            date: d,
            rows: 1,
          );
          return const MarketDayBackfillResult(
            rows: 1,
            basePrice: BasePriceStatus(
              fetch: BasePriceFetch.rateLimited,
              reason: '限流',
              error: RateLimitException('r'),
            ),
          );
        });
        final s = await refetcher.refetchPending(today: today, ledger: ledger);
        expect(s.rateLimited, isTrue);
        expect(
          s.finalized[(dataset: MarketDataset.prices, market: MarketCode.twse)],
          1,
        );
        expect(s.stoppedAt, isNull, reason: '這天已定案，續跑提示不該把它列成沒抓完');
        expect(calls, isNot(contains('prices/TPEx')));
      },
    );

    test('價格 attempt：平盤價限流、N>0 → stoppedAt 是這一天、不算 finalized', () async {
      when(
        () => price.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async {
        calls.add('prices/TWSE');
        return const MarketDayBackfillResult(
          rows: 1,
          basePrice: BasePriceStatus(
            fetch: BasePriceFetch.rateLimited,
            missing: 2,
            withheld: true,
            reason: '限流',
            error: RateLimitException('r'),
          ),
        );
      });
      final s = await refetcher.refetchPending(today: today, ledger: ledger);
      expect(s.rateLimited, isTrue);
      expect(s.stoppedAt, d);
      expect(
        s.finalized[(dataset: MarketDataset.prices, market: MarketCode.twse)] ??
            0,
        0,
      );
    });

    test('網路異常：同一組後續天數會被跳過（其他組不受影響）', () async {
      // 拉早追蹤起始日到 9/23，讓上市價格這組有兩個候選日（9/24、9/23）
      await db.setSetting(MarketDayRefetcher.trackingSinceKey, '2026-09-23');
      when(
        () => price.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          ledger: any(named: 'ledger'),
        ),
      ).thenThrow(const NetworkException('x'));
      await refetcher.refetchPending(today: today, ledger: ledger);
      // thenThrow 的 stub 不會跑進 calls（那是 thenAnswer 的副作用），改用
      // verify 計數呼叫次數
      verify(
        () => price.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          ledger: any(named: 'ledger'),
        ),
      ).called(1);
      expect(
        calls.where((c) => c == 'prices/TPEx'),
        hasLength(2),
        reason: '上櫃價格這組不受上市失敗影響，兩天都照跑',
      );
    });

    test('網址不存在：那組打一次就停並記下停在哪天，其他組照常', () async {
      await db.setSetting(MarketDayRefetcher.trackingSinceKey, '2026-09-23');
      when(
        () => price.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async => throw missing);
      final s = await refetcher.refetchPending(today: today, ledger: ledger);
      verify(
        () => price.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          ledger: any(named: 'ledger'),
        ),
      ).called(1);
      expect(calls.where((c) => c == 'prices/TPEx'), hasLength(2));
      expect(s.errors.single, startsWith('上市價格 '));
      expect(s.stoppedAt, d);
      expect(s.rateLimited, isFalse);
    });

    test('網址不存在：上市法人打一次就停、記一筆錯，上櫃法人照抓', () async {
      await db.setSetting(MarketDayRefetcher.trackingSinceKey, '2026-09-23');
      when(
        () => inst.syncAllMarketInstitutional(
          any(),
          markets: {MarketCode.twse},
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async => throw missing);
      final s = await refetcher.refetchPending(today: today, ledger: ledger);
      verify(
        () => inst.syncAllMarketInstitutional(
          any(),
          markets: {MarketCode.twse},
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).called(1);
      expect(calls.where((c) => c == 'institutional/TPEx'), hasLength(2));
      expect(s.errors.single, startsWith('上市法人 '));
      expect(s.stoppedAt, d);
    });

    test('融資券：結果帶回的錯誤要記下來；網址不存在時打一次就停', () async {
      await db.setSetting(MarketDayRefetcher.trackingSinceKey, '2026-09-23');
      for (final (error, days) in <(Object, int)>[
        (const ApiException('資料來源的網址已失效', 404), 1),
        (Exception('內容不對'), 2),
        (StateError('程式錯誤'), 2),
      ]) {
        var twseCalls = 0;
        when(
          () => trading.backfillMarginTradingByDate(
            date: any(named: 'date'),
            markets: any(named: 'markets'),
            ledger: any(named: 'ledger'),
          ),
        ).thenAnswer((inv) async {
          final markets = inv.namedArguments[#markets] as Set<String>;
          final isTwse = markets.contains(MarketCode.twse);
          if (isTwse) twseCalls++;
          return (twseRows: 0, tpexRows: 0, error: isTwse ? error : null);
        });
        calls.clear();
        final s = await refetcher.refetchPending(today: today, ledger: ledger);
        expect(twseCalls, days, reason: '$error');
        expect(s.errors, hasLength(days));
        expect(
          s.errors.first,
          allOf(startsWith('上市融資融券 '), contains('融資融券抓取失敗')),
        );
        expect(s.stoppedAt, days == 1 ? d : null);
        expect(calls, contains('foreignShareholding/TPEx'));
      }
    });

    test('法人兩個市場停在不同天：stoppedAt 是較新的那天，從那裡往回重跑才不會漏', () async {
      final older = DateTime(2026, 9, 23);
      for (final (twseStop, tpexStop) in [(older, d), (d, older)]) {
        when(
          () => inst.syncAllMarketInstitutional(
            any(),
            markets: any(named: 'markets'),
            force: any(named: 'force'),
            ledger: any(named: 'ledger'),
          ),
        ).thenAnswer((inv) async {
          final markets = inv.namedArguments[#markets] as Set<String>;
          final stop = markets.contains(MarketCode.twse) ? twseStop : tpexStop;
          if (inv.positionalArguments[0] == stop) {
            throw const NetworkException('x');
          }
          return 1;
        });
        final s = await refetcher.refetchRange(
          dataset: MarketDataset.institutional,
          market: MarketCode.twse,
          from: older,
          to: d,
          ledger: ledger,
        );
        expect(s.errorsByGroup.values, [hasLength(1), hasLength(1)]);
        expect(s.stoppedAt, d);
      }
    });

    test('上市法人限流在較舊的那天：較新的日子上櫃也已經抓了，從那天重跑不會漏', () async {
      final older = DateTime(2026, 9, 23);
      when(
        () => inst.syncAllMarketInstitutional(
          older,
          markets: {MarketCode.twse},
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async => throw const RateLimitException('429'));
      final s = await refetcher.refetchRange(
        dataset: MarketDataset.institutional,
        market: MarketCode.twse,
        from: older,
        to: d,
        ledger: ledger,
      );
      expect(calls, ['institutional/TWSE', 'institutional/TPEx']);
      expect(s.rateLimited, isTrue);
      expect(s.stoppedAt, older);
    });

    test('一般錯誤：記錄並繼續下一組', () async {
      when(
        () => price.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          ledger: any(named: 'ledger'),
        ),
      ).thenThrow(const DatabaseException('x'));
      final s = await refetcher.refetchPending(today: today, ledger: ledger);
      expect(s.errors, isNotEmpty);
      expect(calls, contains('prices/TPEx'));
    });

    test('一般錯誤：同一組的其他天照抓', () async {
      await db.setSetting(MarketDayRefetcher.trackingSinceKey, '2026-09-23');
      when(
        () => price.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async => throw const DatabaseException('x'));
      final s = await refetcher.refetchPending(today: today, ledger: ledger);
      expect(s.errorsByGroup.values, [hasLength(2)]);
      expect(s.stoppedAt, isNull);
    });

    test('沒有記錄到狀態的日子（例如颱風停市回 0 列），下輪仍是候選', () async {
      // 「回 0 列不寫狀態」由 ledger 的門檻負責（另有專門測試涵蓋）；這裡釘的是
      // refetcher 這一側：沒狀態的日子不會因為「這輪抓過」就被跳過
      await refetcher.refetchPending(today: today, ledger: ledger);
      calls.clear();
      await refetcher.refetchPending(today: today, ledger: ledger);
      expect(calls, contains('prices/TWSE'));
    });

    test('法人：上市已定案、上櫃未定案 → 只抓上櫃', () async {
      await db.upsertMarketDayFetch(
        dataset: MarketDataset.institutional.code,
        market: MarketCode.twse,
        date: d,
        fetchedAt: DateTime(2026, 9, 25),
        rowCount: 1,
      );
      await refetcher.refetchPending(today: today, ledger: ledger);
      expect(calls.where((c) => c.startsWith('institutional')), [
        'institutional/TPEx',
      ]);
    });

    test('finalized 計數：只有實際回報定案的組才計入，未回報的組維持 0', () async {
      when(
        () => price.backfillTwsePricesByDate(
          date: any(named: 'date'),
          targetSymbols: any(named: 'targetSymbols'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((inv) async {
        calls.add('prices/TWSE');
        final l = inv.namedArguments[#ledger] as MarketDayFetchLedger?;
        await l?.report(
          dataset: MarketDataset.prices,
          market: MarketCode.twse,
          date: inv.namedArguments[#date] as DateTime,
          rows: 1,
        );
        return _backfilled(1);
      });
      final s = await refetcher.refetchPending(today: today, ledger: ledger);
      const twse = (dataset: MarketDataset.prices, market: MarketCode.twse);
      const tpex = (dataset: MarketDataset.prices, market: MarketCode.tpex);
      // 次日以後抓取（today = 9/29、資料日 9/24）：算定案
      expect(s.finalized[twse], 1);
      expect(s.finalized[tpex] ?? 0, 0);
      expect(s.toLogLine(), contains('prices/TWSE 1/1'));

      // 🚨 M1：同日抓取（fetchedAt 與資料日同一天）不算定案，即使 ledger 有回報
      // 這筆——finalized 計數必須額外過 isFetchFinal，不能只看「有沒有回報」
      final sameDayLedger = MarketDayFetchLedger(database: db, fetchedAt: d);
      final sameDaySummary = await refetcher.refetchRange(
        dataset: MarketDataset.prices,
        market: MarketCode.twse,
        from: d,
        to: d,
        ledger: sameDayLedger,
      );
      expect(sameDaySummary.finalized[twse] ?? 0, 0);
    });

    test('滑出回補窗仍未定案（含完全沒有狀態列）→ 只列入 staleOutOfWindow，不進 errors', () async {
      // 起始日 8/03：9/29 的 40 日曆天窗從 8/20 起，8/03–8/19 已滑出窗外
      await db.setSetting(MarketDayRefetcher.trackingSinceKey, '2026-08-03');
      final s = await refetcher.refetchPending(today: today, ledger: ledger);
      expect(s.staleOutOfWindow, isNotEmpty);
      expect(s.staleOutOfWindow.any((e) => e.contains('2026-08-19')), isTrue);
      // 8/20 是窗口起點本身、仍在窗內，不應算進滑出窗外
      expect(s.staleOutOfWindow.any((e) => e.contains('2026-08-20')), isFalse);
      expect(s.errors, isEmpty);
    });

    test('每組每輪最多 finalityRefetchMaxDaysPerRun 天，其餘記入 deferred', () async {
      // 追蹤起始日拉到 8/24：9/29 往回 40 日曆天內的交易日遠多於 10 天
      await db.setSetting(MarketDayRefetcher.trackingSinceKey, '2026-08-24');
      final s = await refetcher.refetchPending(today: today, ledger: ledger);
      expect(
        calls.where((c) => c == 'prices/TWSE'),
        hasLength(ApiConfig.finalityRefetchMaxDaysPerRun),
      );
      const g = (dataset: MarketDataset.prices, market: MarketCode.twse);
      final candidates = refetchCandidateDays(
        today: today,
        trackingSince: DateTime(2026, 8, 24),
      ).length;
      expect(
        s.deferred[g],
        candidates - ApiConfig.finalityRefetchMaxDaysPerRun,
      );
      expect(s.toLogLine(), contains('剩 ${s.deferred[g]} 天'));
    });

    test('🚨 M6：tradingRepository 未注入時跳過當沖/融資券，但不拋例外、價格照常執行', () async {
      final r = MarketDayRefetcher(
        database: db,
        priceRepository: price,
        institutionalRepository: inst,
        shareholdingRepository: sh,
        callDelay: Duration.zero,
      );
      final s = await r.refetchPending(today: today, ledger: ledger);
      expect(calls, contains('prices/TWSE'));
      expect(calls, contains('prices/TPEx'));
      expect(calls, contains('institutional/TWSE'));
      expect(calls, contains('foreignShareholding/TWSE'));
      expect(calls, isNot(contains('dayTrading/TWSE')));
      expect(calls, isNot(contains('margin')));
      expect(s.errors, isEmpty);
    });

    test('refetchRange：範圍內交易日不論狀態一律重抓', () async {
      await db.upsertMarketDayFetch(
        dataset: MarketDataset.prices.code,
        market: MarketCode.twse,
        date: d,
        fetchedAt: DateTime(2026, 9, 25),
        rowCount: 1,
      );
      await refetcher.refetchRange(
        dataset: MarketDataset.prices,
        market: MarketCode.twse,
        from: DateTime(2026, 9, 23),
        to: d,
        ledger: ledger,
      );
      expect(calls.where((c) => c == 'prices/TWSE'), hasLength(2));
    });
  });
}
