import 'package:flutter/material.dart';

import 'package:daredevil/core/theme/breakpoints.dart';
import 'package:daredevil/core/theme/design_tokens.dart';

/// 「股票名稱＋幾個靠右數字欄」表格的一列。
///
/// 寬版名稱在左、數字在右，欄寬由各 cell 自己決定。可用寬度小於
/// [Breakpoints.mobile] 時名稱獨占一行，數字在下一行等分整列的寬度（cell 自己的
/// 寬度不生效）：一般手機扣掉數字欄後，留給名稱的只剩幾十 px。
///
/// 標頭也用這個元件、不給 [name]，兩種寬度都會跟資料列對齊。
class StockTableRow extends StatelessWidget {
  const StockTableRow({
    super.key,
    this.leading,
    this.name,
    required this.cells,
    this.padding = const EdgeInsets.symmetric(
      horizontal: DesignTokens.spacing16,
      vertical: DesignTokens.spacing8,
    ),
  });

  /// 名稱前面的東西（例如名次）
  final Widget? leading;

  /// 通常是 [StockNameTags]；標頭沒有
  final Widget? name;

  final List<Widget> cells;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked = constraints.maxWidth < Breakpoints.mobile;
        final leading = this.leading;
        final name = this.name;
        final figures = [
          for (final (i, cell) in cells.indexed) ...[
            if (i > 0) const SizedBox(width: DesignTokens.spacing12),
            if (stacked) Expanded(child: cell) else cell,
          ],
        ];

        return Padding(
          padding: padding,
          child: !stacked
              ? Row(
                  children: [
                    ?leading,
                    Expanded(child: name ?? const SizedBox.shrink()),
                    ...figures,
                  ],
                )
              : name == null
              ? Row(children: figures)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        ?leading,
                        Expanded(child: name),
                      ],
                    ),
                    const SizedBox(height: DesignTokens.spacing4),
                    Row(children: figures),
                  ],
                ),
        );
      },
    );
  }
}

/// 代號、股名、自選星號與徽章；一行放不下時往下折，不截斷也不溢位
class StockNameTags extends StatelessWidget {
  const StockNameTags({
    super.key,
    required this.symbol,
    required this.name,
    required this.isWatched,
    this.badges = const [],
  });

  final String symbol;
  final String name;

  /// 在自選股裡：字加粗、後面加星號
  final bool isWatched;

  final List<Widget> badges;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      spacing: DesignTokens.spacing4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '$symbol $name',
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: isWatched ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        if (isWatched)
          Icon(Icons.star_rounded, size: 14, color: theme.colorScheme.primary),
        ...badges,
      ],
    );
  }
}
