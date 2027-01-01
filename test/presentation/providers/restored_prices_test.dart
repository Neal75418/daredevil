// 畫面用的歷史價格在分割、減資（比較頁再加除權息）之後換算過。真的資料庫，
// 從每日價格與配發表一路讀到畫面拿的資料。
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/core/utils/taiwan_time.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/core/utils/lru_cache.dart';
import 'package:daredevil/data/database/cached_accessor.dart';
import 'package:daredevil/domain/services/scan_filter_service.dart';
import 'package:daredevil/presentation/providers/comparison_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/screens/comparison/utils/comparison_calculator.dart';

void main() {
  final today = DateTime(2026, 12, 9);
  late AppDatabase db;
  late CachedDatabaseAccessor cachedDb;

  DailyPriceCompanion price(
    String symbol,
    DateTime date,
    double? close,
    double? change,
  ) => DailyPriceCompanion.insert(
    symbol: symbol,
    date: date,
    open: Value(close),
    high: Value(close),
    low: Value(close),
    close: Value(close),
    volume: const Value(1000),
    priceChange: Value(change),
  );

  setUp(() async {
    TaiwanTime.debugNowOverride = () => today;
    db = AppDatabase.forTesting();
    cachedDb = CachedDatabaseAccessor(
      db: db,
      cache: BatchQueryCacheManager(
        maxSize: 50,
        ttl: const Duration(seconds: 30),
      ),
    );
    await db.upsertStocks([
      for (final symbol in ['0053', '2330'])
        StockMasterCompanion.insert(
          symbol: symbol,
          name: symbol,
          market: 'TWSE',
        ),
    ]);
    await db.insertPrices([
      // 一拆八，停牌 12/2～12/7
      price('0053', DateTime(2026, 12, 1), 214.75, 3.2),
      price('0053', DateTime(2026, 12, 8), 24.96, -1.88),
      price('0053', today, 24.7, -0.26),
      // 10/15 與 12/8 除息；12/3 現金增資，那天沒成交
      price('2330', DateTime(2026, 10, 14), 1000, 0),
      price('2330', DateTime(2026, 10, 15), 990, 0),
      price('2330', DateTime(2026, 12, 1), 1000, 10),
      price('2330', DateTime(2026, 12, 2), 1000, 0),
      price('2330', DateTime(2026, 12, 3), null, null),
      price('2330', DateTime(2026, 12, 4), 1000, 0),
      price('2330', DateTime(2026, 12, 7), 1000, 0),
      price('2330', DateTime(2026, 12, 8), 1005, 10),
      price('2330', today, 1010, 5),
    ]);
    await db.upsertDividendDistributions([
      DividendDistributionCompanion.insert(
        symbol: '2330',
        exDate: DateTime(2026, 10, 15),
        cashDividend: 10,
        stockSharesPerThousand: 0,
        closeBefore: const Value(1000),
        referencePrice: const Value(990),
      ),
      DividendDistributionCompanion.insert(
        symbol: '2330',
        exDate: DateTime(2026, 12, 3),
        cashDividend: 0,
        stockSharesPerThousand: 0,
        closeBefore: const Value(1000),
        referencePrice: const Value(700),
      ),
      DividendDistributionCompanion.insert(
        symbol: '2330',
        exDate: DateTime(2026, 12, 8),
        cashDividend: 5,
        stockSharesPerThousand: 0,
        closeBefore: const Value(1000),
        referencePrice: const Value(995),
      ),
    ]);
  });

  tearDown(() async {
    TaiwanTime.debugNowOverride = null;
    await db.close();
  });

  test('比較頁：分割與除權息都換算、現金增資不換算，最新的收盤價不變', () async {
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        cachedDbProvider.overrideWithValue(cachedDb),
      ],
    );
    addTearDown(container.dispose);

    await container.read(comparisonProvider.notifier).addStocks([
      '0053',
      '2330',
    ]);

    final state = container.read(comparisonProvider);
    expect(state.error, isNull);
    List<double?> closes(String symbol) => [
      for (final p in state.priceHistoriesMap[symbol]!) p.close,
    ];
    expect(closes('0053'), [closeTo(26.84, 1e-9), 24.96, 24.7]);
    expect(closes('2330'), [
      closeTo(990 * 0.995, 1e-9),
      closeTo(990 * 0.995, 1e-9),
      closeTo(995, 1e-9),
      closeTo(995, 1e-9),
      null,
      closeTo(995, 1e-9),
      closeTo(995, 1e-9),
      1005,
      1010,
    ]);
    expect(state.latestPricesMap['0053']!.close, 24.7);
    expect(state.latestPricesMap['2330']!.close, 1010);
  });

  for (final (name, today) in [
    ('資料到今天', DateTime(2026, 5, 4)),
    ('資料停在四週前', DateTime(2026, 6, 1)),
  ]) {
    test('比較頁近3月報酬：春節那段 90 天湊不滿 60 個交易日，照樣有數字；剛上市的沒有（$name）', () async {
      final lastDay = DateTime(2026, 5, 4);
      TaiwanTime.debugNowOverride = () => today;
      // setUp 放的價格比較新，留著的話最新的資料不是 lastDay
      await db.delete(db.dailyPrice).go();
      final days = [
        for (
          var d = DateTime(2025, 12, 1);
          !d.isAfter(lastDay);
          d = DateTime(d.year, d.month, d.day + 1)
        )
          if (TaiwanCalendar.isTradingDay(d)) d,
      ];
      final start = days[days.length - 60];
      expect(
        days.where(
          (d) => !d.isBefore(
            DateContext.forDate(lastDay, historyDays: 90).historyStart,
          ),
        ),
        hasLength(lessThan(60)),
        reason: '前提：90 天裡不到 60 個交易日',
      );
      await db.upsertStocks([
        for (final symbol in ['1101', '6599'])
          StockMasterCompanion.insert(
            symbol: symbol,
            name: symbol,
            market: 'TWSE',
          ),
      ]);
      await db.insertPrices([
        // 期間第一天與前一天沒有成交，再前一天收 100；最後一天收 110
        for (final (i, d) in days.indexed)
          price('1101', d, switch (i - (days.length - 60)) {
            < -1 => 100,
            -1 || 0 => null,
            59 => 110,
            _ => 105,
          }, null),
        for (final d in days.where((d) => d.isAfter(start)))
          price('6599', d, 50, null),
      ]);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          cachedDbProvider.overrideWithValue(cachedDb),
        ],
      );
      addTearDown(container.dispose);

      await container.read(comparisonProvider.notifier).addStocks([
        '1101',
        '6599',
      ]);

      final state = container.read(comparisonProvider);
      expect(state.error, isNull);
      double? threeMonths(String symbol) =>
          ComparisonCalculator.priceReturn(state.priceHistoriesMap, symbol, 60);
      expect(threeMonths('1101'), closeTo(10, 1e-9));
      expect(threeMonths('6599'), isNull);
    });
  }

  test('比較頁摘要：除權息當天沒有漲跌價差時，漲跌也用換算過的價格', () async {
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '3001', name: '3001', market: 'TPEx'),
    ]);
    // 直接相比是 -1%，跟參考價 90 比是漲停
    await db.insertPrices([
      price('3001', DateTime(2026, 12, 8), 100, 0),
      price('3001', today, 99, null),
    ]);
    await db.upsertDividendDistributions([
      DividendDistributionCompanion.insert(
        symbol: '3001',
        exDate: today,
        cashDividend: 10,
        stockSharesPerThousand: 0,
        closeBefore: const Value(100),
        referencePrice: const Value(90),
      ),
    ]);
    await db.insertAnalysis(
      DailyAnalysisCompanion.insert(
        symbol: '3001',
        date: today,
        trendState: 'UP',
        computedAt: Value(today),
      ),
    );
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        cachedDbProvider.overrideWithValue(cachedDb),
      ],
    );
    addTearDown(container.dispose);

    await container.read(comparisonProvider.notifier).addStocks(['3001']);

    final state = container.read(comparisonProvider);
    expect(state.error, isNull);
    expect(state.summariesMap['3001']!.keySignals, contains('summary.limitUp'));
  });

  test('掃描頁卡片的走勢小圖：分割換算過，取最近 30 筆', () async {
    await db.insertPrices([
      for (var i = 1; i <= 30; i++)
        price('0053', DateTime(2026, 12, 1 - i), 214.75, 0),
    ]);
    final items = await const ScanFilterService().buildStockItems(
      analyses: [
        DailyAnalysisEntry(
          symbol: '0053',
          date: today,
          trendState: 'UP',
          reversalState: 'NONE',
          scoreShort: 20,
          scoreLong: 20,
          computedAt: today,
        ),
      ],
      dateCtx: DateContext.now(historyDays: 90),
      cachedDb: cachedDb,
      watchlistSymbols: const {},
    );

    expect(items.single.recentPrices, [
      for (var i = 0; i < 28; i++) closeTo(26.84, 1e-9),
      24.96,
      24.7,
    ]);
    expect(items.single.latestClose, 24.7);
  });
}
