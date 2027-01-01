import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/screens/comparison/utils/comparison_calculator.dart';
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

  /// 收盤價依序是 [values] 的走勢，最後一筆都是同一天，所以比較短的比較晚開始。
  /// null 是那天沒有成交；[missingRows] 是連那天的資料都沒有的位置（停牌）
  List<DailyPriceEntry> closes(
    String symbol,
    List<double?> values, {
    Set<int> missingRows = const {},
  }) => [
    for (var i = 0; i < values.length; i++)
      if (!missingRows.contains(i))
        DailyPriceEntry(
          symbol: symbol,
          date: defaultDate.subtract(Duration(days: values.length - i)),
          close: values[i],
          volume: 50000,
        ),
  ];

  /// 圖表本體（不含刻度文字）。fl_chart 沒有公開這個類別
  final plot = find.byWidgetPredicate(
    (widget) => widget.runtimeType.toString() == 'LineChartLeaf',
  );

  Future<void> pumpHistories(
    WidgetTester tester,
    Map<String, List<DailyPriceEntry>> histories, {
    double? width,
    double textScale = 1,
  }) async {
    widenViewport(tester);
    await tester.pumpWidget(
      buildTestApp(
        MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Center(
            child: SizedBox(
              width: width,
              child: PriceOverlayChart(
                symbols: histories.keys.toList(),
                priceHistoriesMap: histories,
                stocksMap: const {},
              ),
            ),
          ),
        ),
      ),
    );
    // 日期刻度先量寬度，下一格才把超出圖的移進來
    await tester.pump();
  }

  Future<void> pumpChart(
    WidgetTester tester,
    Map<String, List<double?>> closesBySymbol, {
    Map<String, Set<int>> missingRows = const {},
    double? width,
    double textScale = 1,
  }) => pumpHistories(
    tester,
    {
      for (final MapEntry(key: symbol, value: values) in closesBySymbol.entries)
        symbol: closes(
          symbol,
          values,
          missingRows: missingRows[symbol] ?? const {},
        ),
    },
    width: width,
    textScale: textScale,
  );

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

    testWidgets('標題下面寫明價格還原過，跟 K 線圖不同', (tester) async {
      await pumpChart(tester, {
        '2330': [100, 101],
      });

      expect(find.text('comparison.chartCaption'), findsOneWidget);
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

  group('每檔的線', () {
    /// 畫出來的每條線：第幾天（從 0 算）與漲跌幅
    List<List<(double, double)>> lines(WidgetTester tester) => [
      for (final bar
          in tester.widget<LineChart>(find.byType(LineChart)).data.lineBarsData)
        [
          for (final spot in bar.spots)
            (spot.x, double.parse(spot.y.toStringAsFixed(6))),
        ],
    ];

    testWidgets('前幾天沒有成交：從第一個有收盤價的那天開始畫，那天是 0%', (tester) async {
      await pumpChart(tester, {
        '2330': [100, 110, 120, 130],
        '1101': [null, null, 50, 55],
      });

      expect(lines(tester), [
        [(0, 0), (1, 10), (2, 20), (3, 30)],
        [(2, 0), (3, 10)],
      ]);
    });

    testWidgets('比別檔晚開始有資料：畫在它自己的日期上，不從最左邊開始', (tester) async {
      await pumpChart(tester, {
        '6999': [50, 55], // 剛上市
        '2330': [100, 110, 120, 130],
      });

      expect(lines(tester), [
        [(2, 0), (3, 10)],
        [(0, 0), (1, 10), (2, 20), (3, 30)],
      ]);
    });

    testWidgets('中間停牌：停牌後的點不往前擠', (tester) async {
      await pumpChart(
        tester,
        {
          '2330': [100, 110, 120, 130],
          '1101': [50, 55, 55, 60],
        },
        missingRows: {
          '1101': {1, 2},
        },
      );

      expect(lines(tester), [
        [(0, 0), (1, 10), (2, 20), (3, 30)],
        [(0, 0), (3, 20)],
      ]);
    });

    testWidgets('資料不是照日期排的：照日期畫', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestApp(
          PriceOverlayChart(
            symbols: const ['2330'],
            priceHistoriesMap: {
              '2330': closes('2330', [100, 110, 120]).reversed.toList(),
            },
            stocksMap: const {},
          ),
        ),
      );

      expect(lines(tester), [
        [(0, 0), (1, 10), (2, 20)],
      ]);
    });
  });

  group('畫的範圍是近3月', () {
    /// 每條線的第一點與最後一點
    List<({double x, double first, double last})> ends(WidgetTester tester) => [
      for (final bar
          in tester.widget<LineChart>(find.byType(LineChart)).data.lineBarsData)
        (
          x: bar.spots.first.x,
          first: bar.spots.first.y,
          last: bar.spots.last.y,
        ),
    ];

    /// 75 天：前 15 天在近3月之前
    List<double?> days75(double? Function(int day) close) => [
      for (var i = 0; i < 75; i++) close(i),
    ];

    testWidgets('更早的日子不畫，從近3月的第一天開始、那天是 0%', (tester) async {
      await pumpChart(tester, {
        '2330': days75((i) => i < 15 ? 500 : 100.0 + i - 15),
      });

      final data = tester.widget<LineChart>(find.byType(LineChart)).data;
      expect(data.lineBarsData.single.spots, hasLength(60));
      expect(ends(tester).single.x, 0);
      expect(ends(tester).single.first, 0);
      expect(ends(tester).single.last, closeTo(59, 1e-9));
    });

    testWidgets('線的終點就是表格的近3月報酬：起點那天沒成交、停牌的也一樣', (tester) async {
      final histories = {
        '2330': closes('2330', days75((i) => 100.0 + i)),
        // 近3月第一天與後兩天沒有成交，之前最後的收盤價是 80
        '6236': closes(
          '6236',
          days75((i) => i < 15 ? 80 : (i < 18 ? null : 70.0 + i)),
        ),
        // 近3月開始時停牌中
        '3085': closes(
          '3085',
          days75((i) => i < 12 ? 40 : 30.0 + i),
          missingRows: {12, 13, 14, 15, 16, 17, 18},
        ),
      };
      await pumpHistories(tester, histories);

      final lines = ends(tester);
      for (final (i, symbol) in histories.keys.indexed) {
        expect(
          lines[i].last,
          closeTo(
            ComparisonCalculator.priceReturn(histories, symbol, 60)!,
            1e-9,
          ),
          reason: symbol,
        );
      }
      // 沒成交的那幾天不補點；有成交的第一天從期間起點的價位算
      expect(lines[1].x, 3);
      expect(lines[1].first, closeTo((88 / 80 - 1) * 100, 1e-9));
      expect(lines[2].x, 4);
      expect(lines[2].first, closeTo((49 / 40 - 1) * 100, 1e-9));
    });

    testWidgets('這段期間都沒有成交的：不畫線，提示與顏色照樣對得上', (tester) async {
      await pumpChart(tester, {
        '4804': days75((i) => i < 15 ? 10 : null),
        '2330': days75((i) => 100),
      });

      final bars = tester
          .widget<LineChart>(find.byType(LineChart))
          .data
          .lineBarsData;
      expect(
        bars.single.color,
        DesignTokens.chartPaletteFor(ThemeData.light())[1],
      );
    });
  });

  group('日期刻度', () {
    /// 畫面上的日期，由左到右
    List<({String text, Rect rect})> dates(WidgetTester tester) {
      final found = [
        for (final element
            in find.textContaining(RegExp(r'^\d\d/\d\d$')).evaluate())
          (
            text: (element.widget as Text).data!,
            rect: tester.getRect(find.byWidget(element.widget)),
          ),
      ];
      return found..sort((a, b) => a.rect.left.compareTo(b.rect.left));
    }

    void expectReadable(WidgetTester tester) {
      final shown = dates(tester);
      for (var i = 1; i < shown.length; i++) {
        expect(
          shown[i].rect.left - shown[i - 1].rect.right,
          greaterThan(4),
          reason: '${shown[i - 1].text} 與 ${shown[i].text} 擠在一起',
        );
      }
      expect(
        shown.last.rect.right,
        lessThanOrEqualTo(tester.getRect(plot).right + 0.01),
        reason: '最後一個不超出圖的右邊',
      );
    }

    testWidgets('最後一天一定有標，往回每隔一樣多天標一個，標在那天的位置', (tester) async {
      // 2026-01-14 到 02-12，共 30 天
      await pumpChart(tester, {
        '2330': [for (var i = 0; i < 30; i++) 100.0 + i],
      }, width: 1200);
      final area = tester.getRect(plot);

      final shown = dates(tester);
      expect(shown.map((d) => d.text), [
        '01/18',
        '01/23',
        '01/28',
        '02/02',
        '02/07',
        '02/12',
      ]);
      for (final (i, day) in const [4, 9, 14, 19, 24].indexed) {
        expect(
          shown[i].rect.center.dx,
          closeTo(area.left + area.width * day / 29, 0.01),
          reason: shown[i].text,
        );
      }
      expectReadable(tester);
    });

    testWidgets('第一天剛好輪到時也標', (tester) async {
      // 31 天，每 5 天一個
      await pumpChart(tester, {
        '2330': [for (var i = 0; i < 31; i++) 100.0 + i],
      }, width: 1200);

      expect(dates(tester).map((d) => d.text), [
        '01/13',
        '01/18',
        '01/23',
        '01/28',
        '02/02',
        '02/07',
        '02/12',
      ]);
      expectReadable(tester);
    });

    testWidgets('沒有資料的日子不算：停牌與休市不佔位置，日期照樣對', (tester) async {
      // 第 2、3 天兩檔都沒有資料
      await pumpChart(
        tester,
        {
          '2330': [100, 101, null, null, 104, 105],
          '1101': [100, 101, null, null, 104, 105],
        },
        missingRows: {
          '2330': {2, 3},
          '1101': {2, 3},
        },
        width: 708,
      );

      expect(dates(tester).map((d) => d.text), [
        '02/07',
        '02/08',
        '02/11',
        '02/12',
      ]);
    });

    for (final (name, width, textScale) in const [
      ('手機寬度', 360.0, 1.0),
      ('手機寬度、字級放到 2 倍', 360.0, 2.0),
      ('手機寬度、字級放到 3 倍', 360.0, 3.0),
      ('寬螢幕', 1200.0, 1.0),
    ]) {
      testWidgets('$name：不疊字、不超出圖，最新那天有標', (tester) async {
        for (final days in [2, 3, 7, 30, 59, 60]) {
          await pumpChart(
            tester,
            {
              '2330': [for (var i = 0; i < days; i++) 100.0 + i],
            },
            width: width,
            textScale: textScale,
          );

          expect(tester.takeException(), isNull);
          expect(dates(tester).last.text, '02/12', reason: '$days 天');
          expect(dates(tester).length, lessThanOrEqualTo(7));
          expectReadable(tester);
        }
      });
    }

    testWidgets('只有一天的資料：標那一天', (tester) async {
      await pumpChart(tester, {
        '2330': [100],
        '2317': [50],
      });

      expect(tester.takeException(), isNull);
      expect(dates(tester).map((d) => d.text), ['02/12']);
    });

    testWidgets('加了日期，畫線的高度不變', (tester) async {
      await pumpChart(tester, {
        '2330': [100, 110],
      });

      expect(tester.getSize(plot).height, 200);
    });
  });

  group('滑鼠提示', () {
    Future<TestGesture> addMouse(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await tester.pump();
      return mouse;
    }

    /// 把滑鼠停在圖表正中間（三天的走勢就是第二天）
    Future<void> hoverMiddle(WidgetTester tester) async {
      final mouse = await addMouse(tester);
      await mouse.moveTo(tester.getCenter(plot));
      await tester.pumpAndSettle();
    }

    /// fl_chart 這時畫出來的內容，包含正在顯示的提示與線上的圓點
    LineChartData drawn(WidgetTester tester) =>
        (tester.widget<LeafRenderObjectWidget>(plot) as dynamic).data
            as LineChartData;

    /// 正在顯示的提示，由上到下每一行。提示畫在 canvas 上、找不到文字，所以拿
    /// fl_chart 正在顯示的點，問它畫的時候問的同一個函式，照它的方式組成文字
    List<({String text, Color? color})> tooltipLines(WidgetTester tester) {
      final data = drawn(tester);
      final lines = <({String text, Color? color})>[];
      for (final shown in data.showingTooltipIndicators) {
        for (final item in data.lineTouchData.touchTooltipData.getTooltipItems(
          shown.showingSpots,
        )) {
          final parts = <({String text, Color? color})>[
            (text: item!.text, color: item.textStyle.color),
            for (final child in item.children ?? const <TextSpan>[])
              (
                text: child.text!,
                color: child.style?.color ?? item.textStyle.color,
              ),
          ];
          expect(
            [for (final p in parts.take(parts.length - 1)) p.text],
            everyElement(endsWith('\n')),
            reason: '一行只有一種顏色',
          );
          lines.addAll([
            for (final p in parts) (text: p.text.trimRight(), color: p.color),
          ]);
        }
      }
      return lines;
    }

    /// 提示裡的每一檔（第一行是日期）
    List<({String text, Color? color})> tooltips(WidgetTester tester) =>
        tooltipLines(tester).skip(1).toList();

    /// 提示框畫在哪裡（相對於圖的左上角）。圖上只有它是圓角矩形，底色與外框
    /// 各畫一次
    Rect tooltipBox(WidgetTester tester) {
      final boxes = <Rect>{};
      expect(
        plot,
        paints..everything((method, arguments) {
          if (method == #drawRRect) {
            boxes.add((arguments[0] as RRect).outerRect);
          }
          return true;
        }),
      );
      return boxes.single;
    }

    /// 四檔、七天，最高的那條線從頭到尾都貼著圖的上緣
    Future<void> pumpFourHighLines(
      WidgetTester tester, {
      double? width,
      double textScale = 1,
    }) => pumpChart(
      tester,
      {
        '2330': [100, 101, 101, 101, 101, 101, 101],
        '2317': [100, 100.9, 100.9, 100.9, 100.9, 100.9, 100.9],
        '2454': [100, 100.8, 100.8, 100.8, 100.8, 100.8, 100.8],
        '2412': [100, 100.7, 100.7, 100.7, 100.7, 100.7, 100.7],
      },
      width: width,
      textScale: textScale,
    );

    testWidgets('四檔、線在最高處：每一天的提示都整個在圖裡，不蓋到那天的圓點', (tester) async {
      // 測試字型每個字都是字級見方，提示比實際寬；這個寬度的半邊放得下
      await pumpFourHighLines(tester, width: 460);
      final area = tester.getRect(plot);
      final mouse = await addMouse(tester);

      // 先往右走再往左走：提示一直開著，換邊要跟著換
      for (final day in [0, 1, 2, 3, 4, 5, 6, 5, 4, 3, 2, 1, 0]) {
        final x = (area.width - 1) * day / 6;
        await mouse.moveTo(area.centerLeft + Offset(x, 0));
        await tester.pump();

        expect(tooltipLines(tester), hasLength(5));
        final box = tooltipBox(tester);
        expect(box.left, greaterThanOrEqualTo(0), reason: '第 $day 天');
        expect(box.top, greaterThanOrEqualTo(0), reason: '第 $day 天');
        expect(box.right, lessThanOrEqualTo(area.width), reason: '第 $day 天');
        expect(box.bottom, lessThanOrEqualTo(area.height), reason: '第 $day 天');
        // 圓點的半徑是 10
        expect(
          box.right < x - 10 || box.left > x + 10,
          isTrue,
          reason: '第 $day 天：$box 蓋到 $x',
        );
      }
    });

    testWidgets('窄到半邊放不下提示：照樣整個在圖裡', (tester) async {
      await pumpFourHighLines(tester, width: 320);
      final area = tester.getRect(plot);
      final mouse = await addMouse(tester);

      for (var day = 0; day < 7; day++) {
        await mouse.moveTo(
          area.centerLeft + Offset((area.width - 1) * day / 6, 0),
        );
        await tester.pump();

        final box = tooltipBox(tester);
        expect(box.left, greaterThanOrEqualTo(0), reason: '第 $day 天');
        expect(box.top, greaterThanOrEqualTo(0), reason: '第 $day 天');
        expect(box.right, lessThanOrEqualTo(area.width), reason: '第 $day 天');
        expect(box.bottom, lessThanOrEqualTo(area.height), reason: '第 $day 天');
      }
    });

    testWidgets('四檔、字級放到 2 倍：每檔一行不折行，最上面的日期還在圖裡', (tester) async {
      await pumpFourHighLines(tester, width: 460, textScale: 2);
      await hoverMiddle(tester);

      // 框的上緣到文字留白 8，所以框可以超出這麼多
      expect(tooltipBox(tester).top, greaterThanOrEqualTo(-8));
    });

    testWidgets('第一行是那天的日期，只寫一次，顏色不跟任何一檔一樣', (tester) async {
      await pumpChart(tester, {
        '2330': [100, 110, 120],
        '2317': [100, 95, 90],
      });
      await hoverMiddle(tester);

      final lines = tooltipLines(tester);
      expect(lines.map((l) => l.text), [
        '2026/02/11',
        '2330: 10.0%',
        '2317: -5.0%',
      ]);
      expect(lines.map((l) => l.color).toSet(), hasLength(3));
    });

    testWidgets('日期跟著滑鼠走；中間沒有資料的日子跳過', (tester) async {
      // 02/09、02/10 兩檔都沒有成交
      await pumpChart(tester, {
        '2330': [100, 101, null, null, 104],
        '2317': [100, 99, null, null, 96],
      }, width: 408);
      final area = tester.getRect(plot);
      final mouse = await addMouse(tester);

      for (final (i, date) in ['02/08', '02/09', '02/12'].indexed) {
        await mouse.moveTo(
          area.centerLeft + Offset((area.width - 1) * i / 2, 0),
        );
        await tester.pump();
        expect(tooltipLines(tester).first.text, '2026/$date');
      }
    });

    testWidgets('有幾檔沒有線：其他檔的提示照樣標自己的代號與顏色', (tester) async {
      await pumpChart(tester, {
        '1101': [], // 沒有價格
        '2330': [100, 110, 120],
        '2412': [null, null, null], // 每天都沒有成交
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

    testWidgets('提示還在時同一批股票的資料換了、其中一檔多一天：數字換成新的，圓點都在同一天', (tester) async {
      /// 共 31 天，每天比第一天多漲 1%；6999 只有最後 [listedDays] 天有資料
      Future<void> pump(int listedDays) => pumpChart(tester, {
        '2330': [for (var i = 0; i < 31; i++) 100.0 + i],
        '6999': [for (var i = 0; i < listedDays; i++) 100.0 + i],
      });
      await pump(17);
      await hoverMiddle(tester); // 第 15 天，6999 的第 1 天
      expect(tooltips(tester).map((t) => t.text), [
        '2330: 15.0%',
        '6999: 1.0%',
      ]);

      await pump(18);
      await tester.pumpAndSettle();

      expect(tooltips(tester).map((t) => t.text), [
        '2330: 15.0%',
        '6999: 2.0%',
      ]);
      expect(
        [
          for (final bar in drawn(tester).lineBarsData)
            for (final i in bar.showingIndicators) bar.spots[i].x,
        ],
        [15, 15],
      );
    });

    testWidgets('那天沒有成交的那檔不出現，不拿旁邊幾天的數字來補', (tester) async {
      // 59 天、每天 5px：旁邊兩天的點都在 fl_chart 預設的 10px 以內
      const days = 59;
      await pumpChart(tester, {
        '2330': [for (var i = 0; i < days; i++) 100.0 + i],
        '1101': [for (var i = 0; i < days; i++) i == 29 ? null : 50.0 + i],
      }, width: 398);
      expect(tester.getSize(plot).width, 290);
      await hoverMiddle(tester);

      expect(tooltips(tester).map((t) => t.text), ['2330: 29.0%']);
      // 線上的圓點也只有這一檔
      expect(drawn(tester).lineBarsData.map((bar) => bar.showingIndicators), [
        [29],
        isEmpty,
      ]);
    });

    testWidgets('不管停在哪裡，提示裡每一檔都是同一天、而且是離滑鼠最近的那天', (tester) async {
      // 每天 75px；每次移 0.5px，會剛好停在兩天的正中間
      await pumpChart(tester, {
        '2330': [100, 101, null, 103, null],
        '1101': [100, null, 102, 103, 104],
      }, width: 408);
      final area = tester.getRect(plot);
      final perDay = area.width / 4;
      final mouse = await addMouse(tester);

      for (var dx = 0.0; dx < area.width; dx += 0.5) {
        await mouse.moveTo(area.centerLeft + Offset(dx, 0));
        await tester.pump();

        final shown = [
          for (final tooltip in drawn(tester).showingTooltipIndicators)
            for (final spot in tooltip.showingSpots) spot.x,
        ];
        expect(shown, isNotEmpty, reason: '停在 $dx');
        expect(shown.toSet(), hasLength(1), reason: '停在 $dx');
        expect(
          (dx - shown.first * perDay).abs(),
          lessThanOrEqualTo(perDay / 2),
          reason: '停在 $dx',
        );
      }
    });

    testWidgets('只有一天的資料：提示照樣顯示', (tester) async {
      await pumpChart(tester, {
        '2330': [100],
        '2317': [50],
      });
      await hoverMiddle(tester);

      expect(tester.takeException(), isNull);
      expect(tooltips(tester).map((t) => t.text), ['2330: 0.0%', '2317: 0.0%']);
    });
  });
}
