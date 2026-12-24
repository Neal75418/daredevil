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
        zhTranslations: true,
      ),
    );
    await tester.pump();
  }

  testWidgets('一個市場', (tester) async {
    await pump(tester, {MarketCode.twse});
    expect(find.text('上市法人未到，上市股的法人買賣訊號還不完整'), findsOneWidget);
  });

  testWidgets('兩個市場：固定先上市後上櫃', (tester) async {
    await pump(tester, {MarketCode.tpex, MarketCode.twse});
    expect(find.text('上市、上櫃法人未到，上市、上櫃股的法人買賣訊號還不完整'), findsOneWidget);
  });

  testWidgets('都到了 → 不佔位置', (tester) async {
    await pump(tester, const {});
    expect(find.byType(Text), findsNothing);
    expect(find.byType(Icon), findsNothing);
    expect(tester.getSize(find.byType(InstitutionalPendingNote)).height, 0);
  });
}
