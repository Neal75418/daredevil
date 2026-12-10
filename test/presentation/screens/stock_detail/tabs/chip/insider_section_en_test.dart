import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/insider_section.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';

import '../../../../../helpers/provider_test_helpers.dart';
import '../../../../../helpers/widget_test_helpers.dart';

/// 董監區塊「較上月」的單位（載入真實英文翻譯；翻譯寫入全域，所以獨立一檔）：
/// 增減的單位是股，滿 1 張換算成張，不到 1 張顯示股數
void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  Future<void> pumpWithChange(WidgetTester tester, double sharesChange) async {
    tester.view.physicalSize = const Size(5000, 4000);
    addTearDown(() => tester.view.resetPhysicalSize());
    await tester.pumpWidget(
      buildProviderTestApp(
        SingleChildScrollView(
          child: InsiderSection(
            asOf: AsOfContext(
              basis: DateTime(2026, 12, 9),
              now: DateTime(2026, 12, 9, 10),
              showRocYear: false,
            ),
            history: [
              InsiderHoldingEntry(
                symbol: '2330',
                dataYear: 2026,
                dataMonth: 10,
                date: DateTime(2026, 11, 18),
                insiderRatio: 15.0,
                pledgeRatio: 5.0,
                sharesChange: sharesChange,
                sharesIssued: 1000000000,
              ),
            ],
          ),
        ),
        enTranslations: true,
      ),
    );
    // 翻譯載入後區塊才建立，標題進場動畫要再推進
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('−12,000 股 → -12 lots', (tester) async {
    await pumpWithChange(tester, -12000);
    expect(find.text('vs. Prior Month'), findsOneWidget);
    expect(find.text('-12 lots'), findsOneWidget);
  });

  testWidgets('不到 1 張：+500 股 → +500 shares', (tester) async {
    await pumpWithChange(tester, 500);
    expect(find.text('+500 shares'), findsOneWidget);
  });

  testWidgets('+5,505,803 股 → +5.5K lots', (tester) async {
    await pumpWithChange(tester, 5505803);
    expect(find.text('+5.5K lots'), findsOneWidget);
  });
}
