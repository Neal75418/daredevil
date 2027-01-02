import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/mac_notification.dart';

void main() {
  test('標題放副標、內文放本文', () {
    expect(
      notificationScript(title: '2330 台積電 RSI 超買', body: '目前價格 1085.00 元'),
      'display notification "目前價格 1085.00 元" '
      'with title "Daredevil" subtitle "2330 台積電 RSI 超買"',
    );
  });

  test('🚨 引號、反斜線、換行不會跑出字串外', () {
    expect(
      notificationScript(title: 'a"b\\c', body: 'x\ny\rz'),
      r'display notification "x y z" '
      r'with title "Daredevil" subtitle "a\"b\\c"',
    );
  });

  group('跑指令', () {
    test('結束碼 0 才算成功', () async {
      expect(await succeeds('sh', ['-c', 'exit 0']), isTrue);
      expect(await succeeds('sh', ['-c', 'echo x >&2; exit 3']), isFalse);
    });

    test('🚨 錯誤訊息不是 UTF-8 也不會讓整支程式停掉', () async {
      for (final (code, ok) in [(0, true), (2, false)]) {
        expect(
          await succeeds('sh', ['-c', "printf '\\377' >&2; exit $code"]),
          ok,
        );
      }
      await pumpEventQueue();
    });

    test('會讀輸入的指令不會一直等', () async {
      expect(
        await succeeds('cat', const [], limit: const Duration(seconds: 5)),
        isTrue,
      );
    });

    test('🚨 超過時限 → 算失敗，而且真的殺掉、之後不會再做完', () async {
      final dir = Directory.systemTemp.createTempSync('mac_notification');
      addTearDown(() => dir.deleteSync(recursive: true));
      final done = File('${dir.path}/done');

      expect(
        await succeeds('sh', [
          '-c',
          r'sleep 3; touch "$0"',
          done.path,
        ], limit: const Duration(milliseconds: 200)),
        isFalse,
      );
      await Future<void>.delayed(const Duration(milliseconds: 3500));
      expect(done.existsSync(), isFalse);
    });
  });
}
