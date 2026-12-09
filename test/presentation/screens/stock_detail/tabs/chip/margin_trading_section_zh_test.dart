import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/margin_trading_section.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';

import '../../../../../helpers/phone_layout_helpers.dart';
import '../../../../../helpers/provider_test_helpers.dart';
import '../../../../../helpers/widget_test_helpers.dart';

/// 融資區塊在窄螢幕加大字級時的資料日期標籤（載入真實中文翻譯；翻譯寫入
/// 全域，所以獨立一檔）
void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  testWidgets('360 寬、字級 2.0：標籤換到標題下一行、不溢位、報讀讀得到', (tester) async {
    applyPhoneScenario(
      tester,
      const PhoneScenario(
        '360×800、字級 2.0',
        Size(360, 800),
        dpr: 2,
        textScale: 2.0,
        paddingTop: 0,
        paddingBottom: 0,
      ),
    );
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(
      buildProviderTestApp(
        SingleChildScrollView(
          child: MarginTradingSection(
            asOf: AsOfContext(
              basis: DateTime(2026, 12, 9),
              now: DateTime(2026, 12, 9, 10),
              showRocYear: false,
            ),
            history: [
              MarginTradingEntry(
                symbol: '2330',
                date: DateTime(2026, 12, 8),
                marginBalance: 50000,
                shortBalance: 3000,
              ),
            ],
          ),
        ),
        zhTranslations: true,
      ),
    );
    // 翻譯載入後區塊才建立；區塊標題的進場動畫從下一個影格開始，跑完前
    // 透明度為 0、不在報讀範圍內，所以要再推進一次
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));

    expect(tester.takeException(), isNull);
    final label = find.text('12/8 資料');
    expect(label, findsOneWidget);
    expect(
      tester.getRect(label).top,
      greaterThanOrEqualTo(tester.getRect(find.text('融資融券')).bottom),
    );
    expect(find.bySemanticsLabel('12/8 資料'), findsOneWidget);
    semantics.dispose();
  });
}
