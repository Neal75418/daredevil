import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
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

    test('cannotFitAll：帶進來的新股票比剩下的位置多才算', () {
      const full = ComparisonState(symbols: ['2330', '2317', '2454', '3008']);
      expect(full.cannotFitAll(['6505']), isTrue);
      expect(full.cannotFitAll(['2330', '6505']), isTrue);
      expect(full.cannotFitAll(['2330']), isFalse, reason: '已經在清單裡');
      expect(full.cannotFitAll(['2330', '2317']), isFalse);
      expect(full.cannotFitAll([]), isFalse);

      const three = ComparisonState(symbols: ['2330', '2317', '2454']);
      expect(three.cannotFitAll(['3008', '6505']), isTrue, reason: '只進得來一檔');
      expect(three.cannotFitAll(['3008']), isFalse);
      expect(three.cannotFitAll(['3008', '2330']), isFalse, reason: '新的只有一檔');
      expect(three.cannotFitAll(['3008', '3008']), isFalse, reason: '同一檔只算一次');

      const empty = ComparisonState();
      expect(empty.cannotFitAll(['1', '2', '3', '4']), isFalse);
      expect(empty.cannotFitAll(['1', '2', '3', '4', '5']), isTrue);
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
  // 比較清單留到自己移除
  // ==========================================

  group('比較清單留到自己移除', () {
    late ComparisonNotifier notifier;
    List<String> symbols() => container.read(comparisonProvider).symbols;

    setUp(() {
      // 載入一律失敗：這一組只看清單
      when(() => mockDb.getLatestDataDate()).thenThrow(Exception('DB error'));
      notifier = container.read(comparisonProvider.notifier);
    });

    test('再帶別檔進來：已有的留著，新的接在後面', () async {
      await notifier.addStocks(['2330']);
      await notifier.addStocks(['2317']);

      expect(symbols(), ['2330', '2317']);
    });

    test('已經在清單裡的不重複加', () async {
      await notifier.addStocks(['2330', '2317']);
      await notifier.addStocks(['2317']);

      expect(symbols(), ['2330', '2317']);
    });

    test('最多 4 檔：放不進去的不加，已有的不被擠掉', () async {
      await notifier.addStocks(['2330', '2317', '2454']);
      await notifier.addStocks(['3008', '6505']);

      expect(symbols(), ['2330', '2317', '2454', '3008']);
    });

    test('離開比較頁（沒有人在聽了）之後清單還在', () async {
      final sub = container.listen(comparisonProvider, (_, _) {});
      await notifier.addStocks(['2330']);
      sub.close();
      await container.pump();

      expect(symbols(), ['2330']);
    });

    test('不帶股票進來：留著的清單重新載入', () async {
      await notifier.addStocks(['2330']);
      clearInteractions(mockDb);

      await notifier.addStocks([]);

      verify(() => mockDb.getLatestDataDate()).called(1);
      expect(symbols(), ['2330']);
    });

    test('清單是空的、上次加股票失敗留著錯誤：不帶股票再進來，錯誤不跟著', () async {
      await notifier.addStock('2330');
      expect(symbols(), isEmpty, reason: '加失敗會退回');
      expect(container.read(comparisonProvider).error, isNotNull);

      await notifier.addStocks([]);

      final state = container.read(comparisonProvider);
      expect(state.error, isNull);
      expect(state.isLoading, isFalse);
    });

    test('上次載入失敗後再進來：錯誤先清掉、顯示載入中', () async {
      await notifier.addStocks(['2330']);
      expect(container.read(comparisonProvider).error, isNotNull);

      final gate = Completer<DateTime?>();
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) => gate.future);
      final pending = notifier.addStocks(['2317']);

      final state = container.read(comparisonProvider);
      expect(state.error, isNull);
      expect(state.isLoading, isTrue);

      gate.completeError(Exception('還是失敗'));
      await pending;
    });

    test('clear：清單與錯誤都清掉', () async {
      await notifier.addStocks(['2330', '2317']);
      expect(container.read(comparisonProvider).error, isNotNull);

      notifier.clear();

      final state = container.read(comparisonProvider);
      expect(state.symbols, isEmpty);
      expect(state.error, isNull);
      expect(state.isLoading, isFalse);
    });

    test('clear 之後，先前還在跑的載入晚回來失敗：錯誤不寫回來', () async {
      final gate = Completer<DateTime?>();
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) => gate.future);
      final pending = notifier.addStocks(['2330']);

      notifier.clear();
      gate.completeError(Exception('晚回來'));
      await pending;

      final state = container.read(comparisonProvider);
      expect(state.error, isNull);
      expect(state.symbols, isEmpty);
    });

    test('加一檔還在載入時又帶別檔進來、後來那次先失敗：先加的那檔不被退掉', () async {
      await notifier.addStocks(['2330', '2317']);
      final gate = Completer<DateTime?>();
      var calls = 0;
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) {
        if (++calls == 1) return gate.future;
        throw Exception('後來那次');
      });

      final adding = notifier.addStock('2454');
      await notifier.addStocks(['3008']);
      expect(container.read(comparisonProvider).error, isNotNull);
      gate.completeError(Exception('先加的那次'));
      await adding;

      expect(symbols(), ['2330', '2317', '2454', '3008']);
    });

    test('加一檔還在載入時移除另一檔、載入失敗：只退掉剛加的，移除的不會回來', () async {
      await notifier.addStocks(['2330', '2317']);
      final gate = Completer<DateTime?>();
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) => gate.future);

      final adding = notifier.addStock('2454');
      notifier.removeStock('2317');
      gate.completeError(Exception('載入失敗'));
      await adding;

      expect(symbols(), ['2330']);
    });

    /// 下一次載入停在第一步；回傳的 completer 用來讓它失敗
    Completer<DateTime?> holdNextLoad() {
      final gate = Completer<DateTime?>();
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) => gate.future);
      return gate;
    }

    test('清單是空的、加股票失敗：重試會再加那一檔，再失敗再重試也一樣', () async {
      await notifier.addStock('2330');
      expect(symbols(), isEmpty);

      for (var attempt = 0; attempt < 2; attempt++) {
        final gate = holdNextLoad();
        final retrying = notifier.reload();

        final loading = container.read(comparisonProvider);
        expect(loading.symbols, ['2330'], reason: '第 ${attempt + 1} 次重試');
        expect(loading.isLoading, isTrue);
        expect(loading.error, isNull);

        gate.completeError(Exception('還是失敗'));
        await retrying;
        expect(symbols(), isEmpty);
        expect(container.read(comparisonProvider).error, isNotNull);
      }
    });

    test('清單裡有別檔、加股票失敗：重試連那一檔一起載入', () async {
      await notifier.addStocks(['2330', '2317']);
      await notifier.addStock('2454');
      expect(symbols(), ['2330', '2317']);

      final gate = holdNextLoad();
      final retrying = notifier.reload();
      expect(symbols(), ['2330', '2317', '2454']);

      gate.completeError(Exception('還是失敗'));
      await retrying;
      expect(symbols(), ['2330', '2317']);
    });

    test('加股票失敗後移除別檔：重試照樣連那一檔一起載入', () async {
      await notifier.addStocks(['2330', '2317']);
      await notifier.addStock('2454');
      notifier.removeStock('2317');

      final gate = holdNextLoad();
      final retrying = notifier.reload();
      expect(symbols(), ['2330', '2454']);

      gate.completeError(Exception('還是失敗'));
      await retrying;
    });

    test('重試還在載入時又按一次、載入失敗：那一檔照樣退掉', () async {
      await notifier.addStock('2330');

      final gate = holdNextLoad();
      final retrying = [notifier.reload(), notifier.reload()];
      expect(symbols(), ['2330']);
      gate.completeError(Exception('還是失敗'));
      await Future.wait(retrying);

      expect(symbols(), isEmpty);
      expect(container.read(comparisonProvider).error, isNotNull);
    });

    test('加股票失敗後 provider 重建：重新載入不做事', () async {
      await notifier.addStock('2454');
      container.invalidate(comparisonProvider);
      final rebuilt = container.read(comparisonProvider.notifier);
      clearInteractions(mockDb);

      await rebuilt.reload();

      verifyNever(() => mockDb.getLatestDataDate());
      expect(symbols(), isEmpty);
    });

    test('加股票失敗後把錯誤關掉：重新載入只載清單裡的', () async {
      await notifier.addStocks(['2330']);
      await notifier.addStock('2454');
      notifier.clearError();

      final gate = holdNextLoad();
      final reloading = notifier.reload();
      expect(symbols(), ['2330']);
      expect(container.read(comparisonProvider).isLoading, isTrue);

      gate.completeError(Exception('還是失敗'));
      await reloading;
    });

    test('加股票失敗後又帶別檔進來：重試只載清單裡的，不再加先前那一檔', () async {
      await notifier.addStocks(['2330']);
      await notifier.addStock('2454');
      await notifier.addStocks(['2317']);
      expect(symbols(), ['2330', '2317']);

      final gate = holdNextLoad();
      final retrying = notifier.reload();
      expect(symbols(), ['2330', '2317']);
      expect(container.read(comparisonProvider).isLoading, isTrue);

      gate.completeError(Exception('還是失敗'));
      await retrying;
    });

    test('加股票失敗後清空清單：重新載入不做事', () async {
      await notifier.addStock('2454');
      notifier.clear();
      clearInteractions(mockDb);

      await notifier.reload();

      verifyNever(() => mockDb.getLatestDataDate());
      expect(symbols(), isEmpty);
      expect(container.read(comparisonProvider).error, isNull);
    });

    test('有錯誤時把清單移到空：錯誤跟著清掉', () async {
      await notifier.addStocks(['2330']);
      expect(container.read(comparisonProvider).error, isNotNull);

      notifier.removeStock('2330');

      final state = container.read(comparisonProvider);
      expect(state.symbols, isEmpty);
      expect(state.error, isNull);
    });

    test('有錯誤時移除一檔、清單還有別檔：錯誤留著', () async {
      await notifier.addStocks(['2330', '2317']);

      notifier.removeStock('2317');

      expect(container.read(comparisonProvider).error, isNotNull);
    });

    test('加股票失敗後把清單移到空：重新載入不做事', () async {
      await notifier.addStocks(['2330']);
      await notifier.addStock('2454');
      notifier.removeStock('2330');
      clearInteractions(mockDb);

      await notifier.reload();

      verifyNever(() => mockDb.getLatestDataDate());
      expect(symbols(), isEmpty);
    });

    test('正在加的那一檔在載入途中被移除、載入失敗：重試只載清單裡的', () async {
      await notifier.addStocks(['2330']);
      final firstLoad = holdNextLoad();
      final adding = notifier.addStock('2454');
      notifier.removeStock('2454');
      firstLoad.completeError(Exception('載入失敗'));
      await adding;
      expect(container.read(comparisonProvider).error, isNotNull);

      final gate = holdNextLoad();
      final retrying = notifier.reload();
      expect(symbols(), ['2330']);
      expect(container.read(comparisonProvider).isLoading, isTrue);

      gate.completeError(Exception('還是失敗'));
      await retrying;
    });

    test('加股票失敗後再進比較頁、沒有帶股票：重新載入不做事', () async {
      await notifier.addStock('2454');
      await notifier.addStocks([]);
      expect(container.read(comparisonProvider).error, isNull);
      clearInteractions(mockDb);

      await notifier.reload();

      verifyNever(() => mockDb.getLatestDataDate());
      expect(symbols(), isEmpty);
    });

    test('載入途中把清單移到空、載入失敗：不留錯誤，也不再顯示載入中', () async {
      final gate = holdNextLoad();
      final loading = notifier.addStocks(['2330']);
      notifier.removeStock('2330');

      gate.completeError(Exception('載入失敗'));
      await loading;

      final state = container.read(comparisonProvider);
      expect(state.error, isNull);
      expect(state.isLoading, isFalse);
    });
  });

  // ==========================================
  // 資料有讀回來
  // ==========================================

  group('資料有讀回來', () {
    final t = DateTime(2026, 2, 13);
    late Completer<DateTime?> gate;

    setUpAll(() {
      registerFallbackValue(<String>[]);
    });

    setUp(() {
      TaiwanTime.debugNowOverride = () => t;
      gate = Completer<DateTime?>();
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) => gate.future);
      when(
        () => mockCachedDb.loadStockListData(
          symbols: any(named: 'symbols'),
          analysisDate: any(named: 'analysisDate'),
          historyStart: any(named: 'historyStart'),
          historyEnd: any(named: 'historyEnd'),
        ),
      ).thenAnswer((invocation) async {
        final symbols = invocation.namedArguments[#symbols] as List<String>;
        return (
          stocks: {
            for (final s in symbols)
              s: StockMasterEntry(
                symbol: s,
                name: s,
                market: 'TWSE',
                isActive: true,
                updatedAt: t,
              ),
          },
          latestPrices: {
            for (final s in symbols)
              s: DailyPriceEntry(symbol: s, date: t, close: 100, volume: 1000),
          },
          analyses: {
            for (final s in symbols)
              s: DailyAnalysisEntry(
                symbol: s,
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
            for (final s in symbols)
              s: [
                DailyPriceEntry(symbol: s, date: t, close: 100, volume: 1000),
              ],
          },
        );
      });
      when(
        () => mockDb.getLatestValuationsBatch(any(), asOf: any(named: 'asOf')),
      ).thenAnswer(
        (invocation) async => {
          for (final s in invocation.positionalArguments[0] as List<String>)
            s: StockValuationEntry(symbol: s, date: t, per: 12),
        },
      );
      when(
        () => mockDb.getInstitutionalHistoryBatch(
          any(),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer(
        (invocation) async => {
          for (final s in invocation.positionalArguments[0] as List<String>)
            s: [
              DailyInstitutionalEntry(
                symbol: s,
                date: t,
                foreignNet: 1000,
                investmentTrustNet: 0,
                dealerNet: 0,
              ),
            ],
        },
      );
      when(
        () => mockDb.getInstitutionalMarketDates(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => <String, Set<DateTime>>{});
      when(
        () => mockDb.getDividendDistributionsBatch(any()),
      ).thenAnswer((_) async => <String, List<DividendDistributionEntry>>{});
      when(() => mockDb.getEPSHistoryBatch(any())).thenAnswer(
        (invocation) async => {
          for (final s in invocation.positionalArguments[0] as List<String>)
            s: [
              FinancialDataEntry(
                symbol: s,
                date: DateTime(2025, 11, 14),
                statementType: 'INCOME',
                dataType: 'EPS',
                value: 5,
              ),
            ],
        },
      );
      when(
        () => mockDb.getRecentMonthlyRevenueBatch(
          any(),
          months: any(named: 'months'),
        ),
      ).thenAnswer(
        (invocation) async => {
          for (final s in invocation.positionalArguments[0] as List<String>)
            s: [
              MonthlyRevenueEntry(
                symbol: s,
                date: DateTime(2025, 12),
                revenueYear: 2025,
                revenueMonth: 12,
                revenue: 1000,
                yoyGrowth: 10,
              ),
            ],
        },
      );
    });

    tearDown(() {
      TaiwanTime.debugNowOverride = null;
    });

    /// 九份資料各自有哪幾檔
    List<Set<String>> loadedSymbols() {
      final state = container.read(comparisonProvider);
      return [
        state.stocksMap.keys.toSet(),
        state.latestPricesMap.keys.toSet(),
        state.priceHistoriesMap.keys.toSet(),
        state.analysesMap.keys.toSet(),
        state.valuationsMap.keys.toSet(),
        state.institutionalMap.keys.toSet(),
        state.epsMap.keys.toSet(),
        state.revenueMap.keys.toSet(),
        state.summariesMap.keys.toSet(),
      ];
    }

    test('對照：沒有移除時，九份資料兩檔都有', () async {
      final notifier = container.read(comparisonProvider.notifier);
      final loading = notifier.addStocks(['2330', '2317']);
      gate.complete(t);
      await loading;

      expect(container.read(comparisonProvider).error, isNull);
      expect(loadedSymbols(), everyElement({'2330', '2317'}));
    });

    test('加股票失敗、重試成功：那一檔進清單、資料有它、錯誤清掉', () async {
      final notifier = container.read(comparisonProvider.notifier);
      final adding = notifier.addStock('2330');
      gate.completeError(Exception('載入失敗'));
      await adding;
      expect(container.read(comparisonProvider).error, isNotNull);

      when(() => mockDb.getLatestDataDate()).thenAnswer((_) async => t);
      await notifier.reload();

      final state = container.read(comparisonProvider);
      expect(state.symbols, ['2330']);
      expect(state.error, isNull);
      expect(state.isLoading, isFalse);
      expect(loadedSymbols(), everyElement({'2330'}));
    });

    test('還在載入時又帶別檔進來、先前那次先讀完：整份丟掉，等後來那次', () async {
      final notifier = container.read(comparisonProvider.notifier);
      final first = notifier.addStocks(['2330']);
      final secondGate = Completer<DateTime?>();
      when(
        () => mockDb.getLatestDataDate(),
      ).thenAnswer((_) => secondGate.future);
      final second = notifier.addStocks(['2317']);

      gate.complete(t);
      await first;
      expect(container.read(comparisonProvider).isLoading, isTrue);
      expect(loadedSymbols(), everyElement(isEmpty));

      secondGate.complete(t);
      await second;
      expect(container.read(comparisonProvider).isLoading, isFalse);
      expect(loadedSymbols(), everyElement({'2330', '2317'}));
    });

    test('載入途中移除一檔：晚回來的資料不把它寫回去', () async {
      final notifier = container.read(comparisonProvider.notifier);
      final loading = notifier.addStocks(['2330', '2317']);
      notifier.removeStock('2317');
      gate.complete(t);
      await loading;

      final state = container.read(comparisonProvider);
      expect(state.error, isNull);
      expect(state.isLoading, isFalse);
      expect(state.symbols, ['2330']);
      expect(loadedSymbols(), everyElement({'2330'}));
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

        // 先啟動 addStocks（不 await），再立刻又帶同一檔進來
        final firstFuture = notifier.addStocks(['2330']);
        final secondFuture = notifier.addStocks(['2330']);

        // 第二次載入先完成（帶 error）
        await secondFuture;
        final errorAfterSecond = container.read(comparisonProvider).error;
        expect(errorAfterSecond, isNotNull);

        // 第一次載入晚回來（也失敗，但 generation 已過期，應被丟棄）。
        // 丟不同類的例外：同一類的錯誤訊息一樣，覆蓋了也看不出來
        firstCompleter.completeError(
          const NetworkException('first-call-error'),
        );
        await firstFuture;

        // 最終 error 應仍是第二次的，不被第一次覆蓋
        final finalState = container.read(comparisonProvider);
        expect(finalState.error, errorAfterSecond);
      },
    );
  });

  // ==========================================
  // H1 regression: notifier 被 dispose 之後 await 才回來
  // ==========================================
  //
  // container 被 dispose 時 notifier 跟著 dispose（目前只有測試收尾會）。
  // in-flight 的 `_loadAllData` Future 仍會跑到結束、回到 addStock — 在
  // disposed notifier 上讀/寫 state 會 throw UnmountedRefException。
  //
  // `_loadAllData` 在 dispose 之後不寫 state、一律回 false（不算失敗），
  // addStock 拿到 false 就不再碰 state。
  group('H1 regression: load completes after dispose', () {
    test(
      'addStock does not throw when notifier is disposed mid-await',
      () async {
        final completer = Completer<DateTime?>();
        when(
          () => mockDb.getLatestDataDate(),
        ).thenAnswer((_) => completer.future);

        final notifier = container.read(comparisonProvider.notifier);
        // 不 await — 讓 _loadAllData 卡在 getLatestDataDate
        final pending = notifier.addStock('2330');

        // container dispose → notifier dispose → _active = false
        container.dispose();

        // 解開 await：以 error 完成，触發 catch path
        completer.completeError(Exception('post-dispose error'));

        // 不應 throw — _loadAllData 的 catch 不寫 state、回 false，addStock
        // 的尾段就不會跑到退掉那一檔的寫入。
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
        // 該 throw。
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
        () => mockDb.getDividendDistributionsBatch(any()),
      ).thenAnswer((_) async => <String, List<DividendDistributionEntry>>{});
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
        () => mockDb.getDividendDistributionsBatch(any()),
      ).thenAnswer((_) async => <String, List<DividendDistributionEntry>>{});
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
