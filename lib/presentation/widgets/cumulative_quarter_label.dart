import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:daredevil/core/utils/taiwan_date_formatter.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';

/// 標題下面的季別小字，給數字是年初到當季累計的畫面：「115 年 Q1–Q3 累計」。
/// 個股頁的財報是單季，同一檔的數字不同。
///
/// Q1 的累計就是單季，只寫「115 年 Q1」。
class CumulativeQuarterLabel extends ConsumerWidget {
  const CumulativeQuarterLabel({
    super.key,
    required this.year,
    required this.quarter,
  });

  /// 西元年度
  final int year;

  /// 季別 1~4
  final int quarter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final showROCYear = ref.watch(
      settingsProvider.select((s) => s.showROCYear),
    );
    return Text(
      (quarter == 1
              ? 'quarterlyOverview.quarterLabel'
              : 'quarterlyOverview.cumulativeQuarterLabel')
          .tr(
            namedArgs: {
              'year':
                  '${TaiwanDateFormatter.displayYear(year, roc: showROCYear)}',
              'quarter': '$quarter',
            },
          ),
      style: theme.textTheme.labelSmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}
