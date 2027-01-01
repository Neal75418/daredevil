// 注意、處置家數以真實英文翻譯驗文字。翻譯會留在全域，所以放在獨立檔案
// （見 buildProviderTestApp 的說明）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/providers/market_overview_provider.dart';
import 'package:daredevil/presentation/widgets/market_dashboard/chip_anomaly_row.dart';

import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(setupTestLocalization);

  testWidgets('英文：標題列寫「Attention: 3」「Disposal: 12」，360 寬不溢出', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      buildProviderTestApp(
        const Scaffold(
          body: ChipAnomalyRow(
            anomalies: [],
            warningCounts: WarningCounts(attention: 3, disposal: 12),
          ),
        ),
        enTranslations: true,
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Attention: 3'), findsOneWidget);
    expect(find.text('Disposal: 12'), findsOneWidget);
  });
}
