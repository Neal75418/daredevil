import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/update/history_coverage.dart';

/// 「歷史資料補齊」的定義只能有一份：回補（HistoricalPriceSyncer）決定要
/// 補哪些（日, 市場），一次抓完（HistoryCatchUp）也要用同一份判斷，兩邊才不會一個說
/// 補齊了、另一個還在補。
class MockAppDatabase extends Mock implements AppDatabase {}

StockMasterEntry _stock(String symbol, String market) => StockMasterEntry(
  symbol: symbol,
  name: symbol,
  market: market,
  isActive: true,
  updatedAt: DateTime(2026, 9, 1),
);

void main() {
  final endDay = DateTime(2026, 9, 18); // 週五
  const thresholds = {MarketCode.twse: 500, MarketCode.tpex: 400};

  /// 回補窗內所有交易日（新→舊），不含 endDay 當天
  List<DateTime> tradingDaysInWindow() {
    final start = endDay.subtract(
      const Duration(days: RuleParams.historyRequiredDays),
    );
    return [
      for (
        var d = endDay.subtract(const Duration(days: 1));
        !d.isBefore(start);
        d = d.subtract(const Duration(days: 1))
      )
        if (TaiwanCalendar.isTradingDay(d)) d,
    ];
  }

  Map<String, Map<String, int>> countsFor(
    Iterable<DateTime> days, {
    int twse = 900,
    int tpex = 800,
  }) => {
    MarketCode.twse: {for (final d in days) DateContext.formatYmd(d): twse},
    MarketCode.tpex: {for (final d in days) DateContext.formatYmd(d): tpex},
  };

  group('findMissingMarketDays', () {
    test('全缺（新安裝）→ 由新到舊、每天依市場排入', () {
      final missing = findMissingMarketDays(
        endDay: endDay,
        thresholds: thresholds,
        dayCounts: const {},
      );
      final days = tradingDaysInWindow();
      expect(missing.length, days.length * 2);
      expect(missing.first, (days.first, MarketCode.twse));
      expect(missing[1], (days.first, MarketCode.tpex));
      expect(missing.last.$1, days.last);
    });

    test('筆數未達門檻才算缺漏；當天（endDay）不算', () {
      final days = tradingDaysInWindow();
      final counts = countsFor(days);
      counts[MarketCode.tpex]![DateContext.formatYmd(days[3])] = 399;
      final missing = findMissingMarketDays(
        endDay: endDay,
        thresholds: thresholds,
        dayCounts: counts,
      );
      expect(missing, [(days[3], MarketCode.tpex)]);
    });

    test('只看有門檻的市場（股票主檔為空的市場略過）', () {
      final missing = findMissingMarketDays(
        endDay: endDay,
        thresholds: const {MarketCode.twse: 500},
        dayCounts: const {},
      );
      expect(missing.every((m) => m.$2 == MarketCode.twse), isTrue);
    });
  });

  group('HistoryCoverage', () {
    test('全缺', () {
      final c = HistoryCoverage.from(
        endDay: endDay,
        thresholds: thresholds,
        dayCounts: const {},
      );
      final total = tradingDaysInWindow().length * 2;
      expect(c.total, total);
      expect(c.covered, 0);
      expect(c.missing, total);
    });

    test('全部補齊', () {
      final c = HistoryCoverage.from(
        endDay: endDay,
        thresholds: thresholds,
        dayCounts: countsFor(tradingDaysInWindow()),
      );
      expect(c.total, tradingDaysInWindow().length * 2);
      expect(c.missing, 0);
    });

    test('沒有任何市場（股票主檔尚未同步）→ 0/0', () {
      final c = HistoryCoverage.from(
        endDay: endDay,
        thresholds: const {},
        dayCounts: const {},
      );
      expect(c.total, 0);
    });
  });

  group('coverageThreshold（回補與進度共用的門檻公式）', () {
    test('市場股數 × 比例，無條件進位', () {
      expect(
        coverageThreshold(3),
        (3 * ApiConfig.historicalMarketDayMinCoverageRatio).ceil(),
      );
      expect(coverageThreshold(0), 0);
    });
  });

  group('loadHistoryCoverage（從 DB 算進度）', () {
    late MockAppDatabase db;
    setUp(() {
      db = MockAppDatabase();
      registerFallbackValue(DateTime(2000));
    });

    test('上櫃主檔為空 → 只算上市；以股數門檻判斷每日是否補齊', () async {
      when(() => db.getStocksByMarket(MarketCode.twse)).thenAnswer(
        (_) async => [
          _stock('2330', MarketCode.twse),
          _stock('2317', MarketCode.twse),
        ],
      );
      when(
        () => db.getStocksByMarket(MarketCode.tpex),
      ).thenAnswer((_) async => []);
      final days = tradingDaysInWindow();
      when(
        () => db.getPriceCountsByDayAndMarket(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer(
        (_) async => {
          MarketCode.twse: {
            // 2 檔股票 → 門檻 1：最新一天有 1 筆算補齊，其餘缺
            DateContext.formatYmd(days.first): 1,
          },
        },
      );

      final c = await loadHistoryCoverage(
        db,
        DateTime(2026, 9, 18, 17),
        dataDate: DateTime(2026, 9, 17),
      );

      expect(c.total, days.length);
      expect(c.covered, 1);
    });

    // 資料是當天的（收盤後已更新）時，窗口仍與回補一致、右端是今天：
    // 回補還會去補的最舊那天，這裡也得算它缺。
    test('資料是當天的 → 窗口右端仍是今天（與回補同一個窗）', () async {
      when(
        () => db.getStocksByMarket(MarketCode.twse),
      ).thenAnswer((_) async => [_stock('2330', MarketCode.twse)]);
      when(
        () => db.getStocksByMarket(MarketCode.tpex),
      ).thenAnswer((_) async => []);
      final today = DateTime(2026, 9, 18);
      final oldest = today.subtract(
        const Duration(days: RuleParams.historyRequiredDays),
      );
      expect(TaiwanCalendar.isTradingDay(oldest), isTrue, reason: '前提');
      // 今天與窗內都齊，只缺回補窗最舊那天
      final counts = <String, int>{
        for (
          var d = today;
          d.isAfter(oldest);
          d = d.subtract(const Duration(days: 1))
        )
          DateContext.formatYmd(d): 1,
      };
      when(
        () => db.getPriceCountsByDayAndMarket(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => {MarketCode.twse: counts});

      final c = await loadHistoryCoverage(
        db,
        DateTime(2026, 9, 18, 17),
        dataDate: today,
      );

      expect(c.missing, 1);
    });

    // 資料只是落後幾天（更新失敗／尚未跑）時，最近幾天的 0 筆不是「歷史沒
    // 補齊」——那是落後提示的事。窗口右端取資料日，這裡只管歷史深度。
    test('🚨 窗口以資料日為右端：資料落後的近幾天不算歷史缺漏', () async {
      when(
        () => db.getStocksByMarket(MarketCode.twse),
      ).thenAnswer((_) async => [_stock('2330', MarketCode.twse)]);
      when(
        () => db.getStocksByMarket(MarketCode.tpex),
      ).thenAnswer((_) async => []);
      // 資料停在 9/17，舊日子全齊
      final start = DateTime(
        2026,
        9,
        17,
      ).subtract(const Duration(days: RuleParams.historyRequiredDays));
      final counts = <String, int>{
        for (
          var d = DateTime(2026, 9, 17);
          !d.isBefore(start);
          d = d.subtract(const Duration(days: 1))
        )
          DateContext.formatYmd(d): 1,
      };
      when(
        () => db.getPriceCountsByDayAndMarket(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => {MarketCode.twse: counts});

      // 現在已是 9/25：9/18～9/24 沒資料，但那是「落後」不是「歷史缺漏」
      final c = await loadHistoryCoverage(
        db,
        DateTime(2026, 9, 25, 17),
        dataDate: DateTime(2026, 9, 17),
      );

      expect(c.total, greaterThan(200));
      expect(c.missing, 0);
    });
  });

  group('loadLatestCompleteDay（真的資料庫）', () {
    late AppDatabase db;
    final from = DateTime(2026, 12, 21);
    final to = DateTime(2026, 12, 24, 15);

    setUp(() async {
      db = AppDatabase.forTesting();
      await db.upsertStocks([
        for (final (symbol, market) in [
          ('2330', MarketCode.twse),
          ('2317', MarketCode.twse),
          ('2454', MarketCode.twse),
          ('6488', MarketCode.tpex),
        ])
          StockMasterCompanion.insert(
            symbol: symbol,
            name: symbol,
            market: market,
          ),
      ]);
    });
    tearDown(() => db.close());

    Future<void> add(int day, List<String> symbols) => db.insertPrices([
      for (final symbol in symbols)
        DailyPriceCompanion.insert(
          symbol: symbol,
          date: DateTime(2026, 12, day),
        ),
    ]);

    test('最新的一天有一個市場沒到齊：用前一天', () async {
      await add(22, ['2330', '2317', '6488']);
      await add(23, ['2330', '2317', '6488']);
      // 上市三檔，要兩檔才算齊
      await add(24, ['2330', '6488']);
      expect(
        await loadLatestCompleteDay(db, from: from, to: to),
        DateTime(2026, 12, 23),
      );
      await add(24, ['2317']);
      expect(
        await loadLatestCompleteDay(db, from: from, to: to),
        DateTime(2026, 12, 24),
      );
    });

    test('頭尾兩天都算，範圍外的不算', () async {
      await add(18, ['2330', '2317', '6488']);
      expect(await loadLatestCompleteDay(db, from: from, to: to), isNull);
      await add(25, ['2330', '2317', '6488']);
      expect(await loadLatestCompleteDay(db, from: from, to: to), isNull);
      await add(21, ['2330', '2317', '6488']);
      expect(await loadLatestCompleteDay(db, from: from, to: to), from);
      await add(24, ['2330', '2317', '6488']);
      expect(
        await loadLatestCompleteDay(db, from: from, to: to),
        DateTime(2026, 12, 24),
      );
    });
  });
}
