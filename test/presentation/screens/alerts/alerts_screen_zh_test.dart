// 每檔有幾個提醒、沒有提醒時的說明，要比對翻譯後的字。翻譯會留在全域，所以
// 放在獨立檔案（見 buildProviderTestApp 的說明）。
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/providers/price_alert_provider.dart';
import 'package:daredevil/presentation/screens/alerts/alerts_screen.dart';

import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

class _Alerts extends PriceAlertNotifier {
  _Alerts(this.alerts);

  final List<PriceAlertEntry> alerts;

  @override
  PriceAlertState build() => PriceAlertState(alerts: alerts);

  @override
  Future<void> loadAlerts() async {}
}

void main() {
  setUpAll(setupTestLocalization);

  Future<void> openPage(
    WidgetTester tester,
    List<PriceAlertEntry> alerts, {
    bool english = false,
  }) async {
    await tester.pumpWidget(
      buildProviderTestApp(
        const AlertsScreen(),
        overrides: [priceAlertProvider.overrideWith(() => _Alerts(alerts))],
        zhTranslations: !english,
        enTranslations: english,
      ),
    );
    // 空狀態有循環動畫，pumpAndSettle 等不到靜止
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  for (final (english, text) in [(false, '2 個提醒'), (true, 'Alerts: 2')]) {
    testWidgets('${english ? '英文' : '中文'}：一檔有兩個提醒，標題列寫「$text」', (tester) async {
      await openPage(tester, [
        for (final id in [1, 2])
          PriceAlertEntry(
            id: id,
            symbol: '2330',
            alertType: 'ABOVE',
            targetValue: 900.0 + id,
            isActive: true,
            createdAt: DateTime(2026, 2, 13),
          ),
      ], english: english);

      expect(find.text(text), findsOneWidget);
    });
  }

  testWidgets('沒有提醒：說明指的是這一頁標題列的「＋」，不提個股頁才有的按鈕', (tester) async {
    await openPage(tester, []);

    expect(find.text('按右上角的「＋」新增，或到個股頁的「提醒」分頁設定'), findsOneWidget);
    expect(find.byTooltip('新增提醒'), findsOneWidget);
  });
}
