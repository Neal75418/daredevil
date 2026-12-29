// 整頁的股票清單點某一列進個股頁之前，要先把「畫面上的順序」交給瀏覽脈絡，
// 個股頁才有上一檔／下一檔。每個清單一條：順序要跟畫面一樣（排序、檢視
// 切換之後的），不是資料原本的順序。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:daredevil/core/constants/app_routes.dart';
import 'package:daredevil/data/database/dao/institutional_dao.dart';
import 'package:daredevil/data/database/dao/quarterly_report_dao.dart';
import 'package:daredevil/data/database/dao/revenue_dao.dart';
import 'package:daredevil/domain/services/news/heat_calculator.dart';
import 'package:daredevil/presentation/providers/institutional_ranking_provider.dart';
import 'package:daredevil/presentation/providers/mode_recommendation_provider.dart';
import 'package:daredevil/presentation/providers/news_heat_provider.dart';
import 'package:daredevil/presentation/providers/quarterly_report_overview_provider.dart';
import 'package:daredevil/presentation/providers/revenue_overview_provider.dart';
import 'package:daredevil/presentation/providers/stock_browsing_context_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';
import 'package:daredevil/presentation/screens/institutional/institutional_ranking_screen.dart';
import 'package:daredevil/presentation/screens/news/heat_analysis_tab.dart';
import 'package:daredevil/presentation/screens/quarterly/quarterly_report_overview_screen.dart';
import 'package:daredevil/presentation/screens/revenue/revenue_overview_screen.dart';

import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

class _FakeWatchlist extends WatchlistNotifier {
  _FakeWatchlist(this.watched);
  final List<String> watched;
  @override
  WatchlistState build() => WatchlistState(
    items: [for (final s in watched) WatchlistItemData(symbol: s)],
  );
  @override
  Future<void> loadData() async {}
}

class _FakeInstitutional extends InstitutionalRankingNotifier {
  _FakeInstitutional(this.initial);
  final InstitutionalRankingState initial;
  @override
  InstitutionalRankingState build() => initial;
  @override
  Future<void> loadData() async {}
}

class _FakeRevenue extends RevenueOverviewNotifier {
  _FakeRevenue(this.initial);
  final RevenueOverviewState initial;
  @override
  RevenueOverviewState build() => initial;
  @override
  Future<void> loadData() async {}
}

class _FakeQuarterly extends QuarterlyReportOverviewNotifier {
  _FakeQuarterly(this.initial);
  final QuarterlyReportOverviewState initial;
  @override
  QuarterlyReportOverviewState build() => initial;
  @override
  Future<void> loadData() async {}
}

InstitutionalRankingRow _inst(String symbol) => InstitutionalRankingRow(
  symbol: symbol,
  name: '名$symbol',
  market: 'TWSE',
  netShares: 1000000,
  netAmount: 500000000,
  streakDays: 2,
  isDualSide: false,
);

void main() {
  setUpAll(() async => setupTestLocalization());

  late GoRouter router;

  /// 把 [screen] 放在可以開個股頁的 router 裡，回傳讀瀏覽脈絡用的 container
  Future<ProviderContainer> pumpList(
    WidgetTester tester,
    Widget screen,
    List<Override> overrides, {
    List<String> watched = const [],
  }) async {
    tester.view.physicalSize = const Size(5000, 4000);
    addTearDown(tester.view.resetPhysicalSize);
    router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(body: screen),
        ),
        GoRoute(
          path: AppRoutes.stockDetailTemplate,
          builder: (_, state) =>
              Text('detail ${state.pathParameters['symbol']}'),
        ),
      ],
    );
    await tester.pumpWidget(
      buildProviderTestApp(
        const SizedBox(),
        router: router,
        overrides: [
          watchlistProvider.overrideWith(() => _FakeWatchlist(watched)),
          ...overrides,
        ],
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
  }

  /// [names] 依畫面上由上到下的順序排
  List<String> topToBottom(WidgetTester tester, Map<String, String> names) {
    final symbols = names.keys.toList();
    double y(String symbol) =>
        tester.getTopLeft(find.textContaining(names[symbol]!)).dy;
    return symbols..sort((a, b) => y(a).compareTo(y(b)));
  }

  testWidgets('法人排行：脈絡＝目前這個檢視（投信賣超）的排行順序', (tester) async {
    final container = await pumpList(
      tester,
      const InstitutionalRankingScreen(),
      [
        institutionalRankingProvider.overrideWith(
          () => _FakeInstitutional(
            InstitutionalRankingState(
              view: InstitutionalView.trustSell,
              ranking: InstitutionalRanking(
                date: DateTime(2026, 10, 5),
                foreignBuy: [_inst('2330'), _inst('2317')],
                foreignSell: const [],
                trustBuy: const [],
                trustSell: [_inst('2603'), _inst('1101'), _inst('2454')],
              ),
            ),
          ),
        ),
      ],
    );

    await tester.tap(find.textContaining('名1101'));
    await tester.pumpAndSettle();

    expect(router.state.matchedLocation, AppRoutes.stockDetail('1101'));
    expect(container.read(stockBrowsingContextProvider), [
      '2603',
      '1101',
      '2454',
    ]);
  });

  testWidgets('月營收：脈絡＝排序後畫面上的順序', (tester) async {
    RevenueOverviewRow row(String symbol, double yoy) => RevenueOverviewRow(
      symbol: symbol,
      name: '名$symbol',
      market: 'TWSE',
      revenue: 580000,
      momGrowth: 12,
      yoyGrowth: yoy,
      ytdYoyGrowth: 5,
      isNewHigh: false,
    );
    final container = await pumpList(tester, const RevenueOverviewScreen(), [
      revenueOverviewProvider.overrideWith(
        () => _FakeRevenue(
          RevenueOverviewState(
            overview: RevenueOverview(
              year: 2026,
              month: 7,
              rows: [row('2330', 10), row('2317', 30), row('1101', 20)],
              filedByMarket: const {'TWSE': 3},
            ),
          ),
        ),
      ),
    ]);
    final shown = topToBottom(tester, {
      '2330': '名2330',
      '2317': '名2317',
      '1101': '名1101',
    });
    expect(shown, isNot(['2330', '2317', '1101']), reason: '前提：畫面有重排過');

    await tester.tap(find.textContaining('名1101'));
    await tester.pumpAndSettle();

    expect(router.state.matchedLocation, AppRoutes.stockDetail('1101'));
    expect(container.read(stockBrowsingContextProvider), shown);
  });

  testWidgets('月營收只看自選：脈絡只有畫面上那幾檔自選', (tester) async {
    RevenueOverviewRow row(String symbol, double yoy) => RevenueOverviewRow(
      symbol: symbol,
      name: '名$symbol',
      market: 'TWSE',
      revenue: 580000,
      momGrowth: 12,
      yoyGrowth: yoy,
      ytdYoyGrowth: 5,
      isNewHigh: false,
    );
    final container = await pumpList(
      tester,
      const RevenueOverviewScreen(),
      [
        revenueOverviewProvider.overrideWith(
          () => _FakeRevenue(
            RevenueOverviewState(
              filter: RevenueFilter.watchlist,
              overview: RevenueOverview(
                year: 2026,
                month: 7,
                rows: [row('2330', 10), row('2317', 30), row('1101', 20)],
                filedByMarket: const {'TWSE': 3},
              ),
            ),
          ),
        ),
      ],
      watched: ['2330', '1101'],
    );
    expect(find.textContaining('名2317'), findsNothing);
    final shown = topToBottom(tester, {'2330': '名2330', '1101': '名1101'});

    await tester.tap(find.textContaining('名1101'));
    await tester.pumpAndSettle();

    expect(shown, unorderedEquals(['2330', '1101']));
    expect(container.read(stockBrowsingContextProvider), shown);
  });

  testWidgets('季報只看自選：脈絡只有畫面上那幾檔自選', (tester) async {
    QuarterlyReportOverviewRow row(String symbol, double eps) =>
        QuarterlyReportOverviewRow(
          symbol: symbol,
          name: '名$symbol',
          market: 'TWSE',
          eps: eps,
          netIncome: 1000,
          revenue: 10000,
          priorEps: 1,
        );
    final container = await pumpList(
      tester,
      const QuarterlyReportOverviewScreen(),
      [
        quarterlyReportOverviewProvider.overrideWith(
          () => _FakeQuarterly(
            QuarterlyReportOverviewState(
              filter: QuarterlyFilter.watchlist,
              overview: QuarterlyReportOverview(
                year: 2026,
                quarter: 2,
                rows: [row('2330', 2), row('2317', 9), row('1101', 5)],
                filedByMarket: const {'TWSE': 3},
              ),
            ),
          ),
        ),
      ],
      watched: ['2330', '1101'],
    );
    expect(find.textContaining('名2317'), findsNothing);
    final shown = topToBottom(tester, {'2330': '名2330', '1101': '名1101'});

    await tester.tap(find.textContaining('名1101'));
    await tester.pumpAndSettle();

    expect(shown, unorderedEquals(['2330', '1101']));
    expect(container.read(stockBrowsingContextProvider), shown);
  });

  testWidgets('季報：脈絡＝排序後畫面上的順序', (tester) async {
    QuarterlyReportOverviewRow row(String symbol, double eps) =>
        QuarterlyReportOverviewRow(
          symbol: symbol,
          name: '名$symbol',
          market: 'TWSE',
          eps: eps,
          netIncome: 1000,
          revenue: 10000,
          priorEps: 1,
        );
    final container = await pumpList(
      tester,
      const QuarterlyReportOverviewScreen(),
      [
        quarterlyReportOverviewProvider.overrideWith(
          () => _FakeQuarterly(
            QuarterlyReportOverviewState(
              overview: QuarterlyReportOverview(
                year: 2026,
                quarter: 2,
                rows: [row('2330', 2), row('2317', 9), row('1101', 5)],
                filedByMarket: const {'TWSE': 3},
              ),
            ),
          ),
        ),
      ],
    );
    final shown = topToBottom(tester, {
      '2330': '名2330',
      '2317': '名2317',
      '1101': '名1101',
    });
    expect(shown, isNot(['2330', '2317', '1101']), reason: '前提：畫面有重排過');

    await tester.tap(find.textContaining('名1101'));
    await tester.pumpAndSettle();

    expect(router.state.matchedLocation, AppRoutes.stockDetail('1101'));
    expect(container.read(stockBrowsingContextProvider), shown);
  });

  testWidgets('新聞熱度的焦點股：脈絡＝目前排序（爆量）的順序', (tester) async {
    StockHeat heat(String symbol, int mentions, double ratio) => StockHeat(
      symbol: symbol,
      mentions7d: mentions,
      mentionsPrev21d: 3,
      isSurging: false,
      distinctSources7d: 3,
      hasRiskNews: false,
      isNewEntrant: false,
      surgeRatio: ratio,
    );
    final container = await pumpList(tester, const HeatAnalysisTab(), [
      newsHeatProvider.overrideWith(
        (ref) async => NewsHeatAnalysis(
          themes: const [],
          stocks: [heat('2330', 30, 2), heat('2408', 9, 9), heat('1101', 5, 4)],
          stockNames: const {'2330': '名2330', '2408': '名2408', '1101': '名1101'},
          modeBySymbol: const {},
          priceChangeBySymbol: const {},
          warningBySymbol: const {},
          surgeReliable: true,
        ),
      ),
      pullbackPauseProvider.overrideWithValue(null),
    ]);
    await tester.tap(find.text('news.surgeBadge').first);
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('名1101'));
    await tester.pumpAndSettle();

    expect(router.state.matchedLocation, AppRoutes.stockDetail('1101'));
    expect(container.read(stockBrowsingContextProvider), [
      '2408',
      '1101',
      '2330',
    ]);
  });
}
