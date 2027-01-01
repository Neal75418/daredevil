import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/widgets/data_as_of_label.dart';
import 'package:daredevil/presentation/widgets/section_header.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/mappers/lots_format.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/insider_section.dart';

import '../../../../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  // 預設基準日與測試資料的預設日期（2/14）同一天；董監是每月資料，照樣會標
  final asOf = AsOfContext(
    basis: DateTime(2026, 2, 14),
    now: DateTime(2026, 2, 16, 10),
    showRocYear: false,
  );

  AsOfContext asOfWithBasis(DateTime? basis) => AsOfContext(
    basis: basis,
    now: DateTime(2026, 2, 16, 10),
    showRocYear: false,
  );

  Finder headerLabel(DataAsOf expected) => find.descendant(
    of: find.byType(SectionHeader),
    matching: find.byWidgetPredicate(
      (w) => w is DataAsOfLabel && w.asOf == expected,
    ),
  );

  InsiderHoldingEntry createEntry({
    String symbol = '2330',
    double? insiderRatio = 15.0,
    double? pledgeRatio = 5.0,
    double? sharesChange = 1000,
    int dataYear = 2026,
    int dataMonth = 1,
    DateTime? date,
  }) {
    return InsiderHoldingEntry(
      symbol: symbol,
      dataYear: dataYear,
      dataMonth: dataMonth,
      date: date ?? DateTime(2026, 2, 14),
      insiderRatio: insiderRatio,
      pledgeRatio: pledgeRatio,
      sharesChange: sharesChange,
    );
  }

  void widenViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(5000, 4000);
    addTearDown(() => tester.view.resetPhysicalSize());
  }

  Future<void> pumpSection(
    WidgetTester tester,
    Widget widget, {
    Brightness brightness = Brightness.light,
  }) async {
    await tester.pumpWidget(buildTestApp(widget, brightness: brightness));
    await tester.pump(const Duration(seconds: 1));
  }

  group('InsiderSection', () {
    testWidgets('displays shield_outlined icon', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        InsiderSection(asOf: asOf, history: [createEntry()]),
      );

      expect(find.byIcon(Icons.shield_outlined), findsOneWidget);
    });

    testWidgets('shows empty state when history is empty', (tester) async {
      widenViewport(tester);
      await pumpSection(tester, InsiderSection(asOf: asOf, history: []));

      expect(find.byIcon(Icons.shield_outlined), findsOneWidget);
    });

    testWidgets('displays insider ratio', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        InsiderSection(asOf: asOf, history: [createEntry(insiderRatio: 15.0)]),
      );

      expect(find.text('15.00%'), findsOneWidget);
    });

    testWidgets('shows pledge warning when pledge ratio >= 70', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        InsiderSection(asOf: asOf, history: [createEntry(pledgeRatio: 75.0)]),
      );

      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    });

    testWidgets('hides pledge warning when pledge ratio < 70', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        InsiderSection(asOf: asOf, history: [createEntry(pledgeRatio: 10.0)]),
      );

      expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
    });

    testWidgets('較上月增減是空值 → 顯示 -（次要文字色），不顯示 0 股', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        InsiderSection(asOf: asOf, history: [createEntry(sharesChange: null)]),
      );

      expect(find.text('-'), findsOneWidget);
      final dash = tester.widget<Text>(find.text('-'));
      final secondary = Theme.of(
        tester.element(find.text('-')),
      ).colorScheme.onSurfaceVariant;
      expect(dash.style?.color, secondary);
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && (w.data?.startsWith('0') ?? false),
        ),
        findsNothing,
      );
    });

    testWidgets('較上月增減 −12,000 股 → 照股數格式顯示', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        InsiderSection(
          asOf: asOf,
          history: [createEntry(sharesChange: -12000)],
        ),
      );

      expect(
        find.text(
          formatSharesAsLots(-12000, const Locale('en', 'US'), signed: true),
        ),
        findsOneWidget,
      );
    });

    testWidgets('較上月顯示出表日期最新那一列的增減', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        InsiderSection(
          asOf: asOf,
          history: [
            createEntry(
              sharesChange: 3000,
              dataMonth: 1,
              date: DateTime(2026, 2, 14),
            ),
            createEntry(
              sharesChange: -12000,
              dataYear: 2025,
              dataMonth: 12,
              date: DateTime(2026, 1, 15),
            ),
          ],
        ),
      );

      const locale = Locale('en', 'US');
      expect(
        find.text(formatSharesAsLots(3000, locale, signed: true)),
        findsOneWidget,
      );
      expect(
        find.text(formatSharesAsLots(-12000, locale, signed: true)),
        findsNothing,
      );
    });
  });

  group('InsiderSection 資料日期', () {
    testWidgets('與基準日同一天也標，日期取最新一筆', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        InsiderSection(
          asOf: asOfWithBasis(DateTime(2026, 2, 14)),
          // 最新一筆放中間：取第一筆或最後一筆都會取錯
          history: [
            createEntry(
              dataYear: 2025,
              dataMonth: 11,
              date: DateTime(2025, 12, 15),
            ),
            createEntry(dataMonth: 1, date: DateTime(2026, 2, 14)),
            createEntry(
              dataYear: 2025,
              dataMonth: 12,
              date: DateTime(2026, 1, 20),
            ),
          ],
        ),
      );
      expect(
        headerLabel(const DataAsOf(DataAsOfKind.monthlyPublished, '2/14')),
        findsOneWidget,
      );
    });

    testWidgets('沒有資料 → 不標、不拋例外', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        InsiderSection(asOf: asOfWithBasis(null), history: []),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(SectionHeader), findsOneWidget);
      expect(find.byType(DataAsOfLabel), findsNothing);
    });
  });
}
