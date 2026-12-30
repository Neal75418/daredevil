import 'dart:math';

import 'package:easy_localization/easy_localization.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/core/theme/design_tokens.dart';

/// 疊合價格走勢圖 - 將所有股票正規化為相對第一天的漲跌幅（%）
class PriceOverlayChart extends StatelessWidget {
  const PriceOverlayChart({
    super.key,
    required this.symbols,
    required this.priceHistoriesMap,
    required this.stocksMap,
  });

  final List<String> symbols;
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
              const SizedBox(height: 16),
              SizedBox(
                height: 200,
                child: LineChart(
                  // 線換了就換一張圖：資料更新時 fl_chart 會留著顯示中的提示，
                  // 裡面記的是「舊的第幾條線」
                  key: ValueKey(lines.map((line) => line.symbol).join(',')),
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
                          reservedSize: 44,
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
                      touchTooltipData: LineTouchTooltipData(
                        getTooltipItems: (touchedSpots) {
                          return touchedSpots.map((spot) {
                            // 顏色也從這裡拿：spot.bar 是碰到當下的那條線，
                            // 留著的提示會是舊顏色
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
              const SizedBox(height: 12),
              // 圖例
              _buildLegend(theme),
            ],
          ),
        ),
      ),
    );
  }

  /// 每檔一條線。沒有價格、或第一天沒有收盤價的股票沒有線，所以第幾條線不等於
  /// [symbols] 的第幾檔，代號要跟著線走。
  List<({String symbol, LineChartBarData bar})> _buildLines(ThemeData theme) {
    final lines = <({String symbol, LineChartBarData bar})>[];
    // Card 在淺色主題是 #FFFFFF，色盤需依主題明暗解析。
    final palette = DesignTokens.chartPaletteFor(theme);

    for (var i = 0; i < symbols.length; i++) {
      final symbol = symbols[i];
      final history = priceHistoriesMap[symbol];
      if (history == null || history.isEmpty) continue;

      // 依日期升冪排序
      final sorted = List<DailyPriceEntry>.from(history)
        ..sort((a, b) => a.date.compareTo(b.date));

      final basePrice = sorted.first.close;
      if (basePrice == null || basePrice == 0) continue;

      final spots = <FlSpot>[];
      for (var j = 0; j < sorted.length; j++) {
        final close = sorted[j].close;
        if (close == null) continue;
        final pctChange = ((close / basePrice) - 1) * 100;
        spots.add(FlSpot(j.toDouble(), pctChange));
      }

      if (spots.isEmpty) continue;

      lines.add((
        symbol: symbol,
        bar: LineChartBarData(
          spots: spots,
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
