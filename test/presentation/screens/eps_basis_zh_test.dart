// EPS、淨利率寫明是年初到當季的累計還是單季：同一檔在季報總覽與個股頁是兩個
// 數字。真實翻譯寫入全域 Localization.instance、會污染同檔其他
// 測試，故獨立成檔
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/dao/quarterly_report_dao.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/presentation/providers/comparison_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/quarterly_report_overview_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';
import 'package:daredevil/presentation/screens/comparison/widgets/comparison_table.dart';
import 'package:daredevil/presentation/screens/industry/industry_eps_screen.dart';
import 'package:daredevil/presentation/screens/quarterly/quarterly_report_overview_screen.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/fundamentals/eps_table.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/fundamentals/profitability_card.dart';

import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

class _MockTpexClient extends Mock implements TpexClient {}

class _FakeSettings extends SettingsNotifier {
  @override
  SettingsState build() => const SettingsState(showROCYear: true);
}

class _FakeWatchlist extends WatchlistNotifier {
  @override
  WatchlistState build() => WatchlistState();

  @override
  Future<void> loadData() async {}
}

class _FakeQuarterly extends QuarterlyReportOverviewNotifier {
  _FakeQuarterly(this.quarter);

  final int quarter;

  @override
  QuarterlyReportOverviewState build() => QuarterlyReportOverviewState(
    overview: QuarterlyReportOverview(
      year: 2026,
      quarter: quarter,
      rows: const [
        QuarterlyReportOverviewRow(
          symbol: '1240',
          name: '茂生農經',
          market: 'TPEx',
          eps: 3.63,
          netIncome: 169037,
          revenue: 2217728,
          priorEps: 4,
        ),
      ],
      filedByMarket: const {'TPEx': 1},
    ),
  );

  @override
  Future<void> loadData() async {}
}

FinancialDataEntry _eps(String symbol, double value) => FinancialDataEntry(
  symbol: symbol,
  date: DateTime(2026, 9, 30),
  statementType: 'INCOME',
  dataType: 'EPS',
  value: value,
);

void main() {
  setUpAll(() async => setupTestLocalization());

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    int quarter = 3,
    bool english = false,
  }) async {
    tester.view
      ..physicalSize = const Size(900, 3000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = _MockTpexClient();
    when(client.getIndustryEps).thenAnswer(
      (_) async => [
        TpexIndustryEps(
          symbol: '1240',
          companyName: '茂生農經股份有限公司',
          industry: '農業科技',
          year: 2026,
          quarter: quarter,
          eps: 3.63,
          revenue: 2217728,
          operatingProfit: 127449,
          netIncome: 169037,
        ),
      ],
    );
    await tester.pumpWidget(
      buildProviderTestApp(
        child,
        overrides: [
          tpexClientProvider.overrideWithValue(client),
          settingsProvider.overrideWith(_FakeSettings.new),
          watchlistProvider.overrideWith(_FakeWatchlist.new),
          quarterlyReportOverviewProvider.overrideWith(
            () => _FakeQuarterly(quarter),
          ),
        ],
        zhTranslations: !english,
        enTranslations: english,
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 產業 EPS 的 provider 有保活計時器，卸載後讓它跑完
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: ApiConfig.keepAliveMin));
  }

  for (final screen in const [
    QuarterlyReportOverviewScreen(),
    IndustryEpsScreen(),
  ]) {
    final name = screen.runtimeType;

    for (final (quarter, zh, en) in [
      (1, '115 年 Q1', '115 Q1'),
      (2, '115 年 Q1–Q2 累計', '115 Q1–Q2 YTD'),
      (3, '115 年 Q1–Q3 累計', '115 Q1–Q3 YTD'),
      (4, '115 年 Q1–Q4 累計', '115 Q1–Q4 YTD'),
    ]) {
      testWidgets('$name：Q$quarter 標題下寫「$zh」，EPS 欄寫累計', (tester) async {
        await pump(tester, screen, quarter: quarter);

        expect(find.text('3.63'), findsOneWidget, reason: '前提：資料列有畫出來');
        expect(
          find.descendant(of: find.byType(AppBar), matching: find.text(zh)),
          findsOneWidget,
        );
        expect(find.text('累計 EPS'), findsOneWidget);

        await unmount(tester);
      });

      testWidgets('$name：英文介面 Q$quarter 寫「$en」', (tester) async {
        await pump(tester, screen, quarter: quarter, english: true);

        expect(
          find.descendant(of: find.byType(AppBar), matching: find.text(en)),
          findsOneWidget,
        );
        expect(find.text('YTD EPS'), findsOneWidget);

        await unmount(tester);
      });
    }
  }

  for (final (english, column) in [(false, '累計淨利'), (true, 'YTD Net Income')]) {
    testWidgets('產業 EPS 的淨利欄寫「$column」', (tester) async {
      await pump(tester, const IndustryEpsScreen(), english: english);
      expect(find.text(column), findsOneWidget);
      await unmount(tester);
    });
  }

  for (final (english, table, comparison, card, roe) in [
    (false, '單季 EPS', '近一季 EPS', '單季獲利能力', '近四季 ROE'),
    (true, 'Qtr EPS', 'Latest Qtr EPS', 'Quarterly Profitability', 'ROE (TTM)'),
  ]) {
    final language = english ? '英文' : '中文';

    testWidgets('$language：個股頁 EPS 表寫「$table」', (tester) async {
      await pump(
        tester,
        EpsTable(epsHistory: [_eps('1240', 0.91)], showROCYear: true),
        english: english,
      );

      expect(find.text('0.91'), findsOneWidget);
      expect(find.text(table), findsOneWidget);
    });

    testWidgets('$language：比較頁寫「$comparison」', (tester) async {
      await pump(
        tester,
        SingleChildScrollView(
          child: ComparisonTable(
            state: ComparisonState(
              symbols: const ['1240', '6488'],
              epsMap: {
                '1240': [_eps('1240', 0.91)],
                '6488': [_eps('6488', 3.13)],
              },
            ),
          ),
        ),
        english: english,
      );

      expect(find.text('0.91'), findsOneWidget);
      expect(find.text(comparison), findsOneWidget);
    });

    testWidgets('$language：獲利能力卡寫「$card」「$roe」', (tester) async {
      await pump(
        tester,
        const ProfitabilityCard(
          metrics: {'Revenue': 777056, 'IncomeAfterTaxes': 42531, 'ROE': 15.5},
        ),
        english: english,
      );

      expect(find.text('5.5%'), findsOneWidget);
      expect(find.text(card), findsOneWidget);
      expect(find.text(roe), findsOneWidget);
    });
  }

  testWidgets('獲利能力卡只剩 ROE 時標題不寫單季', (tester) async {
    await pump(tester, const ProfitabilityCard(metrics: {'ROE': 15.5}));

    expect(find.text('獲利能力'), findsOneWidget);
    expect(find.text('近四季 ROE'), findsOneWidget);
  });

  // 季報總覽的「轉盈」「年增」是累計比去年同期，規則看的是單季
  for (final (file, word) in [('zh-TW', '單季'), ('en', 'quarterly')]) {
    test('$file：規則的提示與摘要講到 EPS 年增率、由虧轉盈時寫明單季', () {
      final texts =
          json.decode(File('assets/translations/$file.json').readAsStringSync())
              as Map<String, dynamic>;
      for (final section in ['reasonTip', 'summary']) {
        for (final key in ['epsYoYSurge', 'epsTurnaround']) {
          final text = (texts[section] as Map<String, dynamic>)[key] as String;
          expect(text.toLowerCase(), contains(word), reason: '$section.$key');
        }
      }
    });
  }
}
