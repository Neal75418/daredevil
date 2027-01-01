import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/core/theme/semantic_colors.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/mappers/lots_format.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/chip_helpers.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/mini_trend_chart.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';
import 'package:daredevil/presentation/widgets/section_header.dart';

/// 顯示內部人持股資料：持股比例、持股變動與質押警示；標題列標出最新一次
/// 公布日與更新頻率（每月）。
class InsiderSection extends StatelessWidget {
  const InsiderSection({super.key, required this.asOf, required this.history});

  /// 頁面的基準日與日期格式
  final AsOfContext asOf;

  final List<InsiderHoldingEntry> history;

  @override
  Widget build(BuildContext context) {
    // 與卡片同一筆（日期最新的一筆）
    final dataAsOf = DataAsOfRule.monthlyPublished(
      history.isEmpty
          ? null
          : history.map((e) => e.date).reduce((a, b) => b.isAfter(a) ? b : a),
      asOf,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          title: 'chip.sectionInsider'.tr(),
          icon: Icons.shield_outlined,
          trailing: dataAsOf == null ? null : DataAsOfLabel(dataAsOf),
        ),
        const SizedBox(height: DesignTokens.spacing12),
        if (history.isEmpty)
          buildEmptyState(context, 'chip.noData'.tr())
        else
          _buildCard(context),
      ],
    );
  }

  Widget _buildCard(BuildContext context) {
    final theme = Theme.of(context);
    final sorted = List<InsiderHoldingEntry>.from(history)
      ..sort((a, b) => b.date.compareTo(a.date));
    final latest = sorted.first;

    final insiderRatio = latest.insiderRatio ?? 0;
    final pledgeRatio = latest.pledgeRatio ?? 0;
    final sharesChange = latest.sharesChange;
    final isHighPledge =
        pledgeRatio >= FundamentalParams.highPledgeRatioThreshold;

    // 依時間升冪排列（oldest first）供趨勢圖使用
    final insiderRatioHistory = sorted.reversed
        .map((e) => e.insiderRatio)
        .whereType<double>()
        .toList();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(DesignTokens.spacing16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 比率列
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'chip.insiderRatio'.tr(),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: DesignTokens.spacing4),
                      Text(
                        '${insiderRatio.toStringAsFixed(2)}%',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'chip.pledgeRatio'.tr(),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: DesignTokens.spacing4),
                      Text(
                        '${pledgeRatio.toStringAsFixed(2)}%',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: isHighPledge ? AppTheme.downColor : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),

            const SizedBox(height: DesignTokens.spacing12),

            // 較上月的股數增減；算不出來（例如上個月缺資料）顯示 -
            Row(
              children: [
                Text(
                  'chip.sharesChange'.tr(),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: DesignTokens.spacing8),
                Text(
                  sharesChange == null
                      ? '-'
                      : formatSharesAsLots(
                          sharesChange,
                          Localizations.localeOf(context),
                          signed: true,
                        ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    // 有值走 canonical getPriceColor：淺色主題的負值才會拿到
                    // 較深的下跌綠
                    color: sharesChange == null
                        ? theme.colorScheme.onSurfaceVariant
                        : AppTheme.getPriceColor(
                            sharesChange,
                            theme.brightness,
                          ),
                  ),
                ),
              ],
            ),

            // 質押警示
            if (isHighPledge) ...[
              const SizedBox(height: DesignTokens.spacing8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: DesignTokens.spacing8,
                  vertical: DesignTokens.spacing4,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.downColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(DesignTokens.radiusSm),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      size: 14,
                      color: AppTheme.downColor,
                    ),
                    const SizedBox(width: DesignTokens.spacing4),
                    Text(
                      'chip.pledgeWarning'.tr(),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: AppTheme.downColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // 董監持股比例趨勢圖（至少 2 筆資料才顯示）
            if (insiderRatioHistory.length >= 2) ...[
              const SizedBox(height: DesignTokens.spacing12),
              Divider(
                height: 1,
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.3),
              ),
              const SizedBox(height: DesignTokens.spacing8),
              Text(
                'chip.insiderRatioTrend'.tr(),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: DesignTokens.spacing4),
              MiniTrendChart(
                dataPoints: insiderRatioHistory,
                height: 56,
                // 文字/圖形物件對比度一律走主題色，不得直接套用
                // CategoryColors.neutral——見 institutional_flow_chart.dart
                // 的 _FlowItem.label 同一手法：淺色主題 onSurfaceVariant
                // (#666680) 對本卡片白底 5.56:1，深色主題與 neutral 同值
                // (#A1A1AA) 視覺零變化。fillColor 維持 neutral，純裝飾用途
                // （8% alpha 面積填色）不承載資訊，不適用 WCAG 門檻。
                lineColor: theme.colorScheme.onSurfaceVariant,
                fillColor: CategoryColors.neutral.withValues(alpha: 0.08),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
