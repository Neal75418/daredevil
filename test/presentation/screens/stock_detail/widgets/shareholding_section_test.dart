import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/widgets/data_as_of_label.dart';
import 'package:daredevil/presentation/widgets/section_header.dart';

import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/theme/color_contrast.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/shareholding_section.dart';

import '../../../../helpers/widget_test_helpers.dart';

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

  ShareholdingEntry createEntry({
    String symbol = '2330',
    DateTime? date,
    double? foreignSharesRatio = 75.0,
  }) {
    return ShareholdingEntry(
      symbol: symbol,
      date: date ?? DateTime(2026, 2, 14),
      foreignSharesRatio: foreignSharesRatio,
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

  group('ShareholdingSection', () {
    testWidgets('displays language icon', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        ShareholdingSection(
          asOf: asOf,
          history: List.generate(
            5,
            (i) => createEntry(date: DateTime(2026, 2, 10 + i)),
          ),
        ),
      );

      expect(find.byIcon(Icons.language), findsOneWidget);
    });

    testWidgets('shows empty state when history is empty', (tester) async {
      widenViewport(tester);
      await pumpSection(tester, ShareholdingSection(asOf: asOf, history: []));

      expect(find.byIcon(Icons.language), findsOneWidget);
    });

    testWidgets('displays foreign shares ratio', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        ShareholdingSection(
          asOf: asOf,
          history: [createEntry(foreignSharesRatio: 72.35)],
        ),
      );

      expect(find.text('72.35%'), findsOneWidget);
    });

    testWidgets('detects increasing trend', (tester) async {
      widenViewport(tester);
      final entries = List.generate(
        5,
        (i) => createEntry(
          date: DateTime(2026, 2, 10 + i),
          foreignSharesRatio: 70.0 + i * 0.5,
        ),
      );

      await pumpSection(
        tester,
        ShareholdingSection(asOf: asOf, history: entries),
      );

      expect(find.byType(ShareholdingSection), findsOneWidget);
    });
  });

  group('外資持股趨勢方向色（C2：方向相反）', () {
    // 外資持股增加＝籌碼偏多、減少＝偏空，與漲跌同一多空語意軸，
    // 套台股慣例：增加＝紅、減少＝綠。原實作寫死 #4CAF50（增加→綠）與
    // #F44336（減少→紅），方向完全相反，也與 insider_tab 的增持→紅矛盾。
    //
    // 斷言「渲染出來的文字色色相落在哪一半邊」而非等於某個常數：色相
    // 判斷抓得到紅綠對調（對比度抓不到——兩色互換後對比度完全不變），
    // 常數等式則會隨常數一起改、恆為真。
    List<ShareholdingEntry> ramp(double from, double to) => [
      for (var i = 0; i < 5; i++)
        createEntry(
          date: DateTime(2026, 2, 10 + i),
          foreignSharesRatio: from + (to - from) * i / 4,
        ),
    ];

    Future<Color> badgeColor(
      WidgetTester tester,
      List<ShareholdingEntry> history,
      Brightness brightness,
      String labelKey,
    ) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        ShareholdingSection(asOf: asOf, history: history),
        brightness: brightness,
      );
      final text = tester.widget<Text>(find.text(labelKey));
      return text.style!.color!;
    }

    for (final brightness in Brightness.values) {
      testWidgets('持股增加 → 紅區色相（$brightness）', (tester) async {
        // 5 日內 +1.0%（>= 0.1 門檻）→ trendIncreasing
        final c = await badgeColor(
          tester,
          ramp(70.0, 71.0),
          brightness,
          'chip.trendIncreasing',
        );
        final h = ColorContrast.hue(c);
        expect(
          h >= 345 || h <= 15,
          isTrue,
          reason: '持股增加＝偏多，台股慣例應為紅；實得色相 ${h.toStringAsFixed(1)}°',
        );
      });

      testWidgets('持股減少 → 綠區色相（$brightness）', (tester) async {
        final c = await badgeColor(
          tester,
          ramp(71.0, 70.0),
          brightness,
          'chip.trendDecreasing',
        );
        final h = ColorContrast.hue(c);
        expect(
          h >= 88 && h <= 175,
          isTrue,
          reason: '持股減少＝偏空，台股慣例應為綠；實得色相 ${h.toStringAsFixed(1)}°',
        );
      });

      testWidgets('持股持平 → 灰階（$brightness）', (tester) async {
        final c = await badgeColor(
          tester,
          ramp(70.0, 70.0),
          brightness,
          'chip.trendStable',
        );
        expect(ColorContrast.hue(c), lessThan(0), reason: '持平不得佔用任何色相');
      });
    }

    testWidgets('趨勢色與 getPriceColor 解析同一組色（不得再現獨立字面值）', (tester) async {
      final up = await badgeColor(
        tester,
        ramp(70.0, 71.0),
        Brightness.light,
        'chip.trendIncreasing',
      );
      expect(
        up,
        AppTheme.getPriceColor(1, Brightness.light),
        reason: '外資持股趨勢與漲跌屬同一語意軸，必須共用同一組色',
      );
    });
  });

  group('ShareholdingSection 資料日期', () {
    testWidgets('最新一筆與基準日不同 → 標題列標最新一筆的日期', (tester) async {
      widenViewport(tester);
      await pumpSection(
        tester,
        ShareholdingSection(
          asOf: asOfWithBasis(DateTime(2026, 2, 12)),
          // 最新一筆放中間：取第一筆或最後一筆都會取錯
          history: [
            createEntry(date: DateTime(2026, 2, 12)),
            createEntry(date: DateTime(2026, 2, 14)),
            createEntry(date: DateTime(2026, 2, 13)),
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
        ShareholdingSection(
          asOf: asOfWithBasis(DateTime(2026, 2, 14)),
          // 最新一筆放中間：取第一筆或最後一筆都會取錯
          history: [
            createEntry(date: DateTime(2026, 2, 12)),
            createEntry(date: DateTime(2026, 2, 14)),
            createEntry(date: DateTime(2026, 2, 13)),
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
        ShareholdingSection(asOf: asOfWithBasis(null), history: []),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(SectionHeader), findsOneWidget);
      expect(find.byType(DataAsOfLabel), findsNothing);
    });
  });
}
