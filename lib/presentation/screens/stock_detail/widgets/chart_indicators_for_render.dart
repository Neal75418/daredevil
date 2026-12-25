import 'package:flutter/painting.dart';
import 'package:k_chart_plus/k_chart_plus.dart';

import 'package:daredevil/core/utils/number_formatter.dart';

class AppMAIndicator = MAIndicator with _AppNumberText;
class AppBOLLIndicator = BOLLIndicator with _AppNumberText;
class AppSARIndicator = SARIndicator with _AppNumberText;
class AppMACDIndicator = MACDIndicator
    with _AppNumberText, _AppAxisText, _NoAxisWithoutValues;
class AppKDJIndicator = KDJIndicator with _AppNumberText;
class AppRSIIndicator = RSIIndicator
    with _AppNumberText, _AppAxisText, _NoAxisWithoutValues;
class AppWRIndicator = WRIndicator with _AppNumberText;
class AppCCIIndicator = CCIIndicator with _AppNumberText, _NoAxisWithoutValues;

/// 左上角文字的數字寫法。
///
/// k_chart_plus 1.0.4 的 `NumberUtil.format` 遇到整數會把整數部分再接一次
/// （1080 → `1,080.1080`）、-1～0 之間的負號不見（-0.52 → `0.52`）、不補零，
/// 而且一律往下取、不是四捨五入。指標左上角的數字全部經過 [formatNumber]，
/// 所以每個指標都要套。
mixin _AppNumberText<T, K> on IndicatorTemplate<T, K> {
  @override
  String formatNumber(double value, int precision) => value.isFinite
      ? AppNumberFormat.groupedFixed(value, decimals: precision)
      : '--';
}

/// 右側刻度的最高、最低值跟左上角用同一種寫法。
///
/// 套件的刻度用 `NumberUtil.formatFixed`：-1～0 之間的負號同樣不見（MACD），
/// 而且是截斷，同一個值會跟左上角差一分（RSI）。KDJ、威廉指標的刻度是固定
/// 的數字，CCI 只寫整數，沿用套件的。
mixin _AppAxisText<T, K> on SecondaryIndicator<T, K> {
  @override
  void drawVerticalText({
    required Canvas canvas,
    required TextStyle style,
    required double maxValue,
    required double minValue,
    required int fixedLength,
    required Rect chartRect,
  }) {
    TextPainter layout(double value) => TextPainter(
      text: TextSpan(text: formatNumber(value, fixedLength), style: style),
      textDirection: TextDirection.ltr,
    )..layout();

    final maxText = layout(maxValue);
    maxText.paint(
      canvas,
      Offset(chartRect.width - maxText.width, chartRect.top),
    );
    maxText.dispose();

    final minText = layout(minValue);
    minText.paint(
      canvas,
      Offset(
        chartRect.width - minText.width,
        chartRect.bottom - minText.height,
      ),
    );
    minText.dispose();
  }
}

/// 沒有任何數值時不畫刻度。
///
/// 剛上市的股票 K 棒不夠算這個指標，或放大後捲到最舊那一端、畫面上都是
/// 還算不出指標的 K 棒時，套件的最低值停在起始的 [double.maxFinite]，會畫出
/// 一長串數字。
mixin _NoAxisWithoutValues<T, K> on SecondaryIndicator<T, K> {
  @override
  void drawVerticalText({
    required Canvas canvas,
    required TextStyle style,
    required double maxValue,
    required double minValue,
    required int fixedLength,
    required Rect chartRect,
  }) {
    if (minValue > maxValue) return;
    super.drawVerticalText(
      canvas: canvas,
      style: style,
      maxValue: maxValue,
      minValue: minValue,
      fixedLength: fixedLength,
      chartRect: chartRect,
    );
  }
}
