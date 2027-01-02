import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/fundamentals/profitability_card.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';

import '../../../../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  group('ProfitabilityCard', () {
    testWidgets('returns SizedBox.shrink when metrics are empty', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildTestApp(const ProfitabilityCard(metrics: {})),
      );

      expect(find.byType(Card), findsNothing);
    });

    testWidgets('returns SizedBox.shrink when Revenue is zero', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const ProfitabilityCard(metrics: {'Revenue': 0, 'GrossProfit': 50}),
        ),
      );

      expect(find.byType(Card), findsNothing);
    });

    testWidgets('displays gross margin when Revenue and GrossProfit exist', (
      tester,
    ) async {
      // GrossProfit 500 / Revenue 1000 = 50.0%
      await tester.pumpWidget(
        buildTestApp(
          const ProfitabilityCard(
            metrics: {'Revenue': 1000, 'GrossProfit': 500},
          ),
        ),
      );

      expect(find.byType(Card), findsOneWidget);
      expect(find.text('50.0%'), findsOneWidget);
    });

    testWidgets('displays ROE directly without Revenue', (tester) async {
      await tester.pumpWidget(
        buildTestApp(const ProfitabilityCard(metrics: {'ROE': 15.5})),
      );

      expect(find.byType(Card), findsOneWidget);
      expect(find.text('15.5%'), findsOneWidget);
    });

    testWidgets('平盤指標（0%）顯示中性色', (tester) async {
      await tester.pumpWidget(
        buildTestApp(const ProfitabilityCard(metrics: {'ROE': 0})),
      );

      final t = tester.widget<Text>(find.text('0.0%'));
      expect(t.style?.color, AppTheme.getFlatColor(Brightness.light));
    });

    testWidgets('微負指標（-0.004）捨入歸零：中性色、無 -0.0%', (tester) async {
      await tester.pumpWidget(
        buildTestApp(const ProfitabilityCard(metrics: {'ROE': -0.004})),
      );

      expect(find.text('-0.0%'), findsNothing);
      final t = tester.widget<Text>(find.text('0.0%'));
      expect(t.style?.color, AppTheme.getFlatColor(Brightness.light));
    });
  });

  group('ProfitabilityCard 季別', () {
    const metrics = {'Revenue': 1000.0, 'GrossProfit': 500.0, 'ROE': 15.5};
    const q3 = DataAsOf(DataAsOfKind.quarterly, '2026 Q3');
    const q2 = DataAsOf(DataAsOfKind.quarterly, '2026 Q2');
    Finder labelOf(DataAsOf expected) =>
        find.byWidgetPredicate((w) => w is DataAsOfLabel && w.asOf == expected);

    testWidgets('標題「獲利能力」同一行右側標損益表的季別', (tester) async {
      await tester.pumpWidget(
        buildTestApp(const ProfitabilityCard(metrics: metrics, quarter: q3)),
      );

      final label = labelOf(q3);
      final title = find.text('stockDetail.quarterlyProfitability');
      expect(label, findsOneWidget);
      expect(
        tester.getCenter(label).dy,
        closeTo(tester.getCenter(title).dy, 1),
      );
      expect(
        tester.getTopLeft(label).dx,
        greaterThan(tester.getTopRight(title).dx),
      );
      // 靠卡片右側：右緣與最後一格（ROE）的右緣對齊
      final lastCell = find.ancestor(
        of: find.text('stockDetail.roe'),
        matching: find.byType(Expanded),
      );
      expect(
        tester.getTopRight(label).dx,
        closeTo(tester.getTopRight(lastCell).dx, 0.5),
      );
    });

    testWidgets('ROE 與損益表同一季（roeQuarter 為 null）→ 只有一個標籤', (tester) async {
      await tester.pumpWidget(
        buildTestApp(const ProfitabilityCard(metrics: metrics, quarter: q3)),
      );

      expect(find.byType(DataAsOfLabel), findsOneWidget);
    });

    testWidgets('ROE 季別不同 → ROE 那一格名稱下面另標季別', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const ProfitabilityCard(
            metrics: metrics,
            quarter: q3,
            roeQuarter: q2,
          ),
        ),
      );

      final roeLabel = labelOf(q2);
      final roeName = find.text('stockDetail.roe');
      expect(roeLabel, findsOneWidget);
      expect(find.byType(DataAsOfLabel), findsNWidgets(2));
      // 在 ROE 名稱與數值之間、同一欄
      expect(
        tester.getTopLeft(roeLabel).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(roeName).dy),
      );
      expect(
        tester.getBottomLeft(roeLabel).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.text('15.5%')).dy),
      );
      expect(
        tester.getCenter(roeLabel).dx,
        closeTo(tester.getCenter(roeName).dx, 1),
      );
    });

    testWidgets('ROE 那一格多一行季別時，各格名稱仍在同一行', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const ProfitabilityCard(
            metrics: metrics,
            quarter: q3,
            roeQuarter: q2,
          ),
        ),
      );

      expect(
        tester.getTopLeft(find.text('stockDetail.roe')).dy,
        tester.getTopLeft(find.text('stockDetail.grossMargin')).dy,
      );
    });

    testWidgets('只剩 ROE 且季別較舊 → 標題標 ROE 那一季、ROE 那一格不另標', (tester) async {
      // 最新一季只有 EPS、沒有營收：三個比率都不畫，卡片裡只有 ROE 的數字
      const roeOnly = {'EPS': 3.2, 'ROE': 12.3};
      await tester.pumpWidget(
        buildTestApp(
          const ProfitabilityCard(
            metrics: roeOnly,
            quarter: q3,
            roeQuarter: q2,
          ),
        ),
      );

      final label = labelOf(q2);
      expect(find.byType(DataAsOfLabel), findsOneWidget);
      expect(label, findsOneWidget);
      expect(
        tester.getCenter(label).dy,
        closeTo(tester.getCenter(find.text('stockDetail.profitability')).dy, 1),
      );
    });

    testWidgets('只剩 ROE 且與損益表同一季 → 標題標損益表季別', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const ProfitabilityCard(metrics: {'ROE': 12.3}, quarter: q3),
        ),
      );

      expect(find.byType(DataAsOfLabel), findsOneWidget);
      expect(labelOf(q3), findsOneWidget);
      expect(
        tester.getCenter(labelOf(q3)).dy,
        closeTo(tester.getCenter(find.text('stockDetail.profitability')).dy, 1),
      );
    });

    testWidgets('沒傳季別 → 沒有標籤', (tester) async {
      await tester.pumpWidget(
        buildTestApp(const ProfitabilityCard(metrics: metrics)),
      );

      expect(find.byType(Card), findsOneWidget);
      expect(find.byType(DataAsOfLabel), findsNothing);
    });
  });
}
