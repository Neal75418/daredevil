import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daredevil/app/legacy_api_token_cleanup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// 安全儲存區收到的刪除；[failure] 有值時刪除失敗
  late List<({String key, Map<Object?, Object?> options})> deleted;
  PlatformException? failure;

  setUp(() {
    deleted = [];
    failure = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'delete', reason: '只該刪除，不該讀寫安全儲存區');
      if (failure case final e?) throw e;
      final args = call.arguments as Map<Object?, Object?>;
      deleted.add((
        key: args['key']! as String,
        options: args['options']! as Map<Object?, Object?>,
      ));
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('清掉安全儲存區與 SharedPreferences 裡的舊 token 與配額紀錄，其他設定不動', () async {
    SharedPreferences.setMockInitialValues({
      'finmind_token_fallback': 'legacy-token',
      'finmind_api_token': 'older-legacy-token',
      'api_budget_state_v1': '{}',
      'other_setting': 'keep',
    });

    await purgeLegacyApiToken();

    expect(deleted.map((d) => d.key), ['finmind_api_token', 'finmind_token']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {'other_setting', 'legacy_api_token_purged'});
    expect(prefs.getString('other_setting'), 'keep');
  });

  test('清過一次之後不再碰安全儲存區', () async {
    SharedPreferences.setMockInitialValues({});

    await purgeLegacyApiToken();
    final first = deleted.length;
    await purgeLegacyApiToken();

    expect(first, isPositive);
    expect(deleted, hasLength(first));
  });

  test('刪除失敗：不丟例外，下次啟動再試', () async {
    SharedPreferences.setMockInitialValues({
      'finmind_token_fallback': 'legacy-token',
    });
    // errSecInteractionNotAllowed：裝置鎖定中
    failure = PlatformException(
      code: 'Unexpected security result code',
      details: -25308,
    );

    await purgeLegacyApiToken();

    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.containsKey('finmind_token_fallback'),
      isFalse,
      reason: '未加密的那份不必等安全儲存區',
    );

    failure = null;
    await purgeLegacyApiToken();
    expect(deleted.map((d) => d.key), contains('finmind_api_token'));
  });

  test('沒有鑰匙圈權限的建置：當初也寫不進去，清完偏好設定就算完成', () async {
    SharedPreferences.setMockInitialValues({
      'finmind_api_token': 'legacy-token',
    });
    failure = PlatformException(
      code: 'Unexpected security result code',
      details: -34018,
    );

    await purgeLegacyApiToken();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {'legacy_api_token_purged'});
  });

  test('🚨 macOS 刪除時指定預設的鑰匙圈，跟舊版實際寫入時同一個', () async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await purgeLegacyApiToken();

    expect(
      deleted.map((d) => d.options['usesDataProtectionKeychain']),
      everyElement('true'),
    );
    expect(deleted, isNotEmpty);
  });

  test('main.dart 啟動時呼叫清除，而且不等它', () {
    // main() 依賴整套外掛，測試裡跑不起來；改讀原始碼確認接線還在
    expect(
      File('lib/main.dart').readAsStringSync(),
      contains('\n  unawaited(purgeLegacyApiToken());\n'),
    );
  });
}
