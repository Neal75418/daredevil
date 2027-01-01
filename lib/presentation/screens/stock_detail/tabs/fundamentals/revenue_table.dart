import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/core/utils/localized_number_format.dart';
import 'package:daredevil/core/utils/taiwan_date_formatter.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/revenue_stats.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/fundamentals/fundamentals_helpers.dart';

/// 顯示近 12 個月營收資料表，附月增率與年增率成長標章。
class RevenueTable extends StatelessWidget {
  const RevenueTable({
    super.key,
    required this.revenues,
    required this.showROCYear,
  });

  final List<MonthlyRevenueEntry> revenues;
  final bool showROCYear;

  // 各欄的比例照 360 寬手機上需要的寬度分（表格只剩 264）：年月「2026/11」
  // 52、營收「9999.9萬」57、三位數成長率連標章 70
  static const _monthFlex = 9;
  static const _amountFlex = 10;
  static const _growthFlex = 12;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // Sort by date descending and take last 12
    final sortedData = List<MonthlyRevenueEntry>.from(revenues)
      ..sort((a, b) {
        final yearCompare = b.revenueYear.compareTo(a.revenueYear);
        if (yearCompare != 0) return yearCompare;
        return b.revenueMonth.compareTo(a.revenueMonth);
      });
    final displayData = sortedData.take(12).toList();

    // 使用者選股法則 L2 門檻：「年增 > 30%，取近 3 月均值防單月雜訊」。
    // 不足三月或缺值時為 null（不顯示，不硬湊）。
    final avg3m = yoy3mAvg([
      for (final r in revenues)
        (year: r.revenueYear, month: r.revenueMonth, yoy: r.yoyGrowth),
    ]);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(DesignTokens.spacing12),
        child: Column(
          children: [
            if (avg3m != null) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'stockDetail.revenueYoY3mAvg'.tr(),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  // 沿用表格同款 growth badge（round-then-sign／平盤中性色）
                  Expanded(child: buildGrowthBadge(context, avg3m)),
                ],
              ),
              const SizedBox(height: DesignTokens.spacing8),
            ],
            buildTableHeader(context, [
              buildHeaderCell(
                context,
                'stockDetail.revenueMonth'.tr(),
                flex: _monthFlex,
              ),
              buildHeaderCell(
                context,
                'stockDetail.revenueAmount'.tr(),
                flex: _amountFlex,
                textAlign: TextAlign.end,
              ),
              buildHeaderCell(
                context,
                'stockDetail.revenueMoM'.tr(),
                flex: _growthFlex,
                textAlign: TextAlign.end,
              ),
              buildHeaderCell(
                context,
                'stockDetail.revenueYoY'.tr(),
                flex: _growthFlex,
                textAlign: TextAlign.end,
              ),
            ]),
            const SizedBox(height: DesignTokens.spacing8),
            ...displayData.asMap().entries.map((entry) {
              final index = entry.key;
              final rev = entry.value;

              return buildTableDataRow(context, index, [
                Expanded(
                  flex: _monthFlex,
                  child: buildFigure(
                    showROCYear
                        ? TaiwanDateFormatter.formatYearMonth(
                            rev.revenueYear,
                            rev.revenueMonth,
                          )
                        : '${rev.revenueYear}/${rev.revenueMonth.toString().padLeft(2, '0')}',
                    alignment: Alignment.centerLeft,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: index == 0
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                ),
                Expanded(
                  flex: _amountFlex,
                  child: buildFigure(
                    formatRevenueThousands(
                      rev.revenue,
                      Localizations.localeOf(context),
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Expanded(
                  flex: _growthFlex,
                  child: buildGrowthBadge(context, rev.momGrowth),
                ),
                Expanded(
                  flex: _growthFlex,
                  child: buildGrowthBadge(context, rev.yoyGrowth),
                ),
              ]);
            }),
          ],
        ),
      ),
    );
  }
}

/// [revenue] 單位為**千元**（見 `MonthlyRevenue.revenue` 的欄位註解）。
///
/// 千元 → 億元 要 ÷100,000；千元 → 萬元 要 **÷10**（曾誤寫成 ÷10,000，
/// 使該區間的數字小 1000 倍：99,976 千元（約 1 億）顯示成「10.0萬」。
/// 破綻是交界處——R 從 99,999 走到 100,000，畫面從「10.0萬」跳成「1.0億」。
/// 實測 1,976 檔中有 465 檔的最新月營收落在該區間）。
///
/// 中文維持 億/萬/千 三級；其他語系走 [LocalizedNumberFormat.compactFromThousands]。
@visibleForTesting
String formatRevenueThousands(double revenue, Locale locale) {
  if (!LocalizedNumberFormat.usesChineseUnits(locale)) {
    return LocalizedNumberFormat.compactFromThousands(revenue, locale);
  }
  // 證券、投資公司的月營收可能是負的，分級看絕對值
  if (revenue.abs() >= 100000) {
    return '${(revenue / 100000).toStringAsFixed(1)}億';
  } else if (revenue.abs() >= 10000) {
    return '${(revenue / 10).toStringAsFixed(1)}萬';
  }
  return '${revenue.toStringAsFixed(0)}千';
}
