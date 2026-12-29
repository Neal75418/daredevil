import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/sentry_config.dart';
import 'package:daredevil/presentation/screens/onboarding/disclaimer_screen.dart';
import 'package:daredevil/presentation/screens/settings/settings_screen.dart';

/// 會送資料到 Sentry 的安裝檔：要寫明，而且同意之後才送
void main() {
  test('🚨 main.dart 讀回同意狀態之後才決定要不要啟動 Sentry', () {
    // main() 依賴整套外掛，測試裡跑不起來；改讀原始碼確認接線還在
    final source = File('lib/main.dart').readAsStringSync();
    // 同意狀態在 _prepare() 裡讀回
    final prepareStart = source.indexOf(
      '\nFuture<ProviderContainer> _prepare() async {\n',
    );
    final prepareEnd = source.indexOf('\n}\n', prepareStart);
    final readsConsent = source.indexOf(
      '\n  await initOnboardingStatus();\n',
      prepareStart,
    );
    // main() 等 _prepare() 做完，才看要不要啟動 Sentry
    final awaitsPrepare = source.indexOf('container = await _prepare();');
    final startsSentry = source.indexOf(
      '\n  if (reportsToSentry && isDisclaimerAccepted) {\n'
      '    await runWithErrorReporting(\n'
      '      init: (appRunner) => SentryFlutter.init(',
    );

    expect(prepareStart, isNonNegative);
    expect(readsConsent, inExclusiveRange(prepareStart, prepareEnd));
    expect(awaitsPrepare, isNonNegative);
    expect(startsSentry, greaterThan(awaitsPrepare));
    expect('SentryFlutter.init('.allMatches(source), hasLength(1));
    expect(
      '_prepare()'.allMatches(source),
      hasLength(2),
      reason: '定義與 main() 裡那一次',
    );
  });

  // v1 是還沒列出「會送什麼」時的同意；不會送的建置內容沒變，不用再問
  test('🚨 會送的安裝檔不認 v1 的同意，不會送的照舊認', () {
    expect(
      DisclaimerScreen.acceptedKey == 'disclaimer_accepted_v1',
      !reportsToSentry,
    );
  });

  test(
    '🚨 有給 DSN 的建置，免責聲明與「關於」預設都寫明會送出什麼',
    () {
      expect(
        (
          disclaimer: DisclaimerScreen(onAccept: () {}).sendsReports,
          about: const SettingsScreen().sendsReports,
        ),
        (disclaimer: true, about: true),
      );
    },
    skip: reportsToSentry ? false : '要帶 --dart-define=SENTRY_DSN=… 跑，CI 有一步',
  );
}
