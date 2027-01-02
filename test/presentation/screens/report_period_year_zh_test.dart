// 財報的年月、季別照「民國年顯示」的設定寫，每個畫面一樣。真實翻譯寫入全域
// Localization.instance、會污染同檔其他測試，故獨立成檔
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/dao/quarterly_report_dao.dart';
import 'package:daredevil/data/database/dao/revenue_dao.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/quarterly_report_overview_provider.dart';
import 'package:daredevil/presentation/providers/revenue_overview_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/stock_detail_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';
import 'package:daredevil/presentation/screens/industry/industry_eps_screen.dart';
import 'package:daredevil/presentation/screens/quarterly/quarterly_report_overview_screen.dart';
import 'package:daredevil/presentation/screens/revenue/revenue_overview_screen.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/insider_tab.dart';

import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

class _MockTpexClient extends Mock implements TpexClient {}

class _FakeSettings extends SettingsNotifier {
  _FakeSettings(this.showROCYear);

  final bool showROCYear;

  @override
  SettingsState build() => SettingsState(showROCYear: showROCYear);

  void setRocYear(bool value) => state = state.copyWith(showROCYear: value);
}

class _FakeWatchlist extends WatchlistNotifier {
  @override
  WatchlistState build() => WatchlistState();

  @override
  Future<void> loadData() async {}
}

class _FakeRevenue extends RevenueOverviewNotifier {
  @override
  RevenueOverviewState build() => const RevenueOverviewState(
    overview: RevenueOverview(
      year: 2026,
      month: 11,
      rows: [
        RevenueOverviewRow(
          symbol: '2330',
          name: '台積電',
          market: 'TWSE',
          revenue: 415900000,
          momGrowth: 1,
          yoyGrowth: 2,
          isNewHigh: false,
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
      quarter: 3,
      rows: [
        QuarterlyReportOverviewRow(
          symbol: '2330',
          name: '台積電',
          market: 'TWSE',
          eps: 29.43,
          netIncome: 1588339,
          revenue: 3562601,
          priorEps: 20,
        ),
      ],
      filedByMarket: {'TWSE': 1},
    ),
  );

  @override
  Future<void> loadData() async {}
}

class _FakeStockDetail extends StockDetailNotifier {
  _FakeStockDetail(super.symbol);

  @override
  StockDetailState build() => StockDetailState(
    chip: ChipAnalysisState(
      insiderHistory: [
        for (final (year, month) in [(2026, 1), (2025, 12)])
          InsiderHoldingEntry(
            symbol: '2330',
            dataYear: year,
            dataMonth: month,
            date: DateTime(year, month + 1, 15),
            insiderRatio: 34.9,
            pledgeRatio: 0,
            sharesChange: 0,
            sharesIssued: 1000000000,
          ),
      ],
    ),
  );

  @override
  Future<void> loadInsiderData() async {}

  @override
  Future<void> loadData() async {}
}

void main() {
  setUpAll(() async => setupTestLocalization());

  final client = _MockTpexClient();
  when(client.getIndustryEps).thenAnswer(
    (_) async => [
      const TpexIndustryEps(
        symbol: '3105',
        companyName: '穩懋',
        industry: '半導體業',
        year: 2026,
        quarter: 3,
        eps: 1,
        revenue: 0,
        operatingProfit: 0,
        netIncome: 0,
      ),
    ],
  );

  for (final (screen, roc, western) in [
    (
      const InsiderTab(symbol: '2330'),
      ['115/01', '114/12'],
      ['2026/01', '2025/12'],
    ),
    (const RevenueOverviewScreen(), ['115 年 11 月'], ['2026 年 11 月']),
    (
      const QuarterlyReportOverviewScreen(),
      ['115 年 Q1–Q3 累計'],
      ['2026 年 Q1–Q3 累計'],
    ),
    (const IndustryEpsScreen(), ['115 年 Q1–Q3 累計'], ['2026 年 Q1–Q3 累計']),
  ]) {
    testWidgets('${screen.runtimeType}：設定開著寫民國年，關掉立刻換成西元年', (tester) async {
      tester.view.physicalSize = const Size(3600, 6000);
      addTearDown(tester.view.reset);
      final settings = _FakeSettings(true);
      await tester.pumpWidget(
        buildProviderTestApp(
          screen,
          overrides: [
            settingsProvider.overrideWith(() => settings),
            watchlistProvider.overrideWith(_FakeWatchlist.new),
            revenueOverviewProvider.overrideWith(_FakeRevenue.new),
            quarterlyReportOverviewProvider.overrideWith(_FakeQuarterly.new),
            stockDetailProvider.overrideWith2(_FakeStockDetail.new),
            tpexClientProvider.overrideWithValue(client),
          ],
          zhTranslations: true,
        ),
      );
      await tester.pumpAndSettle();

      void expectShown(List<String> shown, List<String> hidden) {
        for (final text in shown) {
          expect(find.text(text), findsOneWidget, reason: text);
        }
        for (final text in hidden) {
          expect(find.text(text), findsNothing, reason: text);
        }
      }

      expectShown(roc, western);
      settings.setRocYear(false);
      await tester.pump();
      expectShown(western, roc);

      // 產業 EPS 的 provider 有保活計時器，卸載後讓它跑完
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: ApiConfig.keepAliveMin));
    });
  }
}
