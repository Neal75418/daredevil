import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/widgets/api_rate_limit_dialog.dart';

import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  // 載入真實翻譯：對不到的 key 會原樣顯示在對話框上
  testWidgets('限流對話框顯示標題、說明與按鈕的文字，按下按鈕關閉', (tester) async {
    await tester.pumpWidget(
      buildProviderTestApp(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showApiRateLimitDialog(context),
            child: const Text('open'),
          ),
        ),
        zhTranslations: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('API 流量限制'), findsOneWidget);
    expect(
      find.text(
        'TWSE／TPEx 資料源因短時間密集請求被暫時限流。\n\n'
        '通常稍候幾分鐘即自動恢復，請稍後再同步一次。',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('我知道了'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
