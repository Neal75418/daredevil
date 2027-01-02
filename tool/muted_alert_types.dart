// 排程讀 App 設定頁的通知開關。
//
// App 用 shared_preferences 存，那是 flutter plugin、排程不能用；macOS 上它存成
// 容器裡的 plist，這裡直接讀那個檔。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:daredevil/domain/services/alert/alert_notification_settings.dart';
import 'package:meta/meta.dart';

/// 關掉通知的提醒種類。[readable] 是 false 時設定讀不到，`types` 是空的。
typedef MutedAlertTypes = ({Set<String> types, bool readable});

/// 讀 [plistPath]；檔案不存在＝從沒改過設定，兩個開關都是開的。
Future<MutedAlertTypes> readMutedAlertTypes(String plistPath) async {
  try {
    final file = File(plistPath);
    if (!file.existsSync()) return (types: const <String>{}, readable: true);
    // 自己讀檔、從 stdin 餵：檔案在 App 的容器裡，macOS 的讀取授權認的是這支
    // 程式的簽章（見 ops/launchd/install.sh）
    final plutil = await Process.start('plutil', [
      '-convert',
      'xml1',
      '-o',
      '-',
      '-',
    ]);
    unawaited(plutil.stderr.drain<void>());
    plutil.stdin.add(await file.readAsBytes());
    await plutil.stdin.close();
    // 內容壞掉時 plutil 不是什麼都沒輸出，就是轉出一個字串，下一行都會拋
    final xml = await plutil.stdout.transform(utf8.decoder).join();
    return (types: parseMutedAlertTypes(xml), readable: true);
  } catch (e) {
    stderr.writeln('[muted_alert_types] 讀不到 App 的通知設定: $e');
    return (types: const <String>{}, readable: false);
  }
}

/// 從 XML 格式的 plist 找兩個開關；沒有這個 key＝沒改過、是開的。
@visibleForTesting
Set<String> parseMutedAlertTypes(String xml) {
  // 從沒改過設定的是空的 `<dict/>`
  if (!xml.contains('<dict')) throw const FormatException('不是設定檔');
  // shared_preferences 存檔時自己在 key 前面加 `flutter.`
  bool isOn(String key) => !RegExp(
    '<key>${RegExp.escape('flutter.$key')}</key>\\s*<false/>',
  ).hasMatch(xml);
  return AlertNotificationSettings.mutedTypes(
    insider: isOn(AlertNotificationSettings.insiderKey),
    disposalUrgent: isOn(AlertNotificationSettings.disposalUrgentKey),
  );
}
