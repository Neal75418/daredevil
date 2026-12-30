import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/screens/comparison/widgets/price_overlay_chart.dart';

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

  List<DailyPriceEntry> createPriceHistory(
    String symbol, {
    int days = 30,
    double startPrice = 100,
  }) {
    return List.generate(
      days,
      (i) => DailyPriceEntry(
        symbol: symbol,
        date: defaultDate.subtract(Duration(days: days - i)),
        open: startPrice + i * 0.5,
        high: startPrice + i * 0.5 + 2,
        low: startPrice + i * 0.5 - 2,
        close: startPrice + i * 0.5,
        volume: 50000,
      ),
    );
  }

  /// 收盤價依序是 [values] 的走勢；null 是那天沒有成交
  List<DailyPriceEntry> closes(String symbol, List<double?> values) => [
    for (var i = 0; i < values.length; i++)
      DailyPriceEntry(
        symbol: symbol,
        date: defaultDate.subtract(Duration(days: values.length - i)),
        close: values[i],
        volume: 50000,
      ),
  ];

  Future<void> pumpChart(
    WidgetTester tester,
    Map<String, List<double?>> closesBySymbol,
  ) async {
    widenViewport(tester);
    await tester.pumpWidget(
      buildTestApp(
        PriceOverlayChart(
          symbols: closesBySymbol.keys.toList(),
          priceHistoriesMap: {
            for (final MapEntry(key: symbol, value: values)
                in closesBySymbol.entries)
              symbol: closes(symbol, values),
          },
          stocksMap: const {},
        ),
      ),
    );
  }

  group('PriceOverlayChart', () {
    testWidgets('returns SizedBox.shrink when no price data', (tester) async {
      widenViewport(tester);

      await tester.pumpWidget(
        buildTestApp(
          const PriceOverlayChart(
            symbols: ['2330'],
            priceHistoriesMap: {},
            stocksMap: {},
          ),
        ),
      );

      expect(find.byType(SizedBox), findsOneWidget);
    });

    testWidgets('renders chart with price histories', (tester) async {
      widenViewport(tester);

      final histories = {
        '2330': createPriceHistory('2330', startPrice: 580),
        '2317': createPriceHistory('2317', startPrice: 95),
      };

      final stocks = {
        '2330': StockMasterEntry(
          symbol: '2330',
          name: '台積電',
          market: 'TWSE',
          isActive: true,
          updatedAt: defaultDate,
        ),
        '2317': StockMasterEntry(
          symbol: '2317',
          name: '鴻海',
          market: 'TWSE',
          isActive: true,
          updatedAt: defaultDate,
        ),
      };

      await tester.pumpWidget(
        buildTestApp(
          PriceOverlayChart(
            symbols: const ['2330', '2317'],
            priceHistoriesMap: histories,
            stocksMap: stocks,
          ),
        ),
      );

      // Chart title
      expect(find.textContaining('comparison.chartTitle'), findsOneWidget);
      // Legend should show stock names
      expect(find.textContaining('台積電'), findsOneWidget);
      expect(find.textContaining('鴻海'), findsOneWidget);
    });

    testWidgets('shows percentage labels on Y axis', (tester) async {
      widenViewport(tester);

      final histories = {'2330': createPriceHistory('2330')};

      await tester.pumpWidget(
        buildTestApp(
          PriceOverlayChart(
            symbols: const ['2330'],
            priceHistoriesMap: histories,
            stocksMap: const {},
          ),
        ),
      );

      // Should show percentage format on axis
      expect(find.textContaining('%'), findsAtLeastNWidgets(1));
    });

    testWidgets('renders in dark mode', (tester) async {
      widenViewport(tester);

      final histories = {'2330': createPriceHistory('2330')};

      await tester.pumpWidget(
        buildTestApp(
          PriceOverlayChart(
            symbols: const ['2330'],
            priceHistoriesMap: histories,
            stocksMap: const {},
          ),
          brightness: Brightness.dark,
        ),
      );

      expect(find.textContaining('comparison.chartTitle'), findsOneWidget);
    });
  });

  group('y 軸刻度', () {
    /// 畫面上的刻度，由上到下
    List<({int value, Rect rect})> labels(WidgetTester tester) {
      final found = [
        for (final element in find.textContaining('%').evaluate())
          (
            value: int.parse(
              (element.widget as Text).data!.replaceAll('%', ''),
            ),
            rect: tester.getRect(find.byWidget(element.widget)),
          ),
      ];
      return found..sort((a, b) => a.rect.top.compareTo(b.rect.top));
    }

    void expectNoOverlap(List<({int value, Rect rect})> labels) {
      for (var i = 1; i < labels.length; i++) {
        expect(
          labels[i].rect.top,
          greaterThanOrEqualTo(labels[i - 1].rect.bottom),
          reason: '${labels[i - 1].value}% 與 ${labels[i].value}% 疊在一起',
        );
      }
    }

    testWidgets('最低、最高點不在刻度上：不多出跟旁邊疊在一起的刻度', (tester) async {
      // 相對第一天 +13%、−52%
      await pumpChart(tester, {
        '2330': [100, 113, 48],
      });

      final shown = labels(tester);
      expect(shown.map((l) => l.value), [20, 0, -20, -40, -60]);
      expectNoOverlap(shown);
    });

    testWidgets('最低點只比刻度低一點：範圍照樣往下取一格，不把它切掉', (tester) async {
      // 相對第一天 +13%、−42%
      await pumpChart(tester, {
        '2330': [100, 113, 58],
      });

      final data = tester.widget<LineChart>(find.byType(LineChart)).data;
      expect(data.minY, -60);
      expect(labels(tester).map((l) => l.value), [20, 0, -20, -40, -60]);
    });

    testWidgets('刻度跟格線同一個間距，範圍包住全部的點', (tester) async {
      await pumpChart(tester, {
        '2330': [100, 104.9, 98.5],
        '2317': [50, 51, 49.6],
      });

      final data = tester.widget<LineChart>(find.byType(LineChart)).data;
      expect(data.gridData.horizontalInterval, 2);
      expect(data.titlesData.leftTitles.sideTitles.interval, 2);
      expect(data.minY, -2);
      expect(data.maxY, 6);
      expect(labels(tester).map((l) => l.value), [6, 4, 2, 0, -2]);
    });

    testWidgets('漲了好幾倍：間距跟著拉大，格線也是', (tester) async {
      // +400%
      await pumpChart(tester, {
        '2330': [100, 250, 500],
      });

      final data = tester.widget<LineChart>(find.byType(LineChart)).data;
      expect(data.gridData.horizontalInterval, 100);
      final shown = labels(tester);
      expect(shown.map((l) => l.value), [400, 300, 200, 100, 0]);
      expectNoOverlap(shown);
    });

    testWidgets('剛好六格時不再放大間距', (tester) async {
      // +14%、−14%
      await pumpChart(tester, {
        '2330': [100, 114, 86],
      });

      expect(labels(tester).map((l) => l.value), [15, 10, 5, 0, -5, -10, -15]);
    });

    testWidgets('最高點剛好落在刻度上：上面不多留一格', (tester) async {
      // +10%，浮點算出來是 10.000000000000009
      await pumpChart(tester, {
        '2330': [100, 110],
      });

      expect(labels(tester).map((l) => l.value), [10, 8, 6, 4, 2, 0]);
    });

    testWidgets('最低點剛好落在刻度上：下面不多留一格', (tester) async {
      // −30%，浮點算出來是 −30.000000000000004
      await pumpChart(tester, {
        '2330': [100, 70],
      });

      expect(labels(tester).map((l) => l.value), [
        0,
        -5,
        -10,
        -15,
        -20,
        -25,
        -30,
      ]);
    });

    testWidgets('每一天都跟第一天同價：照樣畫得出來', (tester) async {
      await pumpChart(tester, {
        '2330': [100, 100, 100],
      });

      expect(tester.takeException(), isNull);
      expect(labels(tester).map((l) => l.value), [1, 0, -1]);
    });
  });

  group('滑鼠提示', () {
    /// 圖表本體（不含刻度文字）。fl_chart 沒有公開這個類別
    final plot = find.byWidgetPredicate(
      (widget) => widget.runtimeType.toString() == 'LineChartLeaf',
    );

    /// 把滑鼠停在圖表正中間（三天的走勢就是第二天）
    Future<void> hoverMiddle(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await tester.pump();
      await mouse.moveTo(tester.getCenter(plot));
      await tester.pumpAndSettle();
    }

    /// 正在顯示的提示，由上到下。提示畫在 canvas 上、找不到文字，所以拿 fl_chart
    /// 正在顯示的點，問它畫的時候問的同一個函式
    List<({String text, Color? color})> tooltips(WidgetTester tester) {
      final data =
          (tester.widget<LeafRenderObjectWidget>(plot) as dynamic).data
              as LineChartData;
      return [
        for (final shown in data.showingTooltipIndicators)
          for (final item
              in data.lineTouchData.touchTooltipData.getTooltipItems(
                shown.showingSpots,
              ))
            (text: item!.text, color: item.textStyle.color),
      ];
    }

    testWidgets('有幾檔沒有線：其他檔的提示照樣標自己的代號與顏色', (tester) async {
      await pumpChart(tester, {
        '1101': [], // 沒有價格
        '2330': [100, 110, 120],
        '2412': [null, 100, 101], // 第一天沒有成交
        '2317': [100, 95, 90],
      });
      await hoverMiddle(tester);

      final palette = DesignTokens.chartPaletteFor(ThemeData.light());
      expect(tooltips(tester), [
        (text: '2330: 10.0%', color: palette[1]),
        (text: '2317: -5.0%', color: palette[3]),
      ]);
    });

    testWidgets('提示還在時移除前面那檔：不把它的漲跌幅標成別檔的', (tester) async {
      await pumpChart(tester, {
        '2330': [100, 110, 120],
        '2317': [100, 95, 90],
      });
      await hoverMiddle(tester);
      expect(tooltips(tester).map((t) => t.text), [
        '2330: 10.0%',
        '2317: -5.0%',
      ]);

      await pumpChart(tester, {
        '2317': [100, 95, 90],
      });
      await tester.pumpAndSettle();

      expect(tooltips(tester).map((t) => t.text), ['2317: -5.0%']);
    });

    testWidgets('提示還在時前面那檔的價格才到：清單沒變，名字照樣對得上', (tester) async {
      await pumpChart(tester, {
        '2330': [],
        '2317': [100, 95, 90],
      });
      await hoverMiddle(tester);
      expect(tooltips(tester).map((t) => t.text), ['2317: -5.0%']);

      await pumpChart(tester, {
        '2330': [100, 110, 120],
        '2317': [100, 95, 90],
      });
      await tester.pumpAndSettle();

      expect(tooltips(tester).map((t) => t.text), [
        '2330: 10.0%',
        '2317: -5.0%',
      ]);
    });

    testWidgets('提示還在時移除前面沒有線的那檔：顏色跟著圖上的線換', (tester) async {
      await pumpChart(tester, {
        '1101': [],
        '2330': [100, 110, 120],
        '2317': [100, 95, 90],
      });
      await hoverMiddle(tester);

      await pumpChart(tester, {
        '2330': [100, 110, 120],
        '2317': [100, 95, 90],
      });
      await tester.pumpAndSettle();

      final palette = DesignTokens.chartPaletteFor(ThemeData.light());
      expect(tooltips(tester), [
        (text: '2330: 10.0%', color: palette[0]),
        (text: '2317: -5.0%', color: palette[1]),
      ]);
    });
  });
}
