// 兩支 launchd 排程發 macOS 通知用。
//
// 純 Dart 鐵律：import 閉包不得含 flutter／easy_localization（守門：
// test/tool/tool_chain_pure_dart_test.dart），所以不能用
// flutter_local_notifications，改用 macOS 內建的 osascript。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';

typedef SendNotification =
    Future<bool> Function({required String title, required String body});

/// 發一則通知，回傳 osascript 有沒有接受。
///
/// 接受不等於使用者看到：被專注模式或系統設定擋掉時 osascript 一樣回 0。
Future<bool> sendMacNotification({
  required String title,
  required String body,
}) async {
  return succeeds('osascript', [
    '-e',
    notificationScript(title: title, body: body),
  ]);
}

/// 跑一個指令，回傳有沒有成功結束。
///
/// 超過 [limit] 就殺掉、算失敗。只是不再等它的話，它之後恢復了還是會跳通知，而
/// 提醒已經放回去、下一輪又送一次。
@visibleForTesting
Future<bool> succeeds(
  String executable,
  List<String> arguments, {
  Duration limit = const Duration(seconds: 30),
}) async {
  final process = await Process.start(executable, arguments);
  unawaited(process.stdin.close());
  unawaited(process.stdout.drain<void>());
  // 不合法的位元組照收：成功或被殺掉時沒有人等 error，它拋的例外接不住
  final error = process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  var killed = false;
  final timer = Timer(limit, () {
    killed = process.kill(ProcessSignal.sigkill);
  });
  final code = await process.exitCode;
  timer.cancel();
  if (code == 0) return true;
  stderr.writeln(
    '[mac_notification] $executable 失敗: '
    '${killed ? '超過 ${limit.inSeconds} 秒沒有結束' : await error}',
  );
  return false;
}

/// osascript 能不能用。要在認領提醒之前問：認領完才發現叫不出來，就得一筆筆
/// 放回去。
Future<bool> macNotificationWorks() async {
  try {
    return await succeeds('osascript', ['-e', 'return 1']);
  } catch (_) {
    return false;
  }
}

/// 通知文字來自使用者寫的備註與外部 API，引號、反斜線要轉義，換行換成空白。
@visibleForTesting
String notificationScript({required String title, required String body}) {
  String quoted(String s) {
    final escaped = s
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\n', ' ')
        .replaceAll('\r', ' ');
    return '"$escaped"';
  }

  return 'display notification ${quoted(body)} '
      'with title "Daredevil" subtitle ${quoted(title)}';
}
