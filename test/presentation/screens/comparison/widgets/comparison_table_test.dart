import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/rule_enums.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/presentation/providers/comparison_provider.dart';
import 'package:daredevil/presentation/screens/comparison/widgets/comparison_table.dart';

import '../../../../helpers/provider_test_helpers.dart';
import '../../../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  void widenViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(5000, 8000);
    addTearDown(() => tester.view.resetPhysicalSize());
  }

  Widget scrollable(Widget child) {
    return SingleChildScrollView(child: child);
  }

  final defaultDate = DateTime(2026, 2, 13);

  DailyPriceEntry createPrice(String symbol, double close, {DateTime? date}) {
    final d = date ?? defaultDate;
    return DailyPriceEntry(
      symbol: symbol,
      date: d,
      open: close * 0.99,
      high: close * 1.02,
      low: close * 0.98,
      close: close,
      volume: 50000,
    );
  }

  DailyAnalysisEntry createAnalysis(
    String symbol, {
    double score = 75.0,
    TrendState trend = TrendState.up,
    ReversalState reversal = ReversalState.none,
  }) {
    return DailyAnalysisEntry(
      symbol: symbol,
      date: defaultDate,
      scoreShort: score,
      scoreLong: score,
      trendState: trend.code,
      reversalState: reversal.code,
      computedAt: defaultDate,
    );
  }

  StockValuationEntry createValuation(
    String symbol, {
    double? per,
    double? pbr,
    double? dividendYield,
  }) {
    return StockValuationEntry(
      symbol: symbol,
      date: defaultDate,
      per: per,
      pbr: pbr,
      dividendYield: dividendYield,
    );
  }

  ComparisonState createTwoStockState({
    double score1 = 80,
    double score2 = 60,
  }) {
    return ComparisonState(
      symbols: const ['2330', '2317'],
      analysesMap: {
        '2330': createAnalysis('2330', score: score1),
        '2317': createAnalysis('2317', score: score2),
      },
      latestPricesMap: {
        '2330': createPrice('2330', 600),
        '2317': createPrice('2317', 100),
      },
      priceHistoriesMap: {
        '2330': [
          createPrice(
            '2330',
            580,
            date: defaultDate.subtract(const Duration(days: 1)),
          ),
          createPrice('2330', 600),
        ],
        '2317': [
          createPrice(
            '2317',
            105,
            date: defaultDate.subtract(const Duration(days: 1)),
          ),
          createPrice('2317', 100),
        ],
      },
      valuationsMap: {
        '2330': createValuation(
          '2330',
          per: 15.0,
          pbr: 3.0,
          dividendYield: 2.5,
        ),
        '2317': createValuation(
          '2317',
          per: 10.0,
          pbr: 1.5,
          dividendYield: 4.0,
        ),
      },
      summariesMap: {
        '2330': const StockSummary(
          overallLines: ['Bullish'],
          sentiment: SummarySentiment.bullish,
        ),
        '2317': const StockSummary(
          overallLines: ['Neutral'],
          sentiment: SummarySentiment.neutral,
        ),
      },
    );
  }

  group('ComparisonTable', () {
    testWidgets('returns SizedBox.shrink when less than 2 symbols', (
      tester,
    ) async {
      widenViewport(tester);
      const state = ComparisonState(symbols: ['2330']);

      await tester.pumpWidget(
        buildTestApp(const ComparisonTable(state: state)),
      );

      expect(find.byType(SizedBox), findsOneWidget);
      expect(find.byIcon(Icons.emoji_events), findsNothing);
    });

    testWidgets('renders 6 section headers with valid comparison state', (
      tester,
    ) async {
      widenViewport(tester);
      final state = createTwoStockState();

      await tester.pumpWidget(
        buildTestApp(scrollable(ComparisonTable(state: state))),
      );

      // 6 section icons
      expect(find.byIcon(Icons.trending_up), findsAtLeastNWidgets(1));
      expect(find.byIcon(Icons.candlestick_chart), findsOneWidget);
      expect(find.byIcon(Icons.account_balance), findsOneWidget);
      expect(find.byIcon(Icons.bar_chart), findsOneWidget);
      expect(find.byIcon(Icons.groups), findsOneWidget);
      expect(find.byIcon(Icons.rule), findsOneWidget);
      expect(find.byIcon(Icons.auto_awesome), findsNothing);
    });

    testWidgets('displays verdict banner with trophy icon', (tester) async {
      widenViewport(tester);
      final state = createTwoStockState();

      await tester.pumpWidget(
        buildTestApp(scrollable(ComparisonTable(state: state))),
      );

      expect(find.byIcon(Icons.emoji_events), findsOneWidget);
    });

    testWidgets('shows score values in metric rows', (tester) async {
      widenViewport(tester);
      final state = createTwoStockState(score1: 85, score2: 45);

      await tester.pumpWidget(
        buildTestApp(scrollable(ComparisonTable(state: state))),
      );

      expect(find.text('85'), findsOneWidget);
      expect(find.text('45'), findsOneWidget);
    });

    testWidgets('shows valuation metrics', (tester) async {
      widenViewport(tester);
      final state = createTwoStockState();

      await tester.pumpWidget(
        buildTestApp(scrollable(ComparisonTable(state: state))),
      );

      expect(find.text('15.0'), findsOneWidget);
      expect(find.text('10.0'), findsOneWidget);
      expect(find.text('2.5%'), findsOneWidget);
      expect(find.text('4.0%'), findsOneWidget);
    });

    testWidgets('收盤寫兩位小數', (tester) async {
      widenViewport(tester);
      final state = ComparisonState(
        symbols: const ['2330', '2317'],
        latestPricesMap: {
          '2330': createPrice('2330', 23.45),
          '2317': createPrice('2317', 1080),
        },
      );

      await tester.pumpWidget(
        buildTestApp(scrollable(ComparisonTable(state: state))),
      );

      expect(find.text('23.45'), findsOneWidget);
      expect(find.text('1080.00'), findsOneWidget);
      expect(
        tester.getRect(find.text('23.45')).height,
        moreOrLessEquals(tester.getSize(find.text('23.45')).height),
        reason: '放得下時是原本的大小，不放大',
      );
      expect(
        find.byType(FittedBox),
        findsNWidgets(6),
        reason: '只有收盤、趨勢、反轉三列會縮；英文的情緒標籤靠空白折行',
      );
    });

    testWidgets('手機寬度比較 4 檔：收盤放不下時縮小，不從數字中間折行', (tester) async {
      tester.view.physicalSize = const Size(360, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const symbols = ['1', '2', '3', '4'];
      final state = ComparisonState(
        symbols: symbols,
        latestPricesMap: {
          for (final s in symbols) s: createPrice(s, 1080.0 + int.parse(s)),
        },
      );

      await tester.pumpWidget(
        buildProviderTestApp(
          scrollable(ComparisonTable(state: state)),
          zhTranslations: true,
        ),
      );
      await tester.pumpAndSettle();

      final oneLine = tester.getSize(find.text('-').first).height;
      final prices = [for (final s in symbols) find.text('108$s.00')];
      for (final price in prices) {
        expect(tester.getSize(price).height, oneLine);
      }
      for (var i = 1; i < prices.length; i++) {
        expect(
          tester.getRect(prices[i - 1]).right,
          lessThanOrEqualTo(tester.getRect(prices[i]).left),
          reason: '不壓到隔壁那一檔',
        );
      }
    });

    // 三種趨勢、三種反轉各出現一次；最後一檔還沒有分析
    final trends = ComparisonState(
      symbols: const ['1', '2', '3', '4'],
      analysesMap: {
        '1': createAnalysis('1', reversal: ReversalState.weakToStrong),
        '2': createAnalysis(
          '2',
          trend: TrendState.down,
          reversal: ReversalState.strongToWeak,
        ),
        '3': createAnalysis('3', trend: TrendState.range),
      },
    );

    /// [label] 那一列各檔的文字
    List<String?> valuesOf(WidgetTester tester, String label) {
      final row = find.ancestor(
        of: find.text(label),
        matching: find.byType(Row),
      );
      return [
        for (final t in tester.widgetList<Text>(
          find.descendant(of: row.first, matching: find.byType(Text)),
        ))
          t.data,
      ].skip(1).toList();
    }

    testWidgets('趨勢與反轉寫成文字；沒有反轉寫「無」，還沒有分析才是「-」', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildProviderTestApp(
          scrollable(ComparisonTable(state: trends)),
          zhTranslations: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(valuesOf(tester, '趨勢'), ['上升', '下降', '盤整', '-']);
      expect(valuesOf(tester, '反轉狀態'), ['弱轉強', '強轉弱', '無', '-']);
    });

    testWidgets('手機寬度比較 4 檔的英文：趨勢與反轉縮小，不從單字中間折行', (tester) async {
      tester.view.physicalSize = const Size(360, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        buildProviderTestApp(
          scrollable(ComparisonTable(state: trends)),
          enTranslations: true,
        ),
      );
      await tester.pumpAndSettle();

      final oneLine = tester.getSize(find.text('-').first).height;
      for (final (label, values) in [
        ('Trend', ['Up', 'Down', 'Sideways', '-']),
        ('Reversal', ['Bullish', 'Bearish', 'None', '-']),
      ]) {
        expect(valuesOf(tester, label), values);
        for (final text in values.take(3)) {
          expect(tester.getSize(find.text(text)).height, oneLine, reason: text);
        }
      }
    });

    testWidgets('renders in dark mode', (tester) async {
      widenViewport(tester);
      final state = createTwoStockState();

      await tester.pumpWidget(
        buildTestApp(
          scrollable(ComparisonTable(state: state)),
          brightness: Brightness.dark,
        ),
      );

      expect(find.byIcon(Icons.emoji_events), findsOneWidget);
    });

    testWidgets('平盤（0%）漲跌幅顯示 0.0%，不帶 + 號', (tester) async {
      widenViewport(tester);
      // 兩檔皆前收==今收 → 當日漲跌幅為 0%
      final state = ComparisonState(
        symbols: const ['2330', '2317'],
        analysesMap: {
          '2330': createAnalysis('2330'),
          '2317': createAnalysis('2317'),
        },
        latestPricesMap: {
          '2330': createPrice('2330', 600),
          '2317': createPrice('2317', 100),
        },
        priceHistoriesMap: {
          '2330': [
            createPrice(
              '2330',
              600,
              date: defaultDate.subtract(const Duration(days: 1)),
            ),
            createPrice('2330', 600),
          ],
          '2317': [
            createPrice(
              '2317',
              100,
              date: defaultDate.subtract(const Duration(days: 1)),
            ),
            createPrice('2317', 100),
          ],
        },
      );

      await tester.pumpWidget(
        buildTestApp(scrollable(ComparisonTable(state: state))),
      );

      expect(find.text('+0.0%'), findsNothing, reason: '平盤不得帶 +');
      expect(find.text('0.0%'), findsWidgets);
    });

    DailyPriceEntry row(String symbol, int day, double close) =>
        DailyPriceEntry(
          symbol: symbol,
          date: defaultDate.add(Duration(days: day)),
          close: close,
        );

    testWidgets('近1月、近3月報酬：停牌過的那檔跟別檔算同一段期間', (tester) async {
      widenViewport(tester);
      final state = ComparisonState(
        symbols: const ['2330', '1101'],
        priceHistoriesMap: {
          // 65 個交易日；1101 停牌 18 天，停牌前更早曾經是 50、再早是 20
          '2330': [for (var i = 0; i < 65; i++) row('2330', i, 600)],
          '1101': [
            for (var i = 0; i < 5; i++) row('1101', i, 20),
            for (var i = 5; i < 42; i++) row('1101', i, 50),
            for (var i = 42; i < 45; i++) row('1101', i, 100),
            row('1101', 63, 105),
            row('1101', 64, 110),
          ],
        },
      );

      await tester.pumpWidget(
        buildTestApp(scrollable(ComparisonTable(state: state))),
      );

      expect(find.text('+10.0%'), findsOneWidget, reason: '近1月');
      expect(find.text('+120.0%'), findsOneWidget, reason: '近3月');
    });

    testWidgets('剛上市不滿期間的：近1月、近3月寫「-」，不跟別檔比誰最好', (tester) async {
      widenViewport(tester);
      final state = ComparisonState(
        symbols: const ['7867', '2330', '6599'],
        priceHistoriesMap: {
          // 上市 30 天、每天 +1；2330 有 65 天、從頭到尾只漲 6.4%；6599 上市 3 天
          '7867': [for (var i = 35; i < 65; i++) row('7867', i, 65.0 + i)],
          '2330': [for (var i = 0; i < 65; i++) row('2330', i, 1000.0 + i)],
          '6599': [for (var i = 62; i < 65; i++) row('6599', i, 2.0 * i)],
        },
      );

      await tester.pumpWidget(
        buildProviderTestApp(
          scrollable(ComparisonTable(state: state)),
          zhTranslations: true,
        ),
      );
      await tester.pumpAndSettle();

      /// [label] 那一列標成最好（粗體）的是第幾檔
      int bestOf(String label) {
        final row = find.ancestor(
          of: find.text(label),
          matching: find.byType(Row),
        );
        return [
          for (final t in tester.widgetList<Text>(
            find.descendant(of: row.first, matching: find.byType(Text)),
          ))
            t.style?.fontWeight,
        ].skip(1).toList().indexOf(FontWeight.w700);
      }

      expect(valuesOf(tester, '近1月報酬'), ['+17.3%', '+1.8%', '-']);
      expect(bestOf('近1月報酬'), 0);
      expect(valuesOf(tester, '近3月報酬'), ['-', '+5.9%', '-']);
      expect(bestOf('近3月報酬'), 1);
    });

    testWidgets('漲跌幅跟其他頁同一種算法：除權息用平盤價、前一天沒有成交也算得出來', (tester) async {
      widenViewport(tester);
      List<DailyPriceEntry> history(
        String symbol, {
        required double? previousClose,
        required double close,
        required double priceChange,
      }) => [
        DailyPriceEntry(
          symbol: symbol,
          date: defaultDate.subtract(const Duration(days: 1)),
          close: previousClose,
        ),
        DailyPriceEntry(
          symbol: symbol,
          date: defaultDate,
          close: close,
          priceChange: priceChange,
        ),
      ];
      final histories = {
        // 除息 5 元：平盤價 95，今天收 96 是漲 1 元，不是比前一天的 100 跌 4%
        '2330': history('2330', previousClose: 100, close: 96, priceChange: 1),
        // 前一天沒有成交，平盤價 50
        '1101': history('1101', previousClose: null, close: 52, priceChange: 2),
      };
      final state = ComparisonState(
        symbols: const ['2330', '1101'],
        latestPricesMap: {
          for (final MapEntry(key: symbol, value: rows) in histories.entries)
            symbol: rows.last,
        },
        priceHistoriesMap: histories,
      );

      await tester.pumpWidget(
        buildTestApp(scrollable(ComparisonTable(state: state))),
      );

      expect(find.text('+1.1%'), findsOneWidget);
      expect(find.text('+4.0%'), findsOneWidget);
    });
  });
}
