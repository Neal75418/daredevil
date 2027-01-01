import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/screens/short_sell/short_sell_ranking_screen.dart';

import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

class _MockTpexClient extends Mock implements TpexClient {}

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  /// 標題列上的文字，由上到下
  Future<List<String>> titleTexts(
    WidgetTester tester,
    List<DateTime?> dates,
  ) async {
    final client = _MockTpexClient();
    when(client.getShortSellRanking).thenAnswer(
      (_) async => [
        for (final (i, date) in dates.indexed)
          TpexShortSellRanking(
            date: date,
            rank: i + 1,
            symbol: '${6180 + i}',
            companyName: '名$i',
            previousBalance: 100,
            currentBalance: 200,
            shortSell: 100,
          ),
      ],
    );
    await tester.pumpWidget(
      buildProviderTestApp(
        const ShortSellRankingScreen(),
        overrides: [tpexClientProvider.overrideWithValue(client)],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('6180'), findsOneWidget, reason: '前提：清單有畫出來');
    return [
      for (final t in tester.widgetList<Text>(
        find.descendant(of: find.byType(AppBar), matching: find.byType(Text)),
      ))
        t.data!,
    ];
  }

  testWidgets('標題下寫資料日期，不是開頁時間', (tester) async {
    final day = DateTime(2026, 12, 31);
    expect(await titleTexts(tester, [day, day]), [
      'shortSell.title',
      '2026/12/31',
    ]);
  });

  testWidgets('各列日期不一致時不寫日期', (tester) async {
    expect(
      await titleTexts(tester, [
        DateTime(2026, 12, 31),
        DateTime(2026, 12, 30),
      ]),
      ['shortSell.title'],
    );
  });

  testWidgets('回應沒有日期時不寫日期', (tester) async {
    expect(await titleTexts(tester, [null, null]), ['shortSell.title']);
  });
}
