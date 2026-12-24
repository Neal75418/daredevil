import 'package:flutter/material.dart';

import 'package:daredevil/core/l10n/app_strings.dart';
import 'package:daredevil/core/theme/design_tokens.dart';

/// 一行提示：[markets] 的法人還沒到，那些市場的法人買賣訊號還不完整
///
/// 上市法人比上櫃晚公布，每個交易日下午都會有一段時間這樣，所以用次要文字、
/// 不用警示色。[markets] 是空集合時不佔位置。
class InstitutionalPendingNote extends StatelessWidget {
  const InstitutionalPendingNote({super.key, required this.markets});

  final Set<String> markets;

  @override
  Widget build(BuildContext context) {
    if (markets.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(top: DesignTokens.spacing4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.schedule, size: 14, color: color),
          const SizedBox(width: DesignTokens.spacing4),
          Flexible(
            child: Text(
              S.institutionalPending(markets),
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}
