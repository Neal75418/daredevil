import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/tdcc_client.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/distribution_section.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';

import '../../../../../helpers/provider_test_helpers.dart';
import '../../../../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  // 2330 在 2026/12/24 的比例，級距代碼 1～15
  const percents = [
    1.28, 3.58, 1.53, 0.86, 0.58, 0.75, 0.50, 0.36, //
    1.11, 1.12, 1.44, 1.07, 0.90, 0.75, 84.09,
  ];

  // 資料庫讀出來的順序：主鍵裡的級距是文字，照文字排
  final entries = [
    for (final (i, percent) in percents.indexed)
      HoldingDistributionEntry(
        symbol: '2330',
        date: DateTime(2026, 12, 24),
        level: TdccClient.levelCodeToRangeString(i + 1),
        percent: percent,
      ),
  ]..sort((a, b) => a.level.compareTo(b.level));

  Future<void> pumpSection(
    WidgetTester tester, {
    bool zh = true,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      buildProviderTestApp(
        Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: DistributionSection(
              asOf: AsOfContext(
                basis: DateTime(2026, 12, 31),
                now: DateTime(2026, 12, 31, 20),
                showRocYear: false,
              ),
              distribution: entries,
            ),
          ),
        ),
        zhTranslations: zh,
        enTranslations: !zh,
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 卡片裡的文字，一橫排一組，由上到下、由左到右
  List<List<String>> cardRows(WidgetTester tester) {
    final cells = [
      for (final e
          in find
              .descendant(of: find.byType(Card), matching: find.byType(Text))
              .evaluate())
        (
          text: (e.widget as Text).data!,
          rect: tester.getRect(find.byElementPredicate((x) => x == e)),
        ),
    ]..sort((a, b) => a.rect.center.dy.compareTo(b.rect.center.dy));
    final rows = <List<({String text, Rect rect})>>[];
    for (final cell in cells) {
      if (rows.isEmpty ||
          cell.rect.center.dy - rows.last.first.rect.center.dy > 4) {
        rows.add([]);
      }
      rows.last.add(cell);
    }
    return [
      for (final row in rows)
        [
          for (final c
              in row..sort((a, b) => a.rect.left.compareTo(b.rect.left)))
            c.text,
        ],
    ];
  }

  testWidgets('十五級全部列出、由小到大，標題寫明單位是張', (tester) async {
    await pumpSection(tester);
    expect(cardRows(tester), [
      ['持有張數', '比例'],
      ['0-1', '1.3%'],
      ['1-5', '3.6%'],
      ['5-10', '1.5%'],
      ['10-15', '0.9%'],
      ['15-20', '0.6%'],
      ['20-30', '0.8%'],
      ['30-40', '0.5%'],
      ['40-50', '0.4%'],
      ['50-100', '1.1%'],
      ['100-200', '1.1%'],
      ['200-400', '1.4%'],
      ['400-600', '1.1%'],
      ['600-800', '0.9%'],
      ['800-1,000', '0.8%'],
      ['1,000 以上', '84.1%'],
    ]);
  });

  testWidgets('英文介面不印中文的「以上」', (tester) async {
    await pumpSection(tester, zh: false);
    final rows = cardRows(tester);
    expect(rows.first, ['Lots held', '% held']);
    expect(rows.last, ['1,000+', '84.1%']);
  });

  testWidgets('橫條長度照比例、對齊自己那一列', (tester) async {
    await pumpSection(tester);
    final bars = find.byType(LinearProgressIndicator);
    expect(bars, findsNWidgets(15));
    expect(
      tester.widget<LinearProgressIndicator>(bars.last).value,
      closeTo(0.8409, 1e-9),
    );
    expect(
      tester.getCenter(bars.last).dy,
      closeTo(tester.getCenter(find.text('1,000 以上')).dy, 1),
    );
    // 每一條左右都對齊
    final edges = {
      for (final e in bars.evaluate())
        if (tester.getRect(find.byElementPredicate((x) => x == e))
            case final rect)
          (rect.left, rect.right),
    };
    expect(edges, hasLength(1));
  });

  for (final zh in [true, false]) {
    testWidgets('手機寬、字級 1.3：文字不折行、橫條還在（${zh ? '中文' : '英文'}）', (tester) async {
      await pumpSection(tester, zh: zh, textScale: 1.3);
      expect(tester.takeException(), isNull);
      final oneLine = tester.getSize(find.text('0-1')).height;
      for (final text in [
        if (zh) ...['持有張數', '比例', '1,000 以上'],
        if (!zh) ...['Lots held', '% held', '1,000+'],
        '800-1,000',
        '84.1%',
      ]) {
        expect(
          tester.getSize(find.text(text)).height,
          lessThanOrEqualTo(oneLine),
          reason: text,
        );
      }
      expect(
        // 測試字型每個字都是方塊，文字欄比實際寬，橫條只剩中文約 32、英文約 23
        tester.getSize(find.byType(LinearProgressIndicator).first).width,
        greaterThan(20),
      );
    });
  }

  testWidgets('報讀時一列只念一個比例，不另外念橫條取整數的值', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpSection(tester);
    expect(find.semantics.byLabel('1.5%'), findsOne, reason: '前提：有報讀內容');
    expect(find.semantics.byValue(RegExp('%')), findsNothing);
    semantics.dispose();
  });
}
