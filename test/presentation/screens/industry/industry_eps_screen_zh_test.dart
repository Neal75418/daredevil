import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/screens/industry/industry_eps_screen.dart';

import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

class _MockTpexClient extends Mock implements TpexClient {}

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  Future<void> pumpScreen(
    WidgetTester tester,
    List<({int year, int quarter})> quarters,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = _MockTpexClient();
    when(client.getIndustryEps).thenAnswer(
      (_) async => [
        for (final (i, q) in quarters.indexed)
          TpexIndustryEps(
            symbol: '${3100 + i}',
            companyName: '名$i',
            industry: '半導體業',
            year: q.year,
            quarter: q.quarter,
            eps: 1.0 + i,
            revenue: 0,
            operatingProfit: 0,
            netIncome: 0,
          ),
      ],
    );
    await tester.pumpWidget(
      buildProviderTestApp(
        const IndustryEpsScreen(),
        zhTranslations: true,
        overrides: [tpexClientProvider.overrideWithValue(client)],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('3100'), findsOneWidget, reason: '前提：清單有畫出來');
  }

  /// 標題列上的文字
  List<String> barTexts(WidgetTester tester) => [
    for (final t in tester.widgetList<Text>(
      find.descendant(of: find.byType(AppBar), matching: find.byType(Text)),
    ))
      t.data!,
  ];

  /// 卸載畫面、讓 provider 的保活計時器跑完
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: ApiConfig.keepAliveMin));
  }

  testWidgets('季別寫在標題正下方、只寫一次，沒有開頁時間', (tester) async {
    await pumpScreen(tester, [
      (year: 2026, quarter: 3),
      (year: 2026, quarter: 3),
    ]);

    expect(barTexts(tester), ['產業 EPS 排名', '2026 年 Q3']);
    final title = tester.getRect(find.text('產業 EPS 排名'));
    final quarter = tester.getRect(find.text('2026 年 Q3'));
    expect(quarter.top, greaterThanOrEqualTo(title.bottom));
    expect(quarter.left, title.left);

    await unmount(tester);
  });

  testWidgets('各列季別不一致時不寫季別', (tester) async {
    await pumpScreen(tester, [
      (year: 2026, quarter: 3),
      (year: 2026, quarter: 2),
    ]);
    expect(barTexts(tester), ['產業 EPS 排名']);
    await unmount(tester);
  });

  testWidgets('同一季、不同年也不寫季別', (tester) async {
    await pumpScreen(tester, [
      (year: 2026, quarter: 3),
      (year: 2025, quarter: 3),
    ]);
    expect(barTexts(tester), ['產業 EPS 排名']);
    await unmount(tester);
  });
}
