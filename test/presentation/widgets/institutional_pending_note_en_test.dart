import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/presentation/widgets/institutional_pending_note.dart';

import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

// 真實翻譯寫入全域 Localization.instance，中英各自獨立成檔
void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  Future<void> pump(WidgetTester tester, Set<String> markets) async {
    await tester.pumpWidget(
      buildProviderTestApp(
        Scaffold(body: InstitutionalPendingNote(markets: markets)),
        overrides: const [],
        enTranslations: true,
      ),
    );
    await tester.pump();
  }

  testWidgets('一個市場', (tester) async {
    await pump(tester, {MarketCode.twse});
    expect(
      find.text(
        'TWSE institutional data not in yet; institutional signals for TWSE stocks are incomplete',
      ),
      findsOneWidget,
    );
  });

  testWidgets('兩個市場：固定先上市後上櫃', (tester) async {
    await pump(tester, {MarketCode.tpex, MarketCode.twse});
    expect(
      find.text(
        'TWSE, TPEx institutional data not in yet; institutional signals for TWSE, TPEx stocks are incomplete',
      ),
      findsOneWidget,
    );
  });

  testWidgets('都到了 → 不佔位置', (tester) async {
    await pump(tester, const {});
    expect(find.byType(Text), findsNothing);
    expect(find.byType(Icon), findsNothing);
    expect(tester.getSize(find.byType(InstitutionalPendingNote)).height, 0);
  });
}
