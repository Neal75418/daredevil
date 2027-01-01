import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/technical/ohlcv_card.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';

import '../../../../../helpers/provider_test_helpers.dart';
import '../../../../../helpers/widget_test_helpers.dart';

/// 開高低收卡標題的中文全文（載入真實翻譯；翻譯寫入全域，所以獨立一檔）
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
    bool showRocYear = false,
    double width = 1200,
  }) async {
    tester.view
      ..physicalSize = Size(width, 3000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      buildProviderTestApp(
        OhlcvCard(
          asOf: AsOfContext(basis: null, now: now, showRocYear: showRocYear),
          latestPrice: price(priceDate),
          priceChange: 1.2,
        ),
        zhTranslations: true,
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('價格是今天 → 今日交易', (tester) async {
    await pumpCard(
      tester,
      priceDate: DateTime(2026, 2, 19),
      now: DateTime(2026, 2, 19, 10),
    );
    expect(find.text('今日交易'), findsOneWidget);
  });

  testWidgets('價格是前一天 → 標題寫出日期', (tester) async {
    await pumpCard(
      tester,
      priceDate: DateTime(2026, 2, 18),
      now: DateTime(2026, 2, 19, 10),
    );
    expect(find.text('2/18 交易'), findsOneWidget);
    expect(find.text('今日交易'), findsNothing);
  });

  testWidgets('跨年＋民國年 → 寫民國年份', (tester) async {
    await pumpCard(
      tester,
      priceDate: DateTime(2026, 12, 31),
      now: DateTime(2027, 1, 4, 10),
      showRocYear: true,
    );
    expect(find.text('115/12/31 交易'), findsOneWidget);
  });

  /// 標題與漲跌的位置：[sameLine]＝漲跌在標題右邊、貼齊卡片內緣
  for (final (width, sameLine) in [(1200.0, true), (360.0, false)]) {
    testWidgets('寬 $width：漲跌${sameLine ? '在標題右邊' : '換到標題下一行'}', (tester) async {
      await pumpCard(
        tester,
        priceDate: DateTime(2026, 12, 31),
        now: DateTime(2027, 1, 4, 10),
        showRocYear: true,
        width: width,
      );

      final title = tester.getRect(find.text('115/12/31 交易'));
      final change = tester.getRect(find.textContaining('(+1.20%)'));
      final volume = tester.getRect(find.text('2.5萬張'));
      if (sameLine) {
        expect(change.center.dy, closeTo(title.center.dy, 1));
        // 標章的左右內距 8
        expect(change.right + 8, closeTo(volume.right, 0.5));
      } else {
        expect(change.top, greaterThan(title.bottom));
      }
    });
  }
}
