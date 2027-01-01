import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/core/utils/number_formatter.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';
import 'package:daredevil/presentation/widgets/section_header.dart';

import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/chip_helpers.dart';

/// 股權分散：十五個持股級距由小到大，各佔多少比例；標題列標出報告日期與更新
/// 頻率（每週）。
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
          _buildLevels(context),
      ],
    );
  }

  Widget _buildLevels(BuildContext context) {
    final theme = Theme.of(context);
    final headerStyle = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    // 資料庫回來的不是照張數排（10-15 在 5-10 前面）
    final levels = [...distribution]
      ..sort((a, b) => _minLots(a.level).compareTo(_minLots(b.level)));

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(DesignTokens.spacing12),
        child: Table(
          // 級距與比例照最寬的那個字留寬度，剩下的給橫條
          columnWidths: const {
            0: IntrinsicColumnWidth(),
            1: FlexColumnWidth(),
            2: IntrinsicColumnWidth(),
          },
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: [
            TableRow(
              children: [
                _cell(Text('chip.distributionLots'.tr(), style: headerStyle)),
                const SizedBox.shrink(),
                _cell(
                  Text(
                    'chip.distributionPercent'.tr(),
                    textAlign: TextAlign.end,
                    style: headerStyle,
                  ),
                ),
              ],
            ),
            for (final entry in levels) _buildLevel(theme, entry),
          ],
        ),
      ),
    );
  }

  TableRow _buildLevel(ThemeData theme, HoldingDistributionEntry entry) {
    final pct = entry.percent ?? 0;
    return TableRow(
      children: [
        _cell(Text(_levelText(entry.level), style: theme.textTheme.bodySmall)),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: DesignTokens.spacing8,
          ),
          // 橫條自帶取整數的報讀值，跟右邊的比例重複又不一樣
          child: ExcludeSemantics(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: (pct / 100).clamp(0.0, 1.0),
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation<Color>(
                  pct > 20
                      ? theme.colorScheme.primary
                      : theme.colorScheme.primary.withValues(alpha: 0.6),
                ),
                minHeight: 12,
              ),
            ),
          ),
        ),
        _cell(
          Text(
            '${pct.toStringAsFixed(1)}%',
            textAlign: TextAlign.end,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  Widget _cell(Widget child) => Padding(
    padding: const EdgeInsets.symmetric(vertical: DesignTokens.spacing4),
    child: child,
  );

  static final _digits = RegExp(r'\d+');

  /// 級距的下限（張）：「400-600」是 400、「1000以上」是 1000
  static int _minLots(String level) =>
      int.tryParse(_digits.stringMatch(level) ?? '') ?? 0;

  /// 「800-1000」寫成「800-1,000」，「1000以上」依語系寫
  static String _levelText(String level) {
    String grouped(String s) => s.replaceAllMapped(
      _digits,
      (m) => AppNumberFormat.integer(double.parse(m[0]!)),
    );
    const above = '以上';
    return level.endsWith(above)
        ? 'chip.distributionAbove'.tr(
            namedArgs: {
              'lots': grouped(level.substring(0, level.length - above.length)),
            },
          )
        : grouped(level);
  }
}
