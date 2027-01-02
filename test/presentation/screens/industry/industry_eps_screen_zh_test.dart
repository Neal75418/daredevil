import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/screens/industry/industry_eps_screen.dart';

import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

class _MockTpexClient extends Mock implements TpexClient {}

String _shortEnough(int index) => '名$index';

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting());
  tearDown(() => db.close());

  Future<void> pumpScreen(
    WidgetTester tester,
    List<({int year, int quarter})> quarters, {
    String Function(int index) companyName = _shortEnough,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = _MockTpexClient();
    when(client.getIndustryEps).thenAnswer(
      (_) async => [
        for (final (i, q) in quarters.indexed)
          TpexIndustryEps(
            symbol: '${3100 + i}',
            companyName: companyName(i),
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
        database: db,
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

    expect(barTexts(tester), ['產業 EPS 排名', '115 年 Q1–Q3 累計']);
    final title = tester.getRect(find.text('產業 EPS 排名'));
    final quarter = tester.getRect(find.text('115 年 Q1–Q3 累計'));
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
    expect(find.text('累計 EPS'), findsOneWidget, reason: '欄名不受影響');
    expect(find.text('累計淨利'), findsOneWidget, reason: '欄名不受影響');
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

  /// 官方給的是公司全名：第一檔在股票清單裡、第二檔不在
  String fullName(int i) => ['穩懋半導體股份有限公司', '新掛牌股份有限公司'][i];

  Future<void> addStock() => db.upsertStocks([
    StockMasterCompanion.insert(symbol: '3100', name: '穩懋', market: 'TPEx'),
  ]);

  const oneQuarter = [(year: 2026, quarter: 3), (year: 2026, quarter: 3)];

  testWidgets('股名寫簡稱；股票清單沒有的寫公司全名', (tester) async {
    await addStock();
    await pumpScreen(tester, oneQuarter, companyName: fullName);

    expect(find.text('穩懋'), findsOneWidget);
    expect(find.text('穩懋半導體股份有限公司'), findsNothing);
    expect(find.text('新掛牌股份有限公司'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('選了產業之後還是寫簡稱', (tester) async {
    await addStock();
    await pumpScreen(tester, oneQuarter, companyName: fullName);

    await tester.tap(find.widgetWithText(FilterChip, '半導體業'));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<FilterChip>(find.widgetWithText(FilterChip, '半導體業'))
          .selected,
      isTrue,
    );
    expect(find.text('穩懋'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('讀不到股票清單時照樣列出排名、寫公司全名，不顯示錯誤', (tester) async {
    await addStock();
    await db.customStatement('ALTER TABLE stock_master RENAME TO gone');
    await pumpScreen(tester, oneQuarter, companyName: fullName);

    expect(find.text('穩懋半導體股份有限公司'), findsOneWidget);
    expect(find.text('新掛牌股份有限公司'), findsOneWidget);
    expect(find.byType(MaterialBanner), findsNothing);

    await unmount(tester);
  });
}
