import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// 資料源流量限制的共用判斷與對話框。
///
/// TWSE/TPEx 的限流是密集請求觸發的瞬時反爬（redirect loop），稍候即恢復。

/// 是否為流量限制類錯誤（任一資料源）。
bool isRateLimitError(String e) =>
    e.contains('流量') ||
    e.contains('限流') ||
    e.contains('限制') ||
    e.contains('limit') ||
    e.contains('quota') ||
    e.contains('429');

/// 顯示流量限制對話框。
void showApiRateLimitDialog(BuildContext context) {
  showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: const Icon(
        Icons.warning_amber_rounded,
        color: Colors.orange,
        size: 48,
      ),
      title: Text('settings.rateLimitTitle'.tr()),
      content: Text('settings.rateLimitMessage'.tr()),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text('settings.rateLimitOk'.tr()),
        ),
      ],
    ),
  );
}
