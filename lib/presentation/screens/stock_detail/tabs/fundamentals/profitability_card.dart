import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/core/utils/number_formatter.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';

/// 單一獲利指標的資料容器（標籤 + 百分比值）。[asOf] 非 null 時在名稱下面
/// 標這一格自己的資料日期。
class ProfitMetric {
  const ProfitMetric(this.label, this.value, {this.asOf});
  final String label;
  final double value;
  final DataAsOf? asOf;
}

/// 顯示關鍵獲利指標卡片（毛利率、營業利益率、淨利率、ROE），
/// 以水平排列呈現。
class ProfitabilityCard extends StatelessWidget {
  const ProfitabilityCard({
    super.key,
    required this.metrics,
    this.quarter,
    this.roeQuarter,
  });

  final Map<String, double> metrics;

  /// 損益表那一季，標在標題同一行右側；卡片只剩 ROE 且 [roeQuarter] 非 null
  /// 時改標 [roeQuarter]
  final DataAsOf? quarter;

  /// ROE 與損益表不同季時 ROE 那一季，標在 ROE 那一格的名稱下面；
  /// 同一季時傳 null。三個比率都沒畫、卡片只剩 ROE 時改標在標題
  final DataAsOf? roeQuarter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final items = <ProfitMetric>[];
    final revenue = metrics['Revenue'];

    // 毛利率 = GrossProfit / Revenue × 100
    if (metrics.containsKey('GrossProfit') && revenue != null && revenue != 0) {
      items.add(
        ProfitMetric(
          'stockDetail.grossMargin'.tr(),
          metrics['GrossProfit']! / revenue * 100,
        ),
      );
    }
    // 營業利益率 = OperatingIncome / Revenue × 100
    if (metrics.containsKey('OperatingIncome') &&
        revenue != null &&
        revenue != 0) {
      items.add(
        ProfitMetric(
          'stockDetail.operatingMargin'.tr(),
          metrics['OperatingIncome']! / revenue * 100,
        ),
      );
    }
    // 稅後淨利率 = IncomeAfterTaxes / Revenue × 100
    // **2026-06-20 修正**：原 'NetIncome' 幻影字串（DB 0 筆）→ 淨利率永遠不顯示。
    if (metrics.containsKey('IncomeAfterTaxes') &&
        revenue != null &&
        revenue != 0) {
      items.add(
        ProfitMetric(
          'stockDetail.netMargin'.tr(),
          metrics['IncomeAfterTaxes']! / revenue * 100,
        ),
      );
    }
    // 三個比率都沒畫（例如最新一季沒有營收）時卡片裡只有 ROE 的數字，
    // 標題改標 ROE 那一季，ROE 那一格不另標
    final onlyRoe = items.isEmpty;
    final titleQuarter = onlyRoe ? roeQuarter ?? quarter : quarter;
    if (metrics.containsKey('ROE')) {
      items.add(
        ProfitMetric(
          'stockDetail.roe'.tr(),
          metrics['ROE']!,
          asOf: onlyRoe ? null : roeQuarter,
        ),
      );
    }

    if (items.isEmpty) return const SizedBox.shrink();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(DesignTokens.spacing12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    // 三個比率是單季；ROE 是近四季，只剩它時不寫單季
                    (onlyRoe
                            ? 'stockDetail.profitability'
                            : 'stockDetail.quarterlyProfitability')
                        .tr(),
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (titleQuarter case final q?) ...[
                  const SizedBox(width: DesignTokens.spacing8),
                  DataAsOfLabel(q),
                ],
              ],
            ),
            const SizedBox(height: DesignTokens.spacing12),
            Row(
              // 靠上對齊：ROE 那一格多一行季別時，各格名稱仍在同一行
              crossAxisAlignment: CrossAxisAlignment.start,
              children: items.map((m) {
                // 依顯示精度（1 位）捨入後判方向並統一配色與文字：
                // 平盤/微負值（-0.004→0.0%）中性色、且不出現 -0.0% 負零。
                final rounded = AppNumberFormat.roundForDisplay(m.value, 1);
                final displayValue = rounded == 0 ? 0.0 : m.value;
                return Expanded(
                  child: Column(
                    children: [
                      Text(
                        m.label,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (m.asOf case final asOf?) DataAsOfLabel(asOf),
                      const SizedBox(height: DesignTokens.spacing4),
                      Text(
                        '${displayValue.toStringAsFixed(1)}%',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: AppTheme.getPriceColor(
                            rounded,
                            theme.brightness,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }
}
