import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/widgets/data_as_of_label.dart';
import 'package:daredevil/presentation/widgets/section_header.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/distribution_section.dart';

import '../../../../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  // 預設基準日與測試資料的預設日期（2/14）同一天；集保是每週資料，照樣會標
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

  HoldingDistributionEntry createEntry({
    String symbol = '2330',
    String level = '1-999',
    double? percent = 5.0,
    int? shareholders = 100000,
    DateTime? date,
  }) {
    return HoldingDistributionEntry(
      symbol: symbol,
      date: date ?? DateTime(2026, 2, 14),
      level: level,
      percent: percent,
      shareholders: shareholders,
    );
  }

  void widenViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(5000, 4000);
    addTearDown(() => tester.view.resetPhysicalSize());
  }

  Future<void> pumpSection(WidgetTester tester, Widget widget) async {
    await tester.pumpWidget(buildTestApp(widget));
    await tester.pump(const Duration(seconds: 1));
  }

  group('DistributionSection', () {
    testWidgets('displays pie_chart_outline icon', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        DistributionSection(asOf: asOf, distribution: [createEntry()]),
      );

      expect(find.byIcon(Icons.pie_chart_outline), findsOneWidget);
    });

    testWidgets('shows empty state when list is empty', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        DistributionSection(asOf: asOf, distribution: []),
      );

      expect(find.byIcon(Icons.pie_chart_outline), findsOneWidget);
    });

    testWidgets('displays level text and percentage', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        DistributionSection(
          asOf: asOf,
          distribution: [
            createEntry(level: '1-999', percent: 25.5),
            createEntry(level: '1000-5000', percent: 30.2),
          ],
        ),
      );

      expect(find.text('1-999'), findsOneWidget);
      expect(find.text('25.5%'), findsOneWidget);
      expect(find.text('1000-5000'), findsOneWidget);
      expect(find.text('30.2%'), findsOneWidget);
    });
  });

  group('DistributionSection 資料日期', () {
    testWidgets('與基準日同一天也標，日期取最新一筆', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        DistributionSection(
          asOf: asOfWithBasis(DateTime(2026, 2, 14)),
          distribution: [
            createEntry(date: DateTime(2026, 1, 15)),
            createEntry(date: DateTime(2026, 2, 14)),
          ],
        ),
      );
      expect(
        headerLabel(const DataAsOf(DataAsOfKind.weekly, '2/14')),
        findsOneWidget,
      );
    });

    testWidgets('沒有資料 → 不標、不拋例外', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        DistributionSection(asOf: asOfWithBasis(null), distribution: []),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(SectionHeader), findsOneWidget);
      expect(find.byType(DataAsOfLabel), findsNothing);
    });
  });
}
