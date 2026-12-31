import 'dart:math';

import 'package:easy_localization/easy_localization.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/presentation/screens/comparison/utils/comparison_calculator.dart';

/// 疊合價格走勢圖：每檔是相對自己第一個收盤價的漲跌幅（%），橫軸是這幾檔有成交
/// 的日子
class PriceOverlayChart extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lines = _buildLines(theme);

    if (lines.isEmpty) {
      return const SizedBox.shrink();
    }
    final axis = _yAxis([for (final line in lines) line.bar]);
    final lastDay = lines.map((line) => line.bar.mostRightSpot.x).reduce(max);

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
                height: 200,
                child: LayoutBuilder(
                  builder: (context, constraints) => LineChart(
                    // 資料換了就換一張圖（每次載入、移除一檔都是新的 map）：
                    // fl_chart 會留著顯示中的提示，裡面記的是舊資料的第幾條線、
                    // 第幾個點，拿去對新資料會標錯股票、落在不同天
                    key: ObjectKey(priceHistoriesMap),
                    LineChartData(
                      lineBarsData: [for (final line in lines) line.bar],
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
                        bottomTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        leftTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: _yLabelsWidth,
                            interval: axis.interval,
                            getTitlesWidget: (value, meta) {
                              return Text(
                                '${value.toStringAsFixed(0)}%',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      borderData: FlBorderData(show: false),
                      lineTouchData: LineTouchData(
                        distanceCalculator: _sameDay(
                          (constraints.maxWidth - _yLabelsWidth) / lastDay,
                        ),
                        touchTooltipData: LineTouchTooltipData(
                          getTooltipItems: (touchedSpots) {
                            return touchedSpots.map((spot) {
                              final line = lines[spot.barIndex];
                              return LineTooltipItem(
                                '${line.symbol}: ${spot.y.toStringAsFixed(1)}%',
                                TextStyle(
                                  color: line.bar.color,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              );
                            }).toList();
                          },
                        ),
                      ),
                    ),
                  ),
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

  /// 滑鼠離哪一天最近就只算碰到那一天的點（[perDay] 是一天的寬度）。
  ///
  /// fl_chart 預設每條線各找 10px 以內最近的點：某一檔那天沒有成交時會拿旁邊
  /// 幾天的來補，提示裡就混了不同天的漲跌幅。
  static CalculateTouchDistance _sameDay(double perDay) =>
      (touch, spot) => (touch.dx / perDay).round() == (spot.dx / perDay).round()
      ? 0
      : double.infinity;

  /// 每檔一條線。一個收盤價都沒有的股票沒有線，所以第幾條線不等於 [symbols] 的
  /// 第幾檔，代號要跟著線走。
  ///
  /// x 是「這幾檔有成交的日子」裡的第幾天，不是自己的第幾筆：剛上市、停牌過的
  /// 筆數比較少，用第幾筆會跟別檔差好幾天。
  List<({String symbol, LineChartBarData bar})> _buildLines(ThemeData theme) {
    final lines = <({String symbol, LineChartBarData bar})>[];
    // Card 在淺色主題是 #FFFFFF，色盤需依主題明暗解析。
    final palette = DesignTokens.chartPaletteFor(theme);

    final closesBySymbol = {
      for (final symbol in symbols)
        symbol: ComparisonCalculator.closesByDate(priceHistoriesMap[symbol]),
    };
    final days = {
      for (final closes in closesBySymbol.values)
        for (final (:date, close: _) in closes) date,
    }.toList()..sort();
    final dayIndex = {for (final (i, date) in days.indexed) date: i.toDouble()};

    for (var i = 0; i < symbols.length; i++) {
      final symbol = symbols[i];
      final closes = closesBySymbol[symbol]!;
      if (closes.isEmpty) continue;

      final basePrice = closes.first.close;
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

    return lines;
  }

  /// y 軸最多分成幾格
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
    // 每條線的第一天都是 0%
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
        for (var i = 0; i < symbols.length; i++)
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
                '${symbols[i]} ${stocksMap[symbols[i]]?.name ?? ''}',
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
      ],
    );
  }
}
