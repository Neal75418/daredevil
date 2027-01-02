import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/theme/breakpoints.dart';
import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/data/database/dao/institutional_dao.dart';
import 'package:daredevil/data/database/dao/quarterly_report_dao.dart';
import 'package:daredevil/data/database/dao/revenue_dao.dart';
import 'package:daredevil/presentation/providers/institutional_ranking_provider.dart';
import 'package:daredevil/presentation/providers/quarterly_report_overview_provider.dart';
import 'package:daredevil/presentation/providers/revenue_overview_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';
import 'package:daredevil/presentation/screens/institutional/institutional_ranking_screen.dart';
import 'package:daredevil/presentation/screens/quarterly/quarterly_report_overview_screen.dart';
import 'package:daredevil/presentation/screens/revenue/revenue_overview_screen.dart';
import 'package:daredevil/presentation/widgets/stock_table_row.dart';

import '../../helpers/phone_layout_helpers.dart';
import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

class _FakeInstitutional extends InstitutionalRankingNotifier {
  @override
  InstitutionalRankingState build() => InstitutionalRankingState(
    ranking: InstitutionalRanking(
      date: DateTime(2026, 7, 1),
      foreignBuy: const [
        InstitutionalRankingRow(
          symbol: '00713',
          name: '元大台灣高息低波',
          market: 'TWSE',
          netShares: 23456000,
          netAmount: 6543200000,
          streakDays: 12,
          isDualSide: true,
        ),
      ],
      foreignSell: const [],
      trustBuy: const [],
      trustSell: const [],
    ),
  );
  @override
  Future<void> loadData() async {}
}

class _FakeRevenue extends RevenueOverviewNotifier {
  @override
  RevenueOverviewState build() => const RevenueOverviewState(
    overview: RevenueOverview(
      year: 2026,
      month: 7,
      rows: [
        // 低基期＋創高＋自選：徽章最多的一列
        RevenueOverviewRow(
          symbol: '1590',
          name: '亞德客-KY',
          market: 'TWSE',
          revenue: 415900000,
          momGrowth: 12.3,
          yoyGrowth: 1096390.6,
          ytdYoyGrowth: 45.6,
          isNewHigh: true,
        ),
      ],
      filedByMarket: {'TWSE': 1},
    ),
  );
  @override
  Future<void> loadData() async {}
}

class _FakeQuarterly extends QuarterlyReportOverviewNotifier {
  @override
  QuarterlyReportOverviewState build() => const QuarterlyReportOverviewState(
    overview: QuarterlyReportOverview(
      year: 2026,
      quarter: 2,
      rows: [
        QuarterlyReportOverviewRow(
          symbol: '1590',
          name: '亞德客-KY',
          market: 'TWSE',
          eps: 16.45,
          netIncome: 1588339,
          revenue: 3562601,
          priorEps: -5.7,
        ),
      ],
      filedByMarket: {'TWSE': 1},
    ),
  );
  @override
  Future<void> loadData() async {}
}

class _FakeWatchlist extends WatchlistNotifier {
  @override
  WatchlistState build() => WatchlistState(
    items: const [
      WatchlistItemData(symbol: '00713'),
      WatchlistItemData(symbol: '1590'),
    ],
  );
  @override
  Future<void> loadData() async {}
}

/// 一張表：名稱、徽章、每一欄的「標頭→數值」
class _Table {
  const _Table(
    this.screen,
    this.stock,
    this.badges,
    this.columns, {
    required this.wideColumnPitch,
  });
  final Widget screen;
  final String stock;
  final List<String> badges;
  final Map<String, String> columns;

  /// 寬版相鄰兩欄右緣的距離（欄寬＋間距）
  final double wideColumnPitch;

  @override
  String toString() => screen.runtimeType.toString();
}

const _tables = [
  _Table(
    InstitutionalRankingScreen(),
    '00713 元大台灣高息低波',
    ['雙買'],
    {'張數': '2.3萬', '金額': '65.4億', '連買(日)': '12'},
    wideColumnPitch: 96,
  ),
  _Table(
    RevenueOverviewScreen(),
    '1590 亞德客-KY',
    ['創高', '低基期'],
    {'營收': '4159.0億', '月增': '+12.3%', '年增': '+1096390.6%', '累計年增': '+45.6%'},
    wideColumnPitch: 74,
  ),
  _Table(
    QuarterlyReportOverviewScreen(),
    '1590 亞德客-KY',
    ['轉盈'],
    {'累計 EPS': '16.45', '年增': '+22.15', '淨利': '15.9億', '淨利率': '44.6%'},
    wideColumnPitch: 74,
  ),
];

void main() {
  setUpAll(() async => setupTestLocalization());

  List<Override> overrides() => [
    institutionalRankingProvider.overrideWith(_FakeInstitutional.new),
    revenueOverviewProvider.overrideWith(_FakeRevenue.new),
    quarterlyReportOverviewProvider.overrideWith(_FakeQuarterly.new),
    watchlistProvider.overrideWith(_FakeWatchlist.new),
  ];

  Future<void> pump(
    WidgetTester tester,
    _Table table, {
    required double width,
  }) async {
    tester.view
      ..physicalSize = Size(width, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      buildProviderTestApp(
        table.screen,
        overrides: overrides(),
        zhTranslations: true,
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 表格裡的字（篩選鈕、排序鈕也有「創高」「轉盈」「EPS」，排除掉）
  Finder inTable(String text) => find.byElementPredicate((e) {
    final w = e.widget;
    if (w is! Text || w.data != text) return false;
    var inControl = false;
    e.visitAncestorElements((a) {
      inControl = a.widget is FilterChip || a.widget is SegmentedButton;
      return !inControl && a.widget is! Scaffold;
    });
    return !inControl;
  });

  RenderParagraph paragraph(WidgetTester tester, String text) =>
      tester.renderObject<RenderParagraph>(
        find.descendant(of: inTable(text), matching: find.byType(RichText)),
      );

  /// 畫出來的字（不是文字框）的右緣與行數。折行處的空白會超出右緣，不算
  ({double right, int lines}) ink(WidgetTester tester, String text) {
    final p = paragraph(tester, text);
    final boxes = [
      for (final word in RegExp(r'\S+').allMatches(text))
        ...p.getBoxesForSelection(
          TextSelection(baseOffset: word.start, extentOffset: word.end),
        ),
    ];
    return (
      right: boxes
          .map((b) => p.localToGlobal(Offset(b.right, b.top)).dx)
          .reduce(math.max),
      lines: boxes.map((b) => b.top.round()).toSet().length,
    );
  }

  /// 一行就顯示完整：沒有折行、沒有「…」、沒有被裁掉
  void expectWhole(WidgetTester tester, String text) {
    final p = paragraph(tester, text);
    expect(
      p.size.width,
      greaterThanOrEqualTo(p.getMaxIntrinsicWidth(double.infinity) - 0.1),
      reason: '「$text」被截斷或折行',
    );
  }

  for (final table in _tables) {
    for (final width in [360.0, 390.0]) {
      testWidgets('$table 寬 $width：代號、股名、自選星號與徽章都完整', (tester) async {
        await pump(tester, table, width: width);

        expect(tester.takeException(), isNull);
        for (final text in [table.stock, ...table.badges]) {
          expectWhole(tester, text);
        }
        expect(tester.getSize(find.byIcon(Icons.star_rounded)).width, 14);
      });
    }

    for (final width in [360.0, 599.0, 600.0, 800.0]) {
      testWidgets('$table 寬 $width：數字對齊標頭的右緣、不折行', (tester) async {
        await pump(tester, table, width: width);

        final headers = [for (final h in table.columns.keys) ink(tester, h)];
        final values = [for (final v in table.columns.values) ink(tester, v)];
        for (final (i, value) in values.indexed) {
          expect(value.lines, 1, reason: '第 ${i + 1} 欄的數字折行');
          expect(
            value.right,
            moreOrLessEquals(headers[i].right, epsilon: 0.5),
            reason: '第 ${i + 1} 欄沒有對齊標頭',
          );
        }

        // 整張表置中，最寬 tableMaxWidth
        final tableRight =
            (width + math.min(width, Breakpoints.tableMaxWidth)) / 2;
        expect(
          values.last.right,
          moreOrLessEquals(tableRight - DesignTokens.spacing16, epsilon: 0.5),
          reason: '最後一欄要貼齊右緣',
        );
        if (width >= Breakpoints.mobile) {
          for (var i = 1; i < values.length; i++) {
            expect(
              values[i].right - values[i - 1].right,
              moreOrLessEquals(table.wideColumnPitch, epsilon: 0.5),
              reason: '寬版第 ${i + 1} 欄的間隔變了',
            );
          }
        }
      });
    }

    testWidgets('$table：手機寬名稱在數字上面，寬版同一行', (tester) async {
      final value = table.columns.values.last;

      await pump(tester, table, width: Breakpoints.mobile - 1);
      expect(
        tester.getRect(inTable(table.stock)).bottom,
        lessThanOrEqualTo(tester.getRect(inTable(value)).top),
      );

      await pump(tester, table, width: Breakpoints.mobile);
      expect(
        tester.getCenter(inTable(table.stock)).dy,
        moreOrLessEquals(tester.getCenter(inTable(value)).dy, epsilon: 1),
      );
    });

    for (final scenario in phoneScenarios) {
      for (final english in [false, true]) {
        testWidgets('$table：$scenario、${english ? '英文' : '中文'}不溢位、股名不截斷', (
          tester,
        ) async {
          applyPhoneScenario(tester, scenario);
          // 拉高視窗：大字級時表格落在第一個螢幕以下，沒畫出來就驗不到溢位
          tester.view.physicalSize =
              Size(scenario.size.width, 4000) * scenario.dpr;
          await tester.pumpWidget(
            buildProviderTestApp(
              table.screen,
              overrides: overrides(),
              zhTranslations: !english,
              enTranslations: english,
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          // 大字級可以折行，不可以變成「…」
          expect(paragraph(tester, table.stock).didExceedMaxLines, isFalse);
        });
      }
    }
  }

  for (final width in [360.0, 800.0]) {
    testWidgets('法人排行寬 $width：名次在名稱前面、同一行', (tester) async {
      await pump(tester, _tables.first, width: width);

      final rank = tester.getRect(inTable('1'));
      final stock = tester.getRect(inTable(_tables.first.stock));
      expect(rank.right, lessThanOrEqualTo(stock.left));
      expect(rank.center.dy, moreOrLessEquals(stock.center.dy, epsilon: 1));
    });
  }

  testWidgets('月營收的營收欄在大字級縮字、不折行', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, _tables[1], width: 360);

    expect(ink(tester, '4159.0億').lines, 1);
  });

  for (final isWatched in [true, false]) {
    testWidgets('自選（$isWatched）才加粗、有星號', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          StockNameTags(symbol: '2330', name: '台積電', isWatched: isWatched),
        ),
      );

      expect(
        find.byIcon(Icons.star_rounded),
        isWatched ? findsOneWidget : findsNothing,
      );
      expect(
        tester.widget<Text>(find.text('2330 台積電')).style?.fontWeight,
        isWatched ? FontWeight.w700 : FontWeight.w500,
      );
    });
  }
}
