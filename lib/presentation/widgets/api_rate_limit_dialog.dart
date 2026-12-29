import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// 顯示流量限制對話框。
///
/// 不寫是哪個來源：證交所、櫃買與集保被限流都可能跳。密集請求觸發的限流稍候即恢復。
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
