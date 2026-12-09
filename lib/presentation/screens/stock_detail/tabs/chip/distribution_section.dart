import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';
import 'package:daredevil/presentation/widgets/section_header.dart';

import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/chip_helpers.dart';

/// 以水平長條圖顯示持股分佈資料；標題列標出報告日期與更新頻率（每週）。
class DistributionSection extends StatelessWidget {
  const DistributionSection({
    super.key,
    required this.asOf,
    required this.distribution,
  });

  /// 頁面的基準日與日期格式
  final AsOfContext asOf;

  final List<HoldingDistributionEntry> distribution;

  @override
  Widget build(BuildContext context) {
    final dataAsOf = DataAsOfRule.weekly(
      distribution.isEmpty
          ? null
          : distribution
                .map((e) => e.date)
                .reduce((a, b) => b.isAfter(a) ? b : a),
      asOf,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          title: 'chip.sectionDistribution'.tr(),
          icon: Icons.pie_chart_outline,
          trailing: dataAsOf == null ? null : DataAsOfLabel(dataAsOf),
        ),
        const SizedBox(height: DesignTokens.spacing12),
        if (distribution.isEmpty)
          buildEmptyState(context, 'chip.noData'.tr())
        else
          _buildBars(context),
      ],
    );
  }

  Widget _buildBars(BuildContext context) {
    final theme = Theme.of(context);

    // 依百分比分組顯示各級距
    final sorted = List<HoldingDistributionEntry>.from(distribution)
      ..sort((a, b) => (b.percent ?? 0).compareTo(a.percent ?? 0));

    // Take top 8 levels for display
    final display = sorted.take(8).toList();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(DesignTokens.spacing12),
        child: Column(
          children: display.map((entry) {
            final pct = entry.percent ?? 0;
            return Padding(
              padding: const EdgeInsets.symmetric(
                vertical: DesignTokens.spacing4,
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 80,
                    child: Text(entry.level, style: theme.textTheme.bodySmall),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: (pct / 100).clamp(0.0, 1.0),
                        backgroundColor:
                            theme.colorScheme.surfaceContainerHighest,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          pct > 20
                              ? theme.colorScheme.primary
                              : theme.colorScheme.primary.withValues(
                                  alpha: 0.6,
                                ),
                        ),
                        minHeight: 12,
                      ),
                    ),
                  ),
                  const SizedBox(width: DesignTokens.spacing8),
                  SizedBox(
                    width: 50,
                    child: Text(
                      '${pct.toStringAsFixed(1)}%',
                      textAlign: TextAlign.end,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}
