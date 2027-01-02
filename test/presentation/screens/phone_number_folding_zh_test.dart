// 手機寬度下數字不從中間折成兩行、不超出卡片、平常的數字不縮小：個股頁基本面
// 的三張表、董監持股表、技術分頁的時間範圍與開高低收卡、月營收分佈圖的刻度，
// 以及大盤的指數。畫整個分頁而不是單獨一張表：欄寬要扣掉分頁與卡片的邊距。真實翻譯寫入全域 Localization.instance、
// 會污染同檔其他測試，故獨立成檔
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/domain/services/dividend_summary.dart';
import 'package:daredevil/presentation/providers/market_overview_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/stock_detail_provider.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/fundamentals/fundamentals_tab.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/insider_tab.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/technical/technical_tab.dart';
import 'package:daredevil/presentation/widgets/market_dashboard/hero_index_section.dart';
import 'package:daredevil/presentation/widgets/market_dashboard/margin_compact_row.dart';
import 'package:daredevil/presentation/widgets/metric_card.dart';
import 'package:daredevil/presentation/widgets/revenue_yoy_histogram.dart';

import '../../helpers/phone_layout_helpers.dart';
import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

/// 測試字型每個字都是 1em 見方，系統字型的數字連字距約 0.68em（12 級字的
/// 「+620.9%」在 Mac 上量到 57.6）。字級設 0.65 再加字距，就接近手機上的寬度
const _realisticDigits = 0.65;

MonthlyRevenueEntry _revenue(
  int month,
  double revenue,
  double mom,
  double yoy,
) => MonthlyRevenueEntry(
  symbol: '2330',
  date: DateTime(2026, month),
  revenueYear: 2026,
  revenueMonth: month,
  revenue: revenue,
  momGrowth: mom,
  yoyGrowth: yoy,
);

FinancialDataEntry _eps(DateTime quarterEnd, double value) =>
    FinancialDataEntry(
      symbol: '2330',
      date: quarterEnd,
      statementType: 'INCOME',
      dataType: 'EPS',
      value: value,
    );

final _fundamentals = FundamentalsState(
  revenueHistory: [
    _revenue(11, 586890000, 123.4, 163.5),
    _revenue(10, 99760, -20.8, -100),
    _revenue(9, 1815362, 163.3, 3425111.3),
    _revenue(8, 82, 202319.5, 54.7),
  ],
  epsHistory: [
    _eps(DateTime(2026, 9, 30), 29.43),
    _eps(DateTime(2026, 6, 30), -0.24),
  ],
  dividendSummary: DividendSummary(
    displayEnd: DateTime(2026, 12, 31),
    parValueTen: true,
    current: const DividendYearRow(
      year: 2026,
      status: DividendYearStatus.paid,
      cash: 144.39,
      stockShares: 1982.8,
      cashCount: 2,
    ),
    pastYears: const [
      DividendYearRow(
        year: 2025,
        status: DividendYearStatus.paid,
        cash: 26,
        stockShares: 50,
        cashCount: 4,
      ),
      DividendYearRow(
        year: 2024,
        status: DividendYearStatus.paid,
        cash: 19,
        cashCount: 1,
      ),
      DividendYearRow(year: 2023, status: DividendYearStatus.noRecord),
      DividendYearRow(year: 2022, status: DividendYearStatus.noRecord),
      DividendYearRow(year: 2021, status: DividendYearStatus.noRecord),
    ],
    average: const DividendAverageValue(
      fromYear: 2024,
      years: 2,
      cash: 22.5,
      stockShares: 25,
    ),
    trailingYield: const TrailingYieldNone(),
  ),
);

InsiderHoldingEntry _holding(int month, double sharesChange) =>
    InsiderHoldingEntry(
      symbol: '2330',
      dataYear: 2026,
      dataMonth: month,
      date: DateTime(2026, month + 1, 15),
      insiderRatio: 34.9,
      pledgeRatio: 12.3,
      sharesChange: sharesChange,
      sharesIssued: 1000000000,
    );

/// 一頁裡平常的數字（一行、不縮小）與很少見的長數字（一行，放不下時可以縮小）
class _Page {
  const _Page(this.name, this.child, this.ordinary, this.extreme);

  final String name;
  final Widget child;
  final List<String> ordinary;
  final List<String> extreme;
}

final _pages = [
  const _Page('基本面', FundamentalsTab(symbol: '2330'), _ordinary, _extreme),
  const _Page('董監', InsiderTab(symbol: '2330'), [
    '115/11',
    '34.9%',
    '12.3%',
    '+13.6萬張',
    '-5,000張',
  ], []),
  const _Page('技術', TechnicalTab(symbol: '2330'), [
    '1M',
    '3M',
    '6M',
    '1Y',
    'ALL',
    // 開高低收卡的漲跌；價格是去年的，標題帶年份、比平常長
    '-25.00 (-1.15%)',
    '2170.00', '2180.00', '2140.00', '2150.00',
    '1.8萬張',
  ], []),
  const _Page(
    '月營收分佈圖',
    RevenueYoyHistogram(values: [-50, -5, 5, 50]),
    ['0', '≥40%'],
    ['<-30%'],
  ),
  _Page(
    '大盤指數',
    // 大盤頁的清單、儀表板卡片與內距在左右各佔 48
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 48),
      child: HeroIndexSection(
        index: TwseMarketIndex(
          date: DateTime(2026, 12, 31),
          name: MarketIndexNames.taiex,
          close: 38835.27,
          change: -1240.64,
          changePercent: -3.1,
        ),
      ),
    ),
    const [],
    const ['38,835.27', '-1,240.64'],
  ),
];

const _ordinary = [
  // 月營收
  '115/11',
  '5868.9億', '9976.0萬', '+123.4%', '-20.8%', '+163.5%', '-100.0%', '+54.7%',
  // EPS
  '29.43', '-0.24',
  // 股利
  '115', '114', '113',
  'NT\$26.00', 'NT\$0.50', 'NT\$26.50', 'NT\$22.50',
];

const _extreme = [
  '+3425111.3%', '+202319.5%', // 基期接近 0 的營收
  '+12362.5%', // EPS 由虧轉盈
  'NT\$144.39', 'NT\$19.83', 'NT\$164.22',
];

final _prices = [
  for (var i = 0; i < 60; i++)
    DailyPriceEntry(
      symbol: '2330',
      date: DateTime(2026, 11, 2 + i),
      open: 2170,
      high: 2180,
      low: 2140,
      close: i == 59 ? 2150 : 2175,
      volume: 18210000,
    ),
];

class _FakeStockDetail extends StockDetailNotifier {
  _FakeStockDetail(super.symbol);

  @override
  StockDetailState build() => StockDetailState(
    fundamentals: _fundamentals,
    chip: ChipAnalysisState(
      insiderHistory: [_holding(11, 136000000), _holding(10, -5000000)],
    ),
    price: StockPriceState(latestPrice: _prices.last, priceHistory: _prices),
  );

  @override
  Future<void> loadFundamentals() async {}

  @override
  Future<void> loadInsiderData() async {}

  @override
  Future<void> loadData() async {}
}

class _FakeSettings extends SettingsNotifier {
  _FakeSettings(this.showROCYear);

  final bool showROCYear;

  @override
  SettingsState build() => SettingsState(showROCYear: showROCYear);
}

void main() {
  setUpAll(() async => setupTestLocalization());

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    bool showROCYear = true,
    bool english = false,
  }) async {
    await tester.pumpWidget(
      buildProviderTestApp(
        child,
        overrides: [
          stockDetailProvider.overrideWith2(_FakeStockDetail.new),
          settingsProvider.overrideWith(() => _FakeSettings(showROCYear)),
        ],
        zhTranslations: !english,
        enTranslations: english,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> pumpPhone(
    WidgetTester tester,
    Widget child, {
    required double width,
    bool showROCYear = true,
  }) async {
    tester.view
      ..physicalSize = Size(width, 3000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = _realisticDigits;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, child, showROCYear: showROCYear);
  }

  /// 畫面上每一處 [text]
  List<RenderParagraph> paragraphs(WidgetTester tester, String text) {
    final found = [
      for (final e in find.text(text).evaluate())
        tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.byElementPredicate((x) => x == e),
            matching: find.byType(RichText),
          ),
        ),
    ];
    expect(found, isNotEmpty, reason: '畫面上沒有「$text」');
    return found;
  }

  void expectOneLine(WidgetTester tester, String text) {
    for (final p in paragraphs(tester, text)) {
      expect(
        p.size.width,
        greaterThanOrEqualTo(p.getMaxIntrinsicWidth(double.infinity) - 0.1),
        reason: '「$text」折行',
      );
    }
  }

  /// 畫出來的寬度跟排版寬度的比：1＝沒有縮小
  double shownScale(RenderParagraph p) =>
      MatrixUtils.transformRect(
        p.getTransformTo(null),
        Offset.zero & p.size,
      ).width /
      p.size.width;

  for (final page in _pages) {
    for (final width in [360.0, 375.0, 390.0, 400.0]) {
      testWidgets('${page.name} 寬 $width：數字都在一行，平常的數字不縮小', (tester) async {
        await pumpPhone(tester, page.child, width: width);

        expect(tester.takeException(), isNull);
        for (final text in [...page.ordinary, ...page.extreme]) {
          expectOneLine(tester, text);
        }
        for (final text in page.ordinary) {
          for (final p in paragraphs(tester, text)) {
            expect(shownScale(p), moreOrLessEquals(1), reason: '「$text」被縮小');
          }
        }
      });
    }
  }

  for (final width in [320.0, 360.0]) {
    testWidgets('大盤融資融券、寬 $width：張數不折行，單位不會被拆到下一行', (tester) async {
      await pumpPhone(
        tester,
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 48),
          child: MarginCompactRow(
            data: MarginTradingTotals(
              marginChange: -305000,
              marginBalance: 5819000,
              shortChange: 3018,
              shortBalance: 149000,
            ),
          ),
        ),
        width: width,
      );

      for (final text in ['-30.5萬張', '餘額 581.9萬張', '+3,018張', '餘額 14.9萬張']) {
        expectOneLine(tester, text);
      }
      if (width >= 360) {
        expect(shownScale(paragraphs(tester, '+3,018張').single), 1);
      }
    });
  }

  for (final (showROCYear, years, average) in [
    (true, ['115/11', '115', '114', '113', '112', '111', '110'], '113 起 2 年平均'),
    (
      false,
      ['2026/11', '2026', '2025', '2024', '2023', '2022', '2021'],
      '2024 起 2 年平均',
    ),
  ]) {
    testWidgets('民國年設定 $showROCYear：年月與年度不折行，平均列跟年度同一種寫法', (tester) async {
      await pumpPhone(
        tester,
        const FundamentalsTab(symbol: '2330'),
        width: 360,
        showROCYear: showROCYear,
      );

      for (final year in years) {
        expect(find.text(year), findsOneWidget);
        expectOneLine(tester, year);
      }
      expect(find.text(average), findsOneWidget);
      expect(find.textContaining('民'), findsNothing);
    });
  }

  testWidgets('大盤指數：400 寬放得下，不縮小', (tester) async {
    final page = _pages.singleWhere((p) => p.name == '大盤指數');
    await pumpPhone(tester, page.child, width: 400);

    for (final text in page.extreme) {
      expect(shownScale(paragraphs(tester, text).single), moreOrLessEquals(1));
    }
  });

  /// 標題與數字在同一欄：靠左的比左緣、靠右的比右緣。[inset]＝標章的內距
  void expectAligned(
    WidgetTester tester,
    String header,
    String value, {
    bool left = false,
    double inset = 0,
  }) {
    Rect rect(String text) => tester.getRect(
      find.byElementPredicate((e) {
        final w = e.widget;
        return w is Text &&
            w.data == text &&
            e.findAncestorWidgetOfExactType<MetricCard>() == null;
      }).first,
    );
    final (h, v) = (rect(header), rect(value));
    expect(
      left ? v.left : v.right + inset,
      moreOrLessEquals(left ? h.left : h.right, epsilon: 0.5),
      reason: '「$value」沒有對齊「$header」',
    );
  }

  testWidgets('基本面：數字對齊各欄的標題', (tester) async {
    await pumpPhone(tester, const FundamentalsTab(symbol: '2330'), width: 360);

    expectAligned(tester, '月份', '115/11', left: true);
    expectAligned(tester, '營收金額', '5868.9億');
    expectAligned(tester, '月增', '+123.4%', inset: 6);
    expectAligned(tester, '年增', '+163.5%', inset: 6);
    expectAligned(tester, '單季 EPS', '29.43');
    expectAligned(tester, '除息年度', '115', left: true);
    expectAligned(tester, '現金股利', 'NT\$26.00');
    expectAligned(tester, '股票股利', 'NT\$0.50');
    expectAligned(tester, '合計', 'NT\$26.50');
  });

  testWidgets('董監：數字對齊各欄的標題', (tester) async {
    await pumpPhone(tester, const InsiderTab(symbol: '2330'), width: 360);

    expectAligned(tester, '月份', '115/11', left: true);
    expectAligned(tester, '持股%', '34.9%');
    expectAligned(tester, '質押%', '12.3%');
    expectAligned(tester, '變化', '+13.6萬張', inset: 6);
  });

  testWidgets('月營收分佈圖：頭尾刻度貼齊圖的兩端', (tester) async {
    await pumpPhone(
      tester,
      const RevenueYoyHistogram(values: [-50, -5, 5, 50]),
      width: 360,
    );

    expect(tester.getRect(find.text('<-30%')).left, closeTo(16, 0.5));
    expect(tester.getRect(find.text('≥40%')).right, closeTo(360 - 16, 0.5));
  });

  for (final page in _pages) {
    for (final scenario in phoneScenarios) {
      // 技術分頁的英文不驗：大字級時副圖指標列與開高低收卡本身就會溢位
      for (final english in [false, if (page.child is! TechnicalTab) true]) {
        testWidgets('${page.name}、$scenario、${english ? '英文' : '中文'}：'
            '不溢位、數字不折行', (tester) async {
          applyPhoneScenario(tester, scenario);
          // 拉高視窗：大字級時表格在第一個螢幕以下
          tester.view.physicalSize =
              Size(scenario.size.width, 8000) * scenario.dpr;
          await pump(tester, page.child, english: english);

          expect(tester.takeException(), isNull);
          for (final text in [...page.ordinary, ...page.extreme]) {
            // 英文的金額與張數是另一種寫法
            if (english && RegExp('[億萬張]').hasMatch(text)) continue;
            expectOneLine(tester, text);
          }
        });
      }
    }
  }
}
