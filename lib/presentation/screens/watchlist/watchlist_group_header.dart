import 'package:flutter/material.dart';

import 'package:daredevil/core/theme/design_tokens.dart';

/// 自選股分組標題 Widget
///
/// 顯示分組圖示、標題文字、及項目數量標籤；有 [onToggle] 時整列可點，
/// 用來收合或展開這一組。
class WatchlistGroupHeader extends StatelessWidget {
  const WatchlistGroupHeader({
    super.key,
    required this.icon,
    required this.title,
    required this.count,
    this.collapsed = false,
    this.onToggle,
  });

  final String icon;
  final String title;
  final int count;

  /// 這一組是不是收合著（決定箭頭方向與報讀的展開狀態）
  final bool collapsed;

  /// 點標題收合或展開；null＝不能點、不顯示箭頭
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onToggle = this.onToggle;

    final row = ConstrainedBox(
      // 可點與不可點同高：搜尋時標題變成不可點，清單不會跟著跳動
      constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Text(
              icon,
              style: const TextStyle(fontSize: DesignTokens.fontSizeLg),
            ),
            const SizedBox(width: 8),
            // 名稱太長就截斷，檔數緊跟在名稱後面、箭頭留在最右邊
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$count',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (onToggle != null)
              Icon(
                collapsed ? Icons.expand_more : Icons.expand_less,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
          ],
        ),
      ),
    );

    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: onToggle == null
          ? row
          : Semantics(
              button: true,
              expanded: !collapsed,
              child: InkWell(onTap: onToggle, child: row),
            ),
    );
  }
}
