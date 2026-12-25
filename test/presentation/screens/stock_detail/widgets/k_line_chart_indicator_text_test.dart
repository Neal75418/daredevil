import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:k_chart_plus/k_chart_plus.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/technical/chart_indicators.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/chart_indicator_styles.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/k_line_chart_widget.dart';

import '../../../../helpers/widget_test_helpers.dart';

/// 圖表左上角的指標文字與副圖右側的刻度，從 [KLineChartWidget] 真正交給套件
/// 繪製的指標取出來驗。
void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  Future<KChartWidget> pumpChart(WidgetTester tester) async {
    tester.view.physicalSize = const Size(5000, 4000);
    addTearDown(() => tester.view.resetPhysicalSize());
    final start = DateTime(2026, 2, 13);
    await tester.pumpWidget(
      buildTestApp(
        KLineChartWidget(
          mainIndicators: ChartMainIndicator.values.toSet(),
          secondaryIndicators: ChartSecondaryIndicator.values.toSet(),
          height: 1000,
          priceHistory: [
            for (var i = 0; i < 80; i++)
              DailyPriceEntry(
                symbol: '2330',
                date: start.add(Duration(days: i)),
                open: 580.0 + i,
                high: 585.0 + i,
                low: 575.0 + i,
                close: 582.0 + i,
                volume: 50000,
              ),
          ],
        ),
        brightness: Brightness.light,
      ),
    );
    return tester.widget<KChartWidget>(find.byType(KChartWidget));
  }

  /// 指標簡稱 → 左上角那行文字
  Map<String, String?> textsOf(KChartWidget chart, KLineEntity entity) => {
    for (final i in chart.mainIndicators)
      i.shortName: i
          .drawFigure(entity, chart.fixedLength, chart.chartColors)
          ?.toPlainText(),
    for (final i in chart.secondaryIndicators)
      i.shortName: i
          .drawFigure(entity, chart.fixedLength, chart.chartColors)
          ?.toPlainText(),
  };

  KLineEntity entity() => KLineEntity.fromCustom(
    time: 0,
    open: 1080,
    high: 1080,
    low: 1080,
    close: 1080,
    vol: 0,
  );

  testWidgets('八個指標的文字：整數不重複、負號不掉、四捨五入到兩位', (tester) async {
    final chart = await pumpChart(tester);
    final e = entity()
      ..maValueList = [1080, 23.5, 23.449999999999996, 987.656]
      ..boll = (Boll()
        ..mid = 1000
        ..up = 1080.5
        ..dn = 919.5)
      ..sar = 1000
      ..macd = -0.523
      ..dif = -0.5
      ..dea = -1
      ..k = 50
      ..d = 80.25
      ..j = -0.4
      ..rsi = 100
      ..r = -100
      ..cci = -0.3;

    expect(textsOf(chart, e), {
      'MA': 'MA5:1,080.00  MA10:23.50  MA20:23.45  MA60:987.66  ',
      'BOLL': 'BOLL:1,000.00  UB:1,080.50  LB:919.50',
      'SAR': 'SAR: 1,000.00',
      'MACD': 'MACD(12,26,9) MACD:-0.52  DIF:-0.50  DEA:-1.00',
      'KDJ': 'KDJ(9,1,3) K:50.00  D:80.25  J:-0.40',
      'RSI': 'RSI(14):100.00',
      'WR': 'WR(14):-100.00',
      'CCI': 'CCI(20):-0.30',
    });
  });

  testWidgets('算不出來的寫 --，捨入後是零的不帶負號', (tester) async {
    final chart = await pumpChart(tester);
    final e = entity()
      ..macd = -0.001
      ..dif = double.nan
      ..dea = double.infinity;

    expect(
      textsOf(chart, e)['MACD'],
      'MACD(12,26,9) MACD:0.00  DIF:--  DEA:--',
    );
  });

  testWidgets('均線天數與 app 的線色照樣傳給套件', (tester) async {
    final chart = await pumpChart(tester);
    const b = Brightness.light;
    T secondary<T>() => chart.secondaryIndicators.whereType<T>().single;

    final ma = chart.mainIndicators.whereType<MAIndicator>().single;
    expect(ma.calcParams, kTechnicalMaDayList);
    expect(ma.indicatorStyle.maColors, ChartIndicatorStyles.maFor(b).maColors);
    expect(
      secondary<MACDIndicator>().indicatorStyle.difColor,
      ChartIndicatorStyles.macdFor(b).difColor,
    );
    expect(
      secondary<KDJIndicator>().indicatorStyle.kColor,
      ChartIndicatorStyles.kdjFor(b).kColor,
    );
    expect(
      secondary<RSIIndicator>().indicatorStyle.rsiColor,
      ChartIndicatorStyles.rsiFor(b).rsiColor,
    );
    expect(
      secondary<WRIndicator>().indicatorStyle.wrColor,
      ChartIndicatorStyles.wrFor(b).wrColor,
    );
    expect(
      secondary<CCIIndicator>().indicatorStyle.cciColor,
      ChartIndicatorStyles.cciFor(b).cciColor,
    );
  });

  /// 副圖右側刻度畫出來的每段文字的位置。測試字型每個字是 10×10 的方塊，
  /// 靠右對齊時，左緣的位置就看得出有幾個字。
  List<Offset> axisOffsets(
    SecondaryIndicator indicator, {
    required double max,
    required double min,
  }) {
    final canvas = TestRecordingCanvas();
    indicator.drawVerticalText(
      canvas: canvas,
      style: const TextStyle(fontSize: 10, height: 1),
      maxValue: max,
      minValue: min,
      fixedLength: 2,
      chartRect: const Rect.fromLTRB(0, 100, 300, 200),
    );
    return [
      for (final i in canvas.invocations)
        if (i.invocation.memberName == #drawParagraph)
          i.invocation.positionalArguments[1] as Offset,
    ];
  }

  testWidgets('MACD 右側刻度：最高在上、最低在下，靠右對齊，負號不掉', (tester) async {
    final chart = await pumpChart(tester);
    final macd = chart.secondaryIndicators.whereType<MACDIndicator>().single;

    // 0.50 是 4 個字、-0.50 是 5 個字
    expect(axisOffsets(macd, max: 0.5, min: -0.5), const [
      Offset(260, 100),
      Offset(250, 190),
    ]);
  });

  testWidgets('RSI 右側刻度跟左上角的文字一樣四捨五入', (tester) async {
    final chart = await pumpChart(tester);
    final rsi = chart.secondaryIndicators.whereType<RSIIndicator>().single;

    // 99.999 捨去是 99.99（5 個字）、四捨五入是 100.00（6 個字）
    expect(axisOffsets(rsi, max: 99.999, min: 9.999), const [
      Offset(240, 100),
      Offset(250, 190),
    ]);
  });

  testWidgets('K 棒不夠算 MACD、RSI、CCI 時不畫刻度', (tester) async {
    final chart = await pumpChart(tester);
    // KDJ 從第一根 K 棒就有值、威廉指標的刻度固定，沒有這個情況
    final needsHistory = [
      for (final i in chart.secondaryIndicators)
        if (i is MACDIndicator || i is RSIIndicator || i is CCIIndicator) i,
    ];
    expect(needsHistory, hasLength(3));

    for (final i in needsHistory) {
      // 後兩個是套件計算可見範圍的起始值，沒有數值的 K 棒不會動到它們
      final (min, max) = i.getMaxMinValue(
        entity(),
        double.maxFinite,
        double.minPositive,
      );
      expect(
        axisOffsets(i, max: max, min: min),
        isEmpty,
        reason: i.shortName,
      );
      expect(
        axisOffsets(i, max: 5, min: 5),
        hasLength(2),
        reason: '${i.shortName} 最高等於最低時照畫',
      );
    }
  });
}
