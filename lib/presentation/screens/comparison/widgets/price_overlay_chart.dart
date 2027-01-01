import 'dart:math';

import 'package:easy_localization/easy_localization.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/presentation/screens/comparison/utils/comparison_calculator.dart';

/// 疊合價格走勢圖：近3月每檔的漲跌幅（%），橫軸是這幾檔有成交的日子。
///
/// 起點跟比較表的近3月報酬同一個，線的終點就是那個數字。比較表算不出近3月報酬
/// 的（例如期間開始後才上市），從自己的第一個收盤價算起。
class PriceOverlayChart extends StatefulWidget {
  const PriceOverlayChart({
    super.key,
    required this.symbols,
    required this.priceHistoriesMap,
    required this.stocksMap,
  });

  final List<String> symbols;

  /// 還原過的歷史價格（`ComparisonState.priceHistoriesMap`）
  final Map<String, List<DailyPriceEntry>> priceHistoriesMap;
  final Map<String, StockMasterEntry> stocksMap;

  @override
  State<PriceOverlayChart> createState() => _PriceOverlayChartState();
}

class _PriceOverlayChartState extends State<PriceOverlayChart> {
  /// 提示放在那一天的左邊還是右邊，看哪邊比較寬。
  ///
  /// fl_chart 預設放在最高那條線的上方：檔數多、線又在高處時會超出卡片，上面
  /// 幾行被頁面的捲動範圍切掉；只把它往下移進圖裡則會蓋住當天的圓點。
  bool _tooltipOnLeft = false;

  void _placeTooltip(LineTouchResponse? response, int lastDay) {
    final spots = response?.lineBarSpots;
    if (spots == null || spots.isEmpty) return;
    final onLeft = spots.first.x > lastDay / 2;
    if (onLeft != _tooltipOnLeft) setState(() => _tooltipOnLeft = onLeft);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (:lines, :days) = _buildLines(theme);

    if (lines.isEmpty) {
      return const SizedBox.shrink();
    }
    final axis = _yAxis([for (final line in lines) line.bar]);
    final lastDay = days.length - 1;
    final axisLabelStyle = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final dateLabel = _dateLabelSize(context, axisLabelStyle);
    final dateLabelsHeight = dateLabel.height + _dateLabelGap;

    return Semantics(
      label: 'accessibility.priceChart'.tr(),
      excludeSemantics: true,
      child: Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(DesignTokens.radiusLg),
          side: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'comparison.chartTitle'.tr(),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: DesignTokens.spacing4),
              Text(
                'comparison.chartCaption'.tr(),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 200 + dateLabelsHeight,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final plotWidth = constraints.maxWidth - _yLabelsWidth;
                    final daysPerLabel = _daysPerLabel(
                      lastDay,
                      plotWidth,
                      dateLabel.width,
                    );
                    return LineChart(
                      // 資料換了就換一張圖（每次載入、移除一檔都是新的 map）：
                      // fl_chart 會留著顯示中的提示，裡面記的是舊資料的第幾條線、
                      // 第幾個點，拿去對新資料會標錯股票、落在不同天
                      key: ObjectKey(widget.priceHistoriesMap),
                      // 有過渡動畫時，提示換邊的第一格還畫在原來那邊
                      duration: Duration.zero,
                      LineChartData(
                        lineBarsData: [for (final line in lines) line.bar],
                        // 刻度從最後一天往回排，最新那天一定有標
                        baselineX: lastDay.toDouble(),
                        minY: axis.bottom,
                        maxY: axis.top,
                        gridData: FlGridData(
                          show: true,
                          drawVerticalLine: false,
                          horizontalInterval: axis.interval,
                          getDrawingHorizontalLine: (value) => FlLine(
                            color: theme.colorScheme.outlineVariant.withValues(
                              alpha: 0.3,
                            ),
                            strokeWidth: 1,
                          ),
                        ),
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: dateLabelsHeight,
                              interval: daysPerLabel.toDouble(),
                              // fl_chart 預設第一天也標，沒輪到時會跟下一個擠在一起
                              minIncluded: lastDay % daysPerLabel == 0,
                              getTitlesWidget: (value, meta) => SideTitleWidget(
                                meta: meta,
                                space: _dateLabelGap,
                                fitInside: SideTitleFitInsideData.fromTitleMeta(
                                  meta,
                                  distanceFromEdge: 0,
                                ),
                                child: Text(
                                  DateFormat(
                                    'MM/dd',
                                  ).format(days[value.round()]),
                                  style: axisLabelStyle,
                                ),
                              ),
                            ),
                          ),
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: _yLabelsWidth,
                              interval: axis.interval,
                              getTitlesWidget: (value, meta) {
                                return Text(
                                  '${value.toStringAsFixed(0)}%',
                                  style: axisLabelStyle,
                                );
                              },
                            ),
                          ),
                        ),
                        borderData: FlBorderData(show: false),
                        lineTouchData: LineTouchData(
                          distanceCalculator: _sameDay(plotWidth / lastDay),
                          touchCallback: (_, response) =>
                              _placeTooltip(response, lastDay),
                          touchTooltipData: LineTouchTooltipData(
                            fitInsideHorizontally: true,
                            fitInsideVertically: true,
                            // 預設 120，字級放大時每行會折成兩行，超出圖的高度
                            maxContentWidth: double.infinity,
                            tooltipHorizontalAlignment: _tooltipOnLeft
                                ? FLHorizontalAlignment.left
                                : FLHorizontalAlignment.right,
                            tooltipHorizontalOffset: _tooltipOnLeft
                                ? -_tooltipGap
                                : _tooltipGap,
                            getTooltipItems: (touchedSpots) => [
                              for (final (i, spot) in touchedSpots.indexed)
                                _tooltipItem(
                                  lines[spot.barIndex],
                                  spot.y,
                                  // 提示裡都是同一天的，日期寫在最上面一次
                                  date: i == 0 ? days[spot.x.round()] : null,
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              // 圖例
              _buildLegend(theme),
            ],
          ),
        ),
      ),
    );
  }

  /// y 軸刻度文字佔的寬度，剩下的是畫線的範圍
  static const _yLabelsWidth = 44.0;

  /// 日期刻度跟圖、跟旁邊的日期至少隔多遠
  static const _dateLabelGap = 8.0;

  /// 提示離那一天的中心多遠；圓點的半徑是 10
  static const _tooltipGap = 16.0;

  /// 一個日期刻度畫出來多大（看字型與系統的字級）
  static Size _dateLabelSize(BuildContext context, TextStyle? style) {
    final painter = TextPainter(
      text: TextSpan(
        text: '00/00',
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final size = painter.size;
    painter.dispose();
    return size;
  }

  /// 每隔幾天標一個日期。頭尾兩個會各往圖裡移半個字寬，所以每格留兩個字寬；
  /// 連一格都放不下時回傳超過 [lastDay] 的天數，只標最後一天。
  static int _daysPerLabel(int lastDay, double plotWidth, double labelWidth) {
    final room = (plotWidth / (labelWidth * 2 + _dateLabelGap)).floor();
    if (lastDay == 0 || room < 1) return lastDay + 1;
    return (lastDay / min(room, _maxIntervals)).ceil();
  }

  /// 提示裡的一檔；[date] 有值時先寫一行日期
  static LineTooltipItem _tooltipItem(
    _Line line,
    double change, {
    DateTime? date,
  }) {
    final text = '${line.symbol}: ${change.toStringAsFixed(1)}%';
    final style = TextStyle(
      color: line.bar.color,
      fontSize: 12,
      fontWeight: FontWeight.w600,
    );
    if (date == null) return LineTooltipItem(text, style);
    return LineTooltipItem(
      '${DateFormat('yyyy/MM/dd').format(date)}\n',
      // 提示的底色固定是深色，不跟主題
      style.copyWith(color: Colors.white),
      children: [TextSpan(text: text, style: style)],
    );
  }

  /// 滑鼠離哪一天最近就只算碰到那一天的點（[perDay] 是一天的寬度）。
  ///
  /// fl_chart 預設每條線各找 10px 以內最近的點：某一檔那天沒有成交時會拿旁邊
  /// 幾天的來補，提示裡就混了不同天的漲跌幅。
  static CalculateTouchDistance _sameDay(double perDay) =>
      (touch, spot) => (touch.dx / perDay).round() == (spot.dx / perDay).round()
      ? 0
      : double.infinity;

  /// 每檔一條線。近3月一個收盤價都沒有的股票沒有線，所以第幾條線不等於
  /// [symbols] 的第幾檔，代號要跟著線走。
  ///
  /// x 是 `days`（這幾檔近3月有成交的日子）裡的第幾天，不是自己的第幾筆：剛上市、
  /// 停牌過的筆數比較少，用第幾筆會跟別檔差好幾天。
  ({List<_Line> lines, List<DateTime> days}) _buildLines(ThemeData theme) {
    final lines = <_Line>[];
    // Card 在淺色主題是 #FFFFFF，色盤需依主題明暗解析。
    final palette = DesignTokens.chartPaletteFor(theme);

    final allCloses = {
      for (final symbol in widget.symbols)
        symbol: ComparisonCalculator.closesByDate(
          widget.priceHistoriesMap[symbol],
        ),
    };
    // 湊不滿近3月（例如一起比的都剛上市）時有多少畫多少
    final start =
        ComparisonCalculator.periodStart(
          widget.priceHistoriesMap,
          ComparisonCalculator.threeMonthDays,
        ) ??
        DateTime(0);
    final closesBySymbol = {
      for (final MapEntry(key: symbol, value: closes) in allCloses.entries)
        symbol: [
          for (final c in closes)
            if (!c.date.isBefore(start)) c,
        ],
    };
    final days = {
      for (final closes in closesBySymbol.values)
        for (final (:date, close: _) in closes) date,
    }.toList()..sort();
    final dayIndex = {for (final (i, date) in days.indexed) date: i.toDouble()};

    for (final (i, symbol) in widget.symbols.indexed) {
      final closes = closesBySymbol[symbol]!;
      if (closes.isEmpty) continue;

      final basePrice =
          ComparisonCalculator.closeAtStart(allCloses[symbol]!, start) ??
          closes.first.close;
      lines.add((
        symbol: symbol,
        bar: LineChartBarData(
          spots: [
            for (final (:date, :close) in closes)
              FlSpot(dayIndex[date]!, (close / basePrice - 1) * 100),
          ],
          color: palette[i % palette.length],
          barWidth: 2,
          isStrokeCapRound: true,
          dotData: const FlDotData(show: false),
          belowBarData: BarAreaData(show: false),
        ),
      ));
    }

    return (lines: lines, days: days);
  }

  /// 每個軸最多分成幾格
  static const _maxIntervals = 6;

  /// 取整時容許的浮點誤差（單位是格）：漲 10% 會算成 10.000000000000009，
  /// 直接取整會多留一格
  static const _roundingSlack = 1e-9;

  /// y 軸的範圍與刻度間距。
  ///
  /// 範圍往外取到間距的整數倍，兩端才剛好是刻度：直接用資料的最低、最高點當範圍，
  /// fl_chart 會在那兩個值各多畫一個刻度，跟旁邊的疊在一起。間距從 1、2、5、10、20…
  /// 裡取最小而不超過 [_maxIntervals] 格的。
  ({double bottom, double top, double interval}) _yAxis(
    List<LineChartBarData> lines,
  ) {
    // 0% 是起點，一定要在範圍裡
    var lowest = 0.0;
    var highest = 0.0;
    for (final line in lines) {
      for (final spot in line.spots) {
        lowest = min(lowest, spot.y);
        highest = max(highest, spot.y);
      }
    }

    for (var magnitude = 1.0; ; magnitude *= 10) {
      for (final step in const [1, 2, 5]) {
        final interval = step * magnitude;
        final bottom = (lowest / interval + _roundingSlack).floor() * interval;
        final top = (highest / interval - _roundingSlack).ceil() * interval;
        if (bottom == top) {
          // 每一天都跟第一天同價：上下各留一格
          return (bottom: -interval, top: interval, interval: interval);
        }
        if ((top - bottom) / interval <= _maxIntervals) {
          return (bottom: bottom, top: top, interval: interval);
        }
      }
    }
  }

  Widget _buildLegend(ThemeData theme) {
    final palette = DesignTokens.chartPaletteFor(theme);
    return Wrap(
      spacing: 16,
      runSpacing: 4,
      children: [
        for (final (i, symbol) in widget.symbols.indexed)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 12,
                height: 3,
                decoration: BoxDecoration(
                  color: palette[i % palette.length],
                  borderRadius: BorderRadius.circular(1.5),
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '$symbol ${widget.stocksMap[symbol]?.name ?? ''}',
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
      ],
    );
  }
}

/// 圖上的一條線與它是哪一檔
typedef _Line = ({String symbol, LineChartBarData bar});
