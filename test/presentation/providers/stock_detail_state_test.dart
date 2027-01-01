import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/dividend_summary.dart';
import 'package:daredevil/presentation/providers/stock_detail_state.dart';

void main() {
  final defaultDate = DateTime(2026, 2, 13);

  // ==========================================
  // StockPriceState
  // ==========================================

  group('StockPriceState', () {
    test('default values', () {
      const state = StockPriceState();
      expect(state.stock, isNull);
      expect(state.latestPrice, isNull);
      expect(state.priceHistory, isEmpty);
      expect(state.analysis, isNull);
    });

    test('priceChange returns null when latestPrice is null', () {
      const state = StockPriceState();
      expect(state.priceChange, isNull);
    });

    test('priceChange delegates to PriceCalculator', () {
      final yesterday = DailyPriceEntry(
        symbol: '2330',
        date: defaultDate.subtract(const Duration(days: 1)),
        close: 500.0,
        volume: 10000,
      );
      final today = DailyPriceEntry(
        symbol: '2330',
        date: defaultDate,
        close: 550.0,
        volume: 20000,
      );
      final state = StockPriceState(
        latestPrice: today,
        priceHistory: [yesterday, today],
      );
      // (550-500)/500 * 100 = 10.0
      expect(state.priceChange, closeTo(10.0, 0.01));
    });
  });

  // ==========================================
  // FundamentalsState
  // ==========================================

  group('FundamentalsState', () {
    test('default values', () {
      const state = FundamentalsState();
      expect(state.revenueHistory, isEmpty);
      expect(state.dividendSummary, isNull);
      expect(state.latestPER, isNull);
      expect(state.latestQuarterMetrics, isEmpty);
      expect(state.epsHistory, isEmpty);
      expect(state.latestQuarterDate, isNull);
      expect(state.roeQuarterDate, isNull);
    });
  });

  // ==========================================
  // ChipAnalysisState
  // ==========================================

  group('ChipAnalysisState', () {
    test('default values', () {
      const state = ChipAnalysisState();
      expect(state.institutionalHistory, isEmpty);
      expect(state.marginTradingHistory, isEmpty);
      expect(state.dayTradingHistory, isEmpty);
      expect(state.shareholdingHistory, isEmpty);
      expect(state.holdingDistribution, isEmpty);
      expect(state.recentInsiderHoldings, isEmpty);
      expect(state.insiderHistory, isEmpty);
      expect(state.chipStrength, isNull);
    });
  });

  // ==========================================
  // LoadingState
  // ==========================================

  group('LoadingState', () {
    test('default values — all false', () {
      const state = LoadingState();
      expect(state.isLoading, isFalse);
      expect(state.isLoadingFundamentals, isFalse);
      expect(state.isLoadingInsider, isFalse);
      expect(state.isLoadingChip, isFalse);
    });
  });

  // ==========================================
  // StockDetailState
  // ==========================================

  group('StockDetailState', () {
    test('default values', () {
      const state = StockDetailState();
      expect(state.isInWatchlist, isFalse);
      expect(state.error, isNull);
      expect(state.dataDate, isNull);
      expect(state.hasDataMismatch, isFalse);
      expect(state.reasons, isEmpty);
      expect(state.aiSummary, isNull);
    });

    // Convenience getters
    test('priceChange delegates to price sub-state', () {
      const state = StockDetailState();
      expect(state.priceChange, isNull);
    });

    test('stockName returns stock name', () {
      final stock = StockMasterEntry(
        symbol: '2330',
        name: '台積電',
        market: 'TWSE',
        isActive: true,
        updatedAt: defaultDate,
      );
      final state = const StockDetailState().copyWith(stock: stock);
      expect(state.stockName, '台積電');
    });

    test('stockName returns null when stock is null', () {
      const state = StockDetailState();
      expect(state.stockName, isNull);
    });

    test('stockMarket returns market', () {
      final stock = StockMasterEntry(
        symbol: '2330',
        name: '台積電',
        market: 'TWSE',
        isActive: true,
        updatedAt: defaultDate,
      );
      final state = const StockDetailState().copyWith(stock: stock);
      expect(state.stockMarket, 'TWSE');
    });

    test('stockIndustry returns industry', () {
      final stock = StockMasterEntry(
        symbol: '2330',
        name: '台積電',
        market: 'TWSE',
        isActive: true,
        updatedAt: defaultDate,
        industry: '半導體業',
      );
      final state = const StockDetailState().copyWith(stock: stock);
      expect(state.stockIndustry, '半導體業');
    });

    test('latestClose returns close price', () {
      final price = DailyPriceEntry(
        symbol: '2330',
        date: defaultDate,
        close: 600.0,
        volume: 50000,
      );
      final state = const StockDetailState().copyWith(latestPrice: price);
      expect(state.latestClose, 600.0);
    });

    test('levelScale：只傳它也會更新，沒傳沿用', () {
      final state = const StockDetailState().copyWith(levelScale: 8);

      expect(state.price.levelScale, 8);
      expect(state.copyWith(latestPrice: null).price.levelScale, 8);
    });

    test('latestClose returns null when no latestPrice', () {
      const state = StockDetailState();
      expect(state.latestClose, isNull);
    });

    // sentinel pattern
    test('copyWith clears error with null', () {
      final state = const StockDetailState().copyWith(error: 'Some error');
      final cleared = state.copyWith(error: null);
      expect(cleared.error, isNull);
    });

    test('copyWith preserves error when not passed (sentinel)', () {
      final state = const StockDetailState().copyWith(error: 'Existing error');
      final updated = state.copyWith(isInWatchlist: true);
      expect(updated.error, 'Existing error');
    });

    group('個股資料一輪載入的欄位', () {
      final loaded = const StockDetailState().copyWith(
        stock: StockMasterEntry(
          symbol: '2330',
          name: '台積電',
          market: 'TWSE',
          isActive: true,
          updatedAt: defaultDate,
        ),
        latestPrice: DailyPriceEntry(
          symbol: '2330',
          date: defaultDate,
          close: 600.0,
          volume: 50000,
        ),
        analysis: DailyAnalysisEntry(
          symbol: '2330',
          date: defaultDate,
          scoreShort: 50,
          scoreLong: 50,
          trendState: 'UP',
          reversalState: 'NONE',
          computedAt: defaultDate,
        ),
        dataDate: defaultDate,
        summaryDate: defaultDate,
      );

      List<Object?> fields(StockDetailState s) => [
        s.price.stock,
        s.price.latestPrice,
        s.price.analysis,
        s.dataDate,
        s.summaryDate,
      ];

      final clearOne = <String, StockDetailState Function()>{
        'stock': () => loaded.copyWith(stock: null),
        'latestPrice': () => loaded.copyWith(latestPrice: null),
        'analysis': () => loaded.copyWith(analysis: null),
        'dataDate': () => loaded.copyWith(dataDate: null),
        'summaryDate': () => loaded.copyWith(summaryDate: null),
      };

      for (final (i, MapEntry(key: name, value: clear))
          in clearOne.entries.indexed) {
        test('只傳 $name: null：清掉這一項，其餘四項沿用', () {
          final before = fields(loaded);
          expect(before, everyElement(isNotNull), reason: '前置：五項都有值');

          final after = fields(clear());

          expect(after[i], isNull);
          for (var j = 0; j < before.length; j++) {
            if (j != i) expect(after[j], same(before[j]), reason: '第 $j 項');
          }
        });
      }

      test('都沒傳：五項沿用', () {
        final updated = loaded.copyWith(isLoading: true, error: null);
        expect(fields(updated), fields(loaded));
      });
    });

    group('基本面一輪載入的欄位', () {
      final loaded = const StockDetailState().copyWith(
        dividendSummary: DividendSummary(
          displayEnd: DateTime(2026, 10, 2),
          parValueTen: true,
          current: const DividendYearRow(
            year: 2026,
            status: DividendYearStatus.notYet,
          ),
          pastYears: const [],
          average: null,
          trailingYield: const TrailingYieldBuilding(),
        ),
        latestPER: StockValuationEntry(
          symbol: '2330',
          date: DateTime(2026, 2, 13),
          per: 20,
          pbr: 5,
          dividendYield: 2,
        ),
        latestQuarterDate: DateTime(2025, 9, 30),
        roeQuarterDate: DateTime(2025, 6, 30),
      );

      List<Object?> fields(StockDetailState s) => [
        s.fundamentals.dividendSummary,
        s.fundamentals.latestPER,
        s.fundamentals.latestQuarterDate,
        s.fundamentals.roeQuarterDate,
      ];
      StockDetailState withFundamentals(FundamentalsState f) =>
          StockDetailState(fundamentals: f);

      final clearOne = <String, StockDetailState Function()>{
        'dividendSummary': () => loaded.copyWith(dividendSummary: null),
        'latestPER': () => loaded.copyWith(latestPER: null),
        'latestQuarterDate': () => loaded.copyWith(latestQuarterDate: null),
        'roeQuarterDate': () => loaded.copyWith(roeQuarterDate: null),
      };

      for (final (i, MapEntry(key: name, value: clear))
          in clearOne.entries.indexed) {
        test('只傳 $name: null：清掉這一項，其餘三項沿用', () {
          final before = fields(loaded);
          expect(before, everyElement(isNotNull), reason: '前置：四項都有值');

          final after = fields(clear());

          expect(after[i], isNull);
          for (var j = 0; j < before.length; j++) {
            if (j != i) expect(after[j], same(before[j]), reason: '第 $j 項');
          }
        });
      }

      test('只傳別的基本面欄位或都沒傳：四項沿用', () {
        expect(fields(loaded.copyWith(revenueHistory: [])), fields(loaded));
        expect(fields(loaded.copyWith(isLoading: true)), fields(loaded));
      });

      test('基本面子狀態自己的 copyWith 也是：沒傳沿用，傳 null 清掉', () {
        final f = loaded.fundamentals;
        expect(
          fields(withFundamentals(f.copyWith(revenueHistory: []))),
          fields(loaded),
        );
        expect(
          fields(
            withFundamentals(
              f.copyWith(
                dividendSummary: null,
                latestPER: null,
                latestQuarterDate: null,
                roeQuarterDate: null,
              ),
            ),
          ),
          everyElement(isNull),
        );
      });
    });

    // copyWith — sub-state skipping optimization
    test('copyWith skips price rebuild when no price fields changed', () {
      final stock = StockMasterEntry(
        symbol: '2330',
        name: '台積電',
        market: 'TWSE',
        isActive: true,
        updatedAt: defaultDate,
      );
      final state = const StockDetailState().copyWith(stock: stock);
      // Update only a direct field — price sub-state should be same reference
      final updated = state.copyWith(isInWatchlist: true);
      expect(identical(state.price, updated.price), isTrue);
    });

    test(
      'copyWith skips fundamentals rebuild when no fundamentals fields changed',
      () {
        final state = const StockDetailState().copyWith(
          latestQuarterMetrics: {'ROE': 25.0},
        );
        final updated = state.copyWith(isInWatchlist: true);
        expect(identical(state.fundamentals, updated.fundamentals), isTrue);
      },
    );

    test('copyWith 只帶損益表季別也會更新基本面狀態', () {
      final state = const StockDetailState().copyWith(
        latestQuarterDate: DateTime(2026, 9, 30),
      );
      expect(state.fundamentals.latestQuarterDate, DateTime(2026, 9, 30));
    });

    test('copyWith 只帶 ROE 季別也會更新基本面狀態', () {
      final state = const StockDetailState().copyWith(
        roeQuarterDate: DateTime(2026, 6, 30),
      );
      expect(state.fundamentals.roeQuarterDate, DateTime(2026, 6, 30));
    });

    group('董監持股兩份各自更新', () {
      InsiderHoldingEntry holding(int month) => InsiderHoldingEntry(
        symbol: '2330',
        dataYear: 2025,
        dataMonth: month,
        date: DateTime(2025, month, 15),
      );

      test('只帶籌碼分頁那份：更新它，董監分頁那份沿用', () {
        final state = const StockDetailState()
            .copyWith(insiderHistory: [holding(1), holding(2)])
            .copyWith(recentInsiderHoldings: [holding(3)]);
        expect(state.chip.recentInsiderHoldings.map((e) => e.dataMonth), [3]);
        expect(state.chip.insiderHistory.map((e) => e.dataMonth), [1, 2]);
      });

      test('只帶董監分頁那份：更新它，籌碼分頁那份沿用', () {
        final state = const StockDetailState()
            .copyWith(recentInsiderHoldings: [holding(3)])
            .copyWith(insiderHistory: [holding(1), holding(2)]);
        expect(state.chip.insiderHistory.map((e) => e.dataMonth), [1, 2]);
        expect(state.chip.recentInsiderHoldings.map((e) => e.dataMonth), [3]);
      });
    });

    test('copyWith skips chip rebuild when no chip fields changed', () {
      final state = const StockDetailState().copyWith(institutionalHistory: []);
      final updated = state.copyWith(isInWatchlist: true);
      expect(identical(state.chip, updated.chip), isTrue);
    });

    test('copyWith skips loading rebuild when no loading fields changed', () {
      final state = const StockDetailState().copyWith(isLoading: true);
      final updated = state.copyWith(isInWatchlist: true);
      expect(identical(state.loading, updated.loading), isTrue);
    });

    // Combined update across multiple sub-states
    test('copyWith updates multiple sub-states at once', () {
      final stock = StockMasterEntry(
        symbol: '2330',
        name: '台積電',
        market: 'TWSE',
        isActive: true,
        updatedAt: defaultDate,
      );
      final state = const StockDetailState().copyWith(
        stock: stock,
        latestQuarterMetrics: {'ROE': 25.0},
        institutionalHistory: [],
        isLoading: true,
        isInWatchlist: true,
        error: 'test',
      );
      expect(state.price.stock?.symbol, '2330');
      expect(state.fundamentals.latestQuarterMetrics['ROE'], 25.0);
      expect(state.chip.institutionalHistory, isEmpty);
      expect(state.loading.isLoading, isTrue);
      expect(state.isInWatchlist, isTrue);
      expect(state.error, 'test');
    });
  });
}
