import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/utils/taiwan_time.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/cached_accessor.dart';
import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/comparison_provider.dart';

// ==========================================
// Mocks
// ==========================================

class MockAppDatabase extends Mock implements AppDatabase {}

class MockCachedDatabaseAccessor extends Mock
    implements CachedDatabaseAccessor {}

// ==========================================
// Tests
// ==========================================

void main() {
  late MockAppDatabase mockDb;
  late MockCachedDatabaseAccessor mockCachedDb;
  late ProviderContainer container;

  setUp(() {
    mockDb = MockAppDatabase();
    mockCachedDb = MockCachedDatabaseAccessor();

    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(mockDb),
        cachedDbProvider.overrideWithValue(mockCachedDb),
      ],
    );
  });

  tearDown(() {
    container.dispose();
  });

  // ==========================================
  // ComparisonState
  // ==========================================

  group('ComparisonState', () {
    test('has correct default values', () {
      const state = ComparisonState();

      expect(state.symbols, isEmpty);
      expect(state.stocksMap, isEmpty);
      expect(state.latestPricesMap, isEmpty);
      expect(state.priceHistoriesMap, isEmpty);
      expect(state.analysesMap, isEmpty);
      expect(state.valuationsMap, isEmpty);
      expect(state.institutionalMap, isEmpty);
      expect(state.epsMap, isEmpty);
      expect(state.revenueMap, isEmpty);
      expect(state.summariesMap, isEmpty);
      expect(state.isLoading, isFalse);
      expect(state.error, isNull);
    });

    test('canAddMore is true when less than 4 stocks', () {
      const state = ComparisonState(symbols: ['2330', '2317', '2454']);
      expect(state.canAddMore, isTrue);
    });

    test('canAddMore is false when 4 stocks', () {
      const state = ComparisonState(symbols: ['2330', '2317', '2454', '3008']);
      expect(state.canAddMore, isFalse);
    });

    test('hasEnoughToCompare is true when >= 2 stocks', () {
      const state = ComparisonState(symbols: ['2330', '2317']);
      expect(state.hasEnoughToCompare, isTrue);
    });

    test('hasEnoughToCompare is false when < 2 stocks', () {
      const state = ComparisonState(symbols: ['2330']);
      expect(state.hasEnoughToCompare, isFalse);
    });

    test('hasEnoughToCompare is false when empty', () {
      const state = ComparisonState();
      expect(state.hasEnoughToCompare, isFalse);
    });

    test('copyWith preserves unset values', () {
      const state = ComparisonState(symbols: ['2330'], isLoading: true);

      final copied = state.copyWith();
      expect(copied.symbols, ['2330']);
      expect(copied.isLoading, isTrue);
    });

    test('copyWith with sentinel handles error correctly', () {
      const state = ComparisonState(error: 'old error');

      // Not passing error → preserves
      final preserved = state.copyWith();
      expect(preserved.error, 'old error');

      // Passing null → clears
      final cleared = state.copyWith(error: null);
      expect(cleared.error, isNull);

      // Passing new value → updates
      final updated = state.copyWith(error: 'new error');
      expect(updated.error, 'new error');
    });
  });

  // ==========================================
  // ComparisonNotifier
  // ==========================================

  group('ComparisonNotifier', () {
    test('initial state is empty', () {
      final state = container.read(comparisonProvider);
      expect(state.symbols, isEmpty);
      expect(state.isLoading, isFalse);
    });

    test('addStock skips duplicate symbol', () async {
      // 用 addStocks 設定初始狀態（不回滾）
      when(() => mockDb.getLatestDataDate()).thenThrow(Exception('DB error'));

      final notifier = container.read(comparisonProvider.notifier);
      await notifier.addStocks(['2330']);
      expect(container.read(comparisonProvider).symbols, ['2330']);

      // Second add: same symbol should be skipped (guard: symbols.contains)
      await notifier.addStock('2330');
      expect(container.read(comparisonProvider).symbols, hasLength(1));
    });

    test('addStock skips when at max capacity', () async {
      when(() => mockDb.getLatestDataDate()).thenThrow(Exception('DB error'));

      final notifier = container.read(comparisonProvider.notifier);
      await notifier.addStocks(['2330', '2317', '2454', '3008']);
      expect(container.read(comparisonProvider).symbols, hasLength(4));

      // 5th stock should be skipped (guard: !canAddMore)
      await notifier.addStock('6505');
      expect(container.read(comparisonProvider).symbols, hasLength(4));
      expect(
        container.read(comparisonProvider).symbols,
        isNot(contains('6505')),
      );
    });

    test('removeStock removes symbol from state', () async {
      // 用 addStocks 設定初始狀態（不回滾）
      when(() => mockDb.getLatestDataDate()).thenThrow(Exception('DB error'));

      final notifier = container.read(comparisonProvider.notifier);
      await notifier.addStocks(['2330']);
      expect(container.read(comparisonProvider).symbols, contains('2330'));

      // Remove it
      notifier.removeStock('2330');
      expect(container.read(comparisonProvider).symbols, isEmpty);
    });

    test('removeStock is no-op for nonexistent symbol', () {
      final notifier = container.read(comparisonProvider.notifier);
      notifier.removeStock('nonexistent');
      final state = container.read(comparisonProvider);
      expect(state.symbols, isEmpty);
    });

    test('addStock handles error when DB fails', () async {
      when(() => mockDb.getLatestDataDate()).thenThrow(Exception('DB error'));

      final notifier = container.read(comparisonProvider.notifier);
      await notifier.addStock('2330');

      final state = container.read(comparisonProvider);
      expect(state.isLoading, isFalse);
      expect(state.error, isNotNull);
      // addStock 失敗時應回滾，避免佔用名額
      expect(state.symbols, isNot(contains('2330')));
    });

    test(
      'addStock allows re-adding after previous failure (rollback unblocks)',
      () async {
        when(() => mockDb.getLatestDataDate()).thenThrow(Exception('DB error'));

        final notifier = container.read(comparisonProvider.notifier);

        // 第一次失敗 → 回滾
        await notifier.addStock('2330');
        expect(container.read(comparisonProvider).symbols, isEmpty);

        // 第二次嘗試不應被 symbols.contains 擋住
        await notifier.addStock('2330');
        // 仍然失敗（mock 未變），但重點是沒被跳過：error 被重新設定
        final state = container.read(comparisonProvider);
        expect(state.error, isNotNull);
        expect(state.symbols, isEmpty); // 再次回滾
      },
    );

    test('addStocks deduplicates and limits to 4', () async {
      when(() => mockDb.getLatestDataDate()).thenThrow(Exception('DB error'));

      final notifier = container.read(comparisonProvider.notifier);
      await notifier.addStocks([
        '2330',
        '2317',
        '2330', // duplicate
        '2454',
        '3008',
        '6505', // should be ignored (5th)
      ]);

      final state = container.read(comparisonProvider);
      expect(state.symbols, hasLength(4));
      expect(state.symbols, ['2330', '2317', '2454', '3008']);
    });

    test('addStocks does nothing for empty list', () async {
      final notifier = container.read(comparisonProvider.notifier);
      await notifier.addStocks([]);

      final state = container.read(comparisonProvider);
      expect(state.symbols, isEmpty);
      expect(state.isLoading, isFalse);
    });
  });

  // ==========================================
  // _loadAllData generation token
  // ==========================================

  group('_loadAllData generation token', () {
    test(
      'stale load result is discarded when newer load completes first',
      () async {
        // 用 Completer 控制第一次 getLatestDataDate 的完成時機
        final firstCompleter = Completer<DateTime?>();
        var callCount = 0;

        when(() => mockDb.getLatestDataDate()).thenAnswer((_) {
          callCount++;
          if (callCount == 1) return firstCompleter.future; // 第一次：延遲
          throw Exception('second-call-error'); // 第二次：立即失敗
        });

        final notifier = container.read(comparisonProvider.notifier);

        // 先啟動 addStocks（不 await），再立刻 reload
        final firstFuture = notifier.addStocks(['2330']);
        final secondFuture = notifier.reload();

        // 第二次載入先完成（帶 error）
        await secondFuture;
        final errorAfterSecond = container.read(comparisonProvider).error;
        expect(errorAfterSecond, isNotNull);

        // 第一次載入晚回來（也失敗，但 generation 已過期，應被丟棄）
        firstCompleter.completeError(Exception('first-call-error'));
        await firstFuture;

        // 最終 error 應仍是第二次的，不被第一次覆蓋
        // （若 generation token 未生效，error 會被重新設定為不同物件）
        final finalState = container.read(comparisonProvider);
        expect(identical(finalState.error, errorAfterSecond), isTrue);
      },
    );
  });

  // ==========================================
  // H1 regression: autoDispose state-after-await race
  // ==========================================
  //
  // `comparisonProvider` 是 autoDispose（無 keepAlive）；user 加股票後立刻
  // 離開頁面會觸發 dispose。in-flight 的 `_loadAllData` Future 仍會跑到
  // 結束、回到 addStock 的 `if (state.error != null)` 行 — 在 disposed
  // notifier 上讀/寫 state 在 Riverpod 2.x 會 throw StateError。
  //
  // Fix：addStock 在讀寫 state 前 guard `_active`，_loadAllData 的 catch
  // 也 guard `_active` 不寫 error state。
  group('H1 regression: autoDispose race when load completes after dispose', () {
    test(
      'addStock does not throw StateError when notifier is disposed mid-await',
      () async {
        final completer = Completer<DateTime?>();
        when(
          () => mockDb.getLatestDataDate(),
        ).thenAnswer((_) => completer.future);

        final notifier = container.read(comparisonProvider.notifier);
        // 不 await — 讓 _loadAllData 卡在 getLatestDataDate
        final pending = notifier.addStock('2330');

        // 模擬 user 離頁：container dispose → notifier dispose → _active = false
        container.dispose();

        // 解開 await：以 error 完成，触發 catch path
        completer.completeError(Exception('post-dispose error'));

        // 不應 throw — _loadAllData 的 catch 與 addStock 的尾段都該 guard
        // `_active` 跳過 state 寫入。
        await expectLater(pending, completes);
      },
    );

    test(
      'addStock does not throw when load succeeds after notifier disposed',
      () async {
        final completer = Completer<DateTime?>();
        when(
          () => mockDb.getLatestDataDate(),
        ).thenAnswer((_) => completer.future);

        final notifier = container.read(comparisonProvider.notifier);
        final pending = notifier.addStock('2330');

        container.dispose();

        // 成功 path：getLatestDataDate 回 null，後續 _cachedDb.loadStockListData
        // 等也會被 disposed 的 mock 設定影響，但只要 `_active` guard 起作用就不
        // 該 throw StateError。
        completer.complete(null);

        await expectLater(pending, completes);
      },
    );
  });

  // ==========================================
  // 法人沒有列的日子照 0 算
  // ==========================================

  group('法人沒有列的日子照 0 算', () {
    final t = DateTime(2026, 2, 13);
    DateTime daysBefore(int n) => t.subtract(Duration(days: n));

    StockMasterEntry stock(String symbol, String market) => StockMasterEntry(
      symbol: symbol,
      name: symbol,
      market: market,
      isActive: true,
      updatedAt: t,
    );

    DailyPriceEntry price(
      String symbol,
      DateTime date, {
      double? close = 100,
    }) =>
        DailyPriceEntry(symbol: symbol, date: date, close: close, volume: 1000);

    DailyInstitutionalEntry inst(String symbol, DateTime date) =>
        DailyInstitutionalEntry(
          symbol: symbol,
          date: date,
          foreignNet: 1000,
          investmentTrustNet: 0,
          dealerNet: 0,
        );

    setUpAll(() {
      registerFallbackValue(<String>[]);
    });

    setUp(() {
      TaiwanTime.debugNowOverride = () => t;
    });

    tearDown(() {
      TaiwanTime.debugNowOverride = null;
    });

    test('比較頁拿到補過的法人資料', () async {
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) async => t);
      when(
        () => mockCachedDb.loadStockListData(
          symbols: any(named: 'symbols'),
          analysisDate: any(named: 'analysisDate'),
          historyStart: any(named: 'historyStart'),
          historyEnd: any(named: 'historyEnd'),
        ),
      ).thenAnswer(
        (_) async => (
          stocks: {
            '2330': stock('2330', 'TWSE'),
            '2331': stock('2331', 'TPEx'),
            '2332': stock('2332', 'TPEx'),
          },
          latestPrices: <String, DailyPriceEntry>{},
          // 有分析才產生摘要
          analyses: {
            '2332': DailyAnalysisEntry(
              symbol: '2332',
              date: t,
              trendState: 'UP',
              reversalState: 'NONE',
              scoreShort: 0,
              scoreLong: 0,
              computedAt: t,
            ),
          },
          reasons: <String, List<DailyReasonEntry>>{},
          priceHistories: {
            '2330': [
              // 法人窗（T−10 起）之外，不補
              price('2330', daysBefore(11)),
              price('2330', daysBefore(4)),
              price('2330', daysBefore(3)),
              price('2330', daysBefore(2), close: null),
              price('2330', daysBefore(1)),
              price('2330', t),
            ],
            '2331': [price('2331', daysBefore(4)), price('2331', t)],
            '2332': [
              price('2332', daysBefore(4)),
              price('2332', daysBefore(3)),
              price('2332', daysBefore(2)),
              price('2332', daysBefore(1)),
            ],
          },
        ),
      );
      when(
        () => mockDb.getLatestValuationsBatch(any(), asOf: any(named: 'asOf')),
      ).thenAnswer((_) async => <String, StockValuationEntry>{});
      when(
        () => mockDb.getInstitutionalHistoryBatch(
          any(),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer(
        (_) async => {
          '2330': [inst('2330', daysBefore(4)), inst('2330', daysBefore(1))],
          '2331': [inst('2331', daysBefore(4))],
          '2332': [
            inst('2332', daysBefore(4)),
            inst('2332', daysBefore(2)),
            inst('2332', daysBefore(1)),
          ],
        },
      );
      when(
        () => mockDb.getInstitutionalMarketDates(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer(
        (_) async => {
          'TWSE': {
            daysBefore(11),
            daysBefore(4),
            daysBefore(3),
            daysBefore(2),
            daysBefore(1),
          },
          'TPEx': {
            daysBefore(4),
            daysBefore(3),
            daysBefore(2),
            daysBefore(1),
            t,
          },
        },
      );
      when(
        () => mockDb.getEPSHistoryBatch(any()),
      ).thenAnswer((_) async => <String, List<FinancialDataEntry>>{});
      when(
        () => mockDb.getRecentMonthlyRevenueBatch(
          any(),
          months: any(named: 'months'),
        ),
      ).thenAnswer((_) async => <String, List<MonthlyRevenueEntry>>{});

      await container.read(comparisonProvider.notifier).addStocks([
        '2330',
        '2331',
        '2332',
      ]);

      final state = container.read(comparisonProvider);
      expect(state.error, isNull);
      // T−3 補 0；T−11 在窗外、T−2 收盤價空值、T 上市法人還沒到，都不補
      expect(state.institutionalMap['2330']!.map((e) => e.date), [
        daysBefore(4),
        daysBefore(3),
        daysBefore(1),
      ]);
      expect(state.institutionalMap['2330']![1].foreignNet, 0);
      // 上櫃到了 T 就補
      expect(state.institutionalMap['2331']!.map((e) => e.date), [
        daysBefore(4),
        t,
      ]);
      // 摘要也用補過的清單：T−3 補 0 後連買只剩 2 天，沒有「連續買超」那條，
      // 只剩最新一天的法人動向（原始列 T−4、T−2、T−1 會數成連 3 天）
      expect(state.summariesMap['2332']!.supportingData, hasLength(1));
      verify(
        () => mockDb.getInstitutionalMarketDates(
          startDate: daysBefore(10),
          endDate: null,
        ),
      ).called(1);
    });
  });

  // ==========================================
  // 摘要用到的營收與估值
  // ==========================================

  group('摘要用到的營收與估值', () {
    final t = DateTime(2026, 2, 13);

    MonthlyRevenueEntry revenue(int month, double yoyGrowth) =>
        MonthlyRevenueEntry(
          symbol: '2330',
          date: DateTime(2025, month),
          revenueYear: 2025,
          revenueMonth: month,
          revenue: 1000,
          yoyGrowth: yoyGrowth,
        );

    setUpAll(() {
      registerFallbackValue(<String>[]);
    });

    setUp(() {
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) async => t);
      when(
        () => mockCachedDb.loadStockListData(
          symbols: any(named: 'symbols'),
          analysisDate: any(named: 'analysisDate'),
          historyStart: any(named: 'historyStart'),
          historyEnd: any(named: 'historyEnd'),
        ),
      ).thenAnswer(
        (_) async => (
          stocks: <String, StockMasterEntry>{},
          latestPrices: <String, DailyPriceEntry>{},
          // 有分析才產生摘要
          analyses: {
            '2330': DailyAnalysisEntry(
              symbol: '2330',
              date: t,
              trendState: 'UP',
              reversalState: 'NONE',
              scoreShort: 0,
              scoreLong: 0,
              computedAt: t,
            ),
          },
          reasons: <String, List<DailyReasonEntry>>{},
          priceHistories: <String, List<DailyPriceEntry>>{},
        ),
      );
      when(
        () => mockDb.getLatestValuationsBatch(any(), asOf: any(named: 'asOf')),
      ).thenAnswer((_) async => <String, StockValuationEntry>{});
      when(
        () => mockDb.getInstitutionalHistoryBatch(
          any(),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => <String, List<DailyInstitutionalEntry>>{});
      when(
        () => mockDb.getInstitutionalMarketDates(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => <String, Set<DateTime>>{});
      when(
        () => mockDb.getEPSHistoryBatch(any()),
      ).thenAnswer((_) async => <String, List<FinancialDataEntry>>{});
      when(
        () => mockDb.getRecentMonthlyRevenueBatch(
          any(),
          months: any(named: 'months'),
        ),
      ).thenAnswer((_) async => <String, List<MonthlyRevenueEntry>>{});
    });

    test('估值傳進摘要', () async {
      when(
        () => mockDb.getLatestValuationsBatch(any(), asOf: any(named: 'asOf')),
      ).thenAnswer(
        (_) async => {
          '2330': StockValuationEntry(symbol: '2330', date: t, per: 12),
        },
      );

      await container.read(comparisonProvider.notifier).addStocks(['2330']);

      expect(
        container
            .read(comparisonProvider)
            .summariesMap['2330']!
            .supportingData
            .single,
        contains('summary.pe'),
      );
    });

    test('營收年增率用最新一個月，不是載入的月份裡最舊的', () async {
      // 批次查詢是新到舊
      when(
        () => mockDb.getRecentMonthlyRevenueBatch(
          any(),
          months: any(named: 'months'),
        ),
      ).thenAnswer(
        (_) async => {
          '2330': [revenue(11, 60), revenue(10, 5), revenue(9, -45)],
        },
      );

      await container.read(comparisonProvider.notifier).addStocks(['2330']);

      final state = container.read(comparisonProvider);
      expect(state.error, isNull);
      final summary = state.summariesMap['2330']!;
      expect(
        summary.supportingData.single,
        contains('summary.revenueYoySurge'),
      );
      // 畫面顯示的是這個標籤；取成最舊的 -45% 會變成明顯偏空
      expect(summary.sentiment, SummarySentiment.neutral);
      // 比較表與雷達圖取第一筆當最新月，順序不能被摘要動到
      expect(state.revenueMap['2330']!.map((r) => r.revenueMonth), [11, 10, 9]);
    });
  });
}
