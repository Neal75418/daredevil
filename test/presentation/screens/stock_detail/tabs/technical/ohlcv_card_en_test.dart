import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/technical/ohlcv_card.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';

import '../../../../../helpers/provider_test_helpers.dart';
import '../../../../../helpers/widget_test_helpers.dart';

/// 開高低收卡標題的英文全文（載入真實翻譯；翻譯寫入全域，所以獨立一檔）
void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  DailyPriceEntry price(DateTime date) => DailyPriceEntry(
    symbol: '2330',
    date: date,
    open: 575.0,
    high: 585.0,
    low: 572.0,
    close: 580.0,
    volume: 25000000,
  );

  Future<void> pumpCard(
    WidgetTester tester, {
    required DateTime priceDate,
    required DateTime now,
  }) async {
    tester.view.physicalSize = const Size(4000, 3000);
    addTearDown(() => tester.view.resetPhysicalSize());
    await tester.pumpWidget(
      buildProviderTestApp(
        OhlcvCard(
          asOf: AsOfContext(basis: null, now: now, showRocYear: false),
          latestPrice: price(priceDate),
          priceChange: 1.2,
        ),
        enTranslations: true,
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('價格是前一天 → Trading · 2/18', (tester) async {
    await pumpCard(
      tester,
      priceDate: DateTime(2026, 2, 18),
      now: DateTime(2026, 2, 19, 10),
    );
    expect(find.text('Trading · 2/18'), findsOneWidget);
  });

  testWidgets('跨年、西元年 → Trading · 2026/12/31', (tester) async {
    await pumpCard(
      tester,
      priceDate: DateTime(2026, 12, 31),
      now: DateTime(2027, 1, 4, 10),
    );
    expect(find.text('Trading · 2026/12/31'), findsOneWidget);
  });
}
