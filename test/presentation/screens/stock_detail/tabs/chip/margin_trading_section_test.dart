import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/widgets/data_as_of_label.dart';
import 'package:daredevil/presentation/widgets/section_header.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/margin_trading_section.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/mini_trend_chart.dart';

import '../../../../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  // 預設基準日與測試資料的預設日期（2/14）同一天：每日資料不標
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

  MarginTradingEntry createEntry({
    String symbol = '2330',
    DateTime? date,
    double? marginBalance = 50000,
    double? shortBalance = 3000,
  }) {
    return MarginTradingEntry(
      symbol: symbol,
      date: date ?? DateTime(2026, 2, 14),
      marginBalance: marginBalance,
      shortBalance: shortBalance,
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

  group('MarginTradingSection', () {
    testWidgets('displays swap_horiz icon', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        MarginTradingSection(asOf: asOf, history: [createEntry()]),
      );

      expect(find.byIcon(Icons.swap_horiz), findsOneWidget);
    });

    testWidgets('shows empty state when history is empty', (tester) async {
      widenViewport(tester);
      await pumpSection(tester, MarginTradingSection(asOf: asOf, history: []));

      expect(find.byIcon(Icons.swap_horiz), findsOneWidget);
    });

    testWidgets('displays margin balance summary', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        MarginTradingSection(
          asOf: asOf,
          history: [createEntry(marginBalance: 50000, shortBalance: 3000)],
        ),
      );

      expect(find.byIcon(Icons.trending_up), findsOneWidget);
      expect(find.byIcon(Icons.percent), findsOneWidget);
    });

    testWidgets('displays the short/margin ratio', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        MarginTradingSection(
          asOf: asOf,
          history: [createEntry(marginBalance: 10000, shortBalance: 2000)],
        ),
      );

      // ratio = 2000/10000*100 = 20%（低於 highShortMarginRatio 30，不觸發警示）
      expect(find.textContaining('20.0%'), findsWidgets);
    });

    // loader 為評分多讀的列（融資回溯窗）不應拉長走勢圖：圖與表格同一段期間
    testWidgets('走勢圖只畫最近 10 列、由舊到新', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        MarginTradingSection(
          asOf: asOf,
          history: [
            for (var i = 14; i >= 1; i--)
              createEntry(
                date: DateTime(2026, 3, i),
                marginBalance: 1000.0 + i,
              ),
          ],
        ),
      );

      final chart = tester.widget<MiniTrendChart>(find.byType(MiniTrendChart));
      expect(chart.dataPoints, [for (var i = 5; i <= 14; i++) 1000.0 + i]);
    });
  });

  group('MarginTradingSection 資料日期', () {
    testWidgets('最新一筆與基準日不同 → 標題列標最新一筆的日期', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        MarginTradingSection(
          asOf: asOfWithBasis(DateTime(2026, 2, 12)),
          history: [
            createEntry(date: DateTime(2026, 2, 12)),
            createEntry(date: DateTime(2026, 2, 14)),
          ],
        ),
      );
      expect(
        headerLabel(const DataAsOf(DataAsOfKind.daily, '2/14')),
        findsOneWidget,
      );
    });

    testWidgets('最新一筆與基準日同一天 → 不標', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        MarginTradingSection(
          asOf: asOfWithBasis(DateTime(2026, 2, 14)),
          history: [
            createEntry(date: DateTime(2026, 2, 12)),
            createEntry(date: DateTime(2026, 2, 14)),
          ],
        ),
      );
      expect(find.byType(SectionHeader), findsOneWidget);
      expect(find.byType(DataAsOfLabel), findsNothing);
    });

    testWidgets('沒有資料 → 不標、不拋例外（頁面沒有日期也一樣）', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        MarginTradingSection(asOf: asOfWithBasis(null), history: []),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(SectionHeader), findsOneWidget);
      expect(find.byType(DataAsOfLabel), findsNothing);
    });

    testWidgets('區塊標題在摘要卡上面', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        MarginTradingSection(asOf: asOf, history: [createEntry()]),
      );
      expect(
        tester.getTopLeft(find.byType(SectionHeader)).dy,
        lessThan(tester.getTopLeft(find.byIcon(Icons.trending_up)).dy),
      );
    });
  });
}
