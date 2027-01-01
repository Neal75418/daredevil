import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/presentation/providers/comparison_provider.dart';
import 'package:daredevil/presentation/screens/comparison/widgets/radar_comparison_chart.dart';

import '../../../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  void widenViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(5000, 4000);
    addTearDown(() => tester.view.resetPhysicalSize());
  }

  final defaultDate = DateTime(2026, 2, 13);

  ComparisonState createState({int symbolCount = 2}) {
    final symbols = ['2330', '2317', '2454', '2412'].take(symbolCount).toList();
    final analysesMap = <String, DailyAnalysisEntry>{};
    final summariesMap = <String, StockSummary>{};

    for (final s in symbols) {
      analysesMap[s] = DailyAnalysisEntry(
        symbol: s,
        date: defaultDate,
        scoreShort: 70.0,
        scoreLong: 70.0,
        trendState: 'BULLISH',
        reversalState: '',
        computedAt: defaultDate,
      );
      summariesMap[s] = const StockSummary(
        overallLines: ['Test'],
        sentiment: SummarySentiment.bullish,
      );
    }

    return ComparisonState(
      symbols: symbols,
      analysesMap: analysesMap,
      summariesMap: summariesMap,
    );
  }

  group('RadarComparisonChart', () {
    testWidgets('returns SizedBox.shrink when less than 2 symbols', (
      tester,
    ) async {
      widenViewport(tester);
      final state = createState(symbolCount: 1);

      await tester.pumpWidget(buildTestApp(RadarComparisonChart(state: state)));

      expect(find.byType(SizedBox), findsOneWidget);
    });

    testWidgets('renders radar chart with 2 stocks', (tester) async {
      widenViewport(tester);
      final state = createState(symbolCount: 2);

      await tester.pumpWidget(buildTestApp(RadarComparisonChart(state: state)));

      // Should show the radar title
      expect(find.textContaining('comparison.radarTitle'), findsOneWidget);
    });

    testWidgets('renders with 4 stocks', (tester) async {
      widenViewport(tester);
      final state = createState(symbolCount: 4);

      await tester.pumpWidget(buildTestApp(RadarComparisonChart(state: state)));

      expect(find.textContaining('comparison.radarTitle'), findsOneWidget);
    });

    testWidgets('renders in dark mode', (tester) async {
      widenViewport(tester);
      final state = createState();

      await tester.pumpWidget(
        buildTestApp(
          RadarComparisonChart(state: state),
          brightness: Brightness.dark,
        ),
      );

      expect(find.textContaining('comparison.radarTitle'), findsOneWidget);
    });

    testWidgets('價格表現：停牌過的那檔跟別檔算同一段期間', (tester) async {
      widenViewport(tester);
      DailyPriceEntry row(String symbol, int day, double close) =>
          DailyPriceEntry(
            symbol: symbol,
            date: defaultDate.add(Duration(days: day)),
            close: close,
          );
      final state = ComparisonState(
        symbols: const ['2330', '1101'],
        priceHistoriesMap: {
          // 25 個交易日；1101 停牌 18 天，停牌前更早曾經是 50
          '2330': [for (var i = 0; i < 25; i++) row('2330', i, 600)],
          '1101': [
            row('1101', 0, 50),
            for (var i = 1; i < 5; i++) row('1101', i, 100),
            row('1101', 23, 105),
            row('1101', 24, 110),
          ],
        },
      );

      await tester.pumpWidget(buildTestApp(RadarComparisonChart(state: state)));

      final chart = tester.widget<RadarChart>(find.byType(RadarChart));
      // +10%：(10 + 30) / 60
      expect(
        chart.data.dataSets[1].dataEntries[1].value,
        closeTo(66.667, 0.001),
      );
    });

    testWidgets('價格表現：最後一天沒有成交照最後一個收盤價算，不當成跌 100%', (tester) async {
      widenViewport(tester);
      List<DailyPriceEntry> closes(String symbol, List<double?> values) => [
        for (final (i, close) in values.indexed)
          DailyPriceEntry(
            symbol: symbol,
            date: defaultDate.subtract(Duration(days: values.length - i)),
            close: close,
          ),
      ];
      final state = ComparisonState(
        symbols: const ['2330', '1101', '2317'],
        priceHistoriesMap: {
          '2330': closes('2330', [for (var i = 0; i < 19; i++) 100, 112]),
          '1101': closes('1101', [for (var i = 0; i < 18; i++) 100, 112, null]),
          '2317': closes('2317', [for (var i = 0; i < 20; i++) null]),
        },
      );

      await tester.pumpWidget(buildTestApp(RadarComparisonChart(state: state)));

      final chart = tester.widget<RadarChart>(find.byType(RadarChart));
      // -30%～+30% 對應 0～100：+12% 是 70；沒有收盤價可算的放中間
      expect(chart.data.dataSets.map((set) => set.dataEntries[1].value), [
        closeTo(70, 1e-6),
        closeTo(70, 1e-6),
        50,
      ]);
    });

    testWidgets('價格表現：剛上市不滿一個月的放中間，不拿上市至今的漲跌來比', (tester) async {
      widenViewport(tester);
      List<DailyPriceEntry> closes(String symbol, List<double> values) => [
        for (final (i, close) in values.indexed)
          DailyPriceEntry(
            symbol: symbol,
            date: defaultDate.subtract(Duration(days: values.length - i)),
            close: close,
          ),
      ];
      final state = ComparisonState(
        symbols: const ['2330', '6599'],
        priceHistoriesMap: {
          '2330': closes('2330', [for (var i = 0; i < 19; i++) 100, 112]),
          '6599': closes('6599', [100, 130]),
        },
      );

      await tester.pumpWidget(buildTestApp(RadarComparisonChart(state: state)));

      final chart = tester.widget<RadarChart>(find.byType(RadarChart));
      expect(chart.data.dataSets.map((set) => set.dataEntries[1].value), [
        closeTo(70, 1e-6),
        50,
      ]);
    });
  });
}
