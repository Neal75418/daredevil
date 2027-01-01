// 持股卡片的股數以真實翻譯驗「數字＋單位」。翻譯會留在全域，所以放在獨立檔案
// （見 buildProviderTestApp 的說明）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/providers/portfolio_provider.dart';
import 'package:daredevil/presentation/screens/portfolio/widgets/position_card.dart';

import '../../../../helpers/provider_test_helpers.dart';
import '../../../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(setupTestLocalization);

  for (final (english, quantity, text) in [
    (false, 15.0, '15 股'),
    (false, 21249.0, '21,249 股'),
    (true, 21249.0, '21,249 shares'),
  ]) {
    testWidgets('${english ? '英文' : '中文'} $quantity 股寫「$text」', (tester) async {
      await tester.pumpWidget(
        buildProviderTestApp(
          Scaffold(
            body: PositionCard(
              position: PortfolioPositionData(
                symbol: '2330',
                stockName: '台積電',
                quantity: quantity,
                avgCost: 500,
                realizedPnl: 0,
                totalDividendReceived: 0,
                currentPrice: 500,
              ),
              onTap: () {},
            ),
          ),
          zhTranslations: !english,
          enTranslations: english,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(text), findsOneWidget);
    });
  }
}
