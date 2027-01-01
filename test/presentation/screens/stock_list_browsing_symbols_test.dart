// 從股票清單點某一列進個股頁，要帶著「畫面上的順序」，個股頁才有上一檔／
// 下一檔。每個清單一條：順序要跟畫面一樣（排序、檢視切換之後的），不是資料
// 原本的順序。今日頁、自選、收盤摘要、持倉明細在各自的測試檔。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:daredevil/core/constants/app_routes.dart';
import 'package:daredevil/core/extensions/router_extensions.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/dao/institutional_dao.dart';
import 'package:daredevil/data/database/dao/quarterly_report_dao.dart';
import 'package:daredevil/data/database/dao/revenue_dao.dart';
import 'package:daredevil/data/models/tpex/tpex_industry_eps.dart';
import 'package:daredevil/data/models/tpex/tpex_short_sell_ranking.dart';
import 'package:daredevil/domain/models/industry_ranking.dart';
import 'package:daredevil/domain/services/news/heat_calculator.dart';
import 'package:daredevil/presentation/providers/industry_eps_provider.dart';
import 'package:daredevil/presentation/providers/industry_ranking_provider.dart';
import 'package:daredevil/presentation/providers/institutional_ranking_provider.dart';
import 'package:daredevil/presentation/providers/mode_recommendation_provider.dart';
import 'package:daredevil/presentation/providers/news_heat_provider.dart';
import 'package:daredevil/presentation/providers/pinned_thesis_provider.dart';
import 'package:daredevil/presentation/providers/quarterly_report_overview_provider.dart';
import 'package:daredevil/presentation/providers/revenue_overview_provider.dart';
import 'package:daredevil/presentation/providers/scan_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/short_sell_ranking_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';
import 'package:daredevil/presentation/screens/industry/industry_eps_screen.dart';
import 'package:daredevil/presentation/screens/institutional/institutional_ranking_screen.dart';
import 'package:daredevil/presentation/screens/news/heat_analysis_tab.dart';
import 'package:daredevil/presentation/screens/quarterly/quarterly_report_overview_screen.dart';
import 'package:daredevil/presentation/screens/revenue/revenue_overview_screen.dart';
import 'package:daredevil/presentation/screens/scan/scan_screen.dart';
import 'package:daredevil/presentation/screens/short_sell/short_sell_ranking_screen.dart';
import 'package:daredevil/presentation/widgets/industry_ranking_section.dart';
import 'package:daredevil/presentation/widgets/pinned_thesis_section.dart';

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

class _FakeShortSell extends ShortSellRankingNotifier {
  _FakeShortSell(this.rows);
  final List<TpexShortSellRanking> rows;
  @override
  ShortSellRankingState build() => ShortSellRankingState(rankings: rows);
  @override
  Future<void> loadData() async {}
}

class _FakeIndustryEps extends IndustryEpsNotifier {
  _FakeIndustryEps(this.rows);
  final List<TpexIndustryEps> rows;
  @override
  IndustryEpsState build() =>
      IndustryEpsState(allData: rows, selectedIndustry: '半導體業');
  @override
  Future<void> loadData() async {}
}

class _FakeScan extends ScanNotifier {
  _FakeScan(this.initial);
  final ScanState initial;
  @override
  ScanState build() => initial;
  @override
  Future<void> loadData() async {}
}

class _FakePinned extends PinnedThesisNotifier {
  _FakePinned(this.initial);
  final PinnedThesisState initial;
  @override
  Future<PinnedThesisState> build() async => initial;
}

class _FakeSettings extends SettingsNotifier {
  @override
  SettingsState build() => const SettingsState();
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

  /// 把 [screen] 放在可以開個股頁的 router 裡
  Future<void> pumpList(
    WidgetTester tester,
    Widget screen,
    List<Override> overrides, {
    List<String> watched = const [],
    Size size = const Size(5000, 4000),
  }) async {
    tester.view.physicalSize = size;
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
  }

  testWidgets('法人排行：帶過去的＝目前這個檢視（投信賣超）的排行順序', (tester) async {
    await pumpList(tester, const InstitutionalRankingScreen(), [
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
    ]);

    final shown = topToBottom(tester, {
      for (final s in ['1101', '2454', '2603']) s: '名$s',
    });
    expect(shown, ['2603', '1101', '2454']);

    await tester.tap(find.textContaining('名1101'));
    await tester.pumpAndSettle();

    expect(router.state.matchedLocation, AppRoutes.stockDetail('1101'));
    expect(router.state.symbolsExtra, shown);
  });

  testWidgets('月營收：帶過去的＝排序後畫面上的順序', (tester) async {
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
    await pumpList(tester, const RevenueOverviewScreen(), [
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
    expect(router.state.symbolsExtra, shown);
  });

  testWidgets('月營收只看自選：帶過去的只有畫面上那幾檔自選', (tester) async {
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
    await pumpList(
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
    expect(router.state.symbolsExtra, shown);
  });

  testWidgets('季報只看自選：帶過去的只有畫面上那幾檔自選', (tester) async {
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
    await pumpList(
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
    expect(router.state.symbolsExtra, shown);
  });

  testWidgets('季報：帶過去的＝排序後畫面上的順序', (tester) async {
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
    await pumpList(tester, const QuarterlyReportOverviewScreen(), [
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
    expect(router.state.symbolsExtra, shown);
  });

  testWidgets('新聞熱度的焦點股：帶過去的＝目前排序（爆量）的順序', (tester) async {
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
    await pumpList(tester, const HeatAnalysisTab(), [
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

    final shown = topToBottom(tester, {
      for (final s in ['2330', '2408', '1101']) s: '名$s',
    });
    expect(shown, ['2408', '1101', '2330']);

    await tester.tap(find.textContaining('名1101'));
    await tester.pumpAndSettle();

    expect(router.state.matchedLocation, AppRoutes.stockDetail('1101'));
    expect(router.state.symbolsExtra, shown);
  });

  testWidgets('融券賣出排行：帶過去的＝排行順序', (tester) async {
    TpexShortSellRanking row(int rank, String symbol) => TpexShortSellRanking(
      date: DateTime(2026, 9, 28),
      rank: rank,
      symbol: symbol,
      companyName: '名$symbol',
      previousBalance: 100,
      currentBalance: 200,
      shortSell: 50,
    );
    await pumpList(tester, const ShortSellRankingScreen(), [
      shortSellRankingProvider.overrideWith(
        () => _FakeShortSell([row(1, '6488'), row(2, '3105'), row(3, '5347')]),
      ),
    ]);

    final shown = topToBottom(tester, {
      for (final s in ['3105', '6488', '5347']) s: '名$s',
    });
    expect(shown, ['6488', '3105', '5347']);

    await tester.tap(find.textContaining('名3105'));
    await tester.pumpAndSettle();

    expect(router.state.matchedLocation, AppRoutes.stockDetail('3105'));
    expect(router.state.symbolsExtra, shown);
  });

  testWidgets('產業 EPS：帶過去的＝畫面上的順序（EPS 高到低、只有選的產業）', (tester) async {
    TpexIndustryEps row(
      String symbol,
      double eps, {
      String industry = '半導體業',
    }) => TpexIndustryEps(
      symbol: symbol,
      companyName: '名$symbol',
      industry: industry,
      year: 2026,
      quarter: 2,
      eps: eps,
      revenue: 1000,
      operatingProfit: 0,
      netIncome: 100,
    );
    await pumpList(tester, const IndustryEpsScreen(), [
      industryEpsProvider.overrideWith(
        () => _FakeIndustryEps([
          row('3105', 3),
          row('6488', 9),
          row('4123', 5, industry: '生技醫療'),
          row('5347', 1),
        ]),
      ),
    ]);

    final shown = topToBottom(tester, {
      for (final s in ['3105', '6488', '5347']) s: '名$s',
    });
    expect(shown, ['6488', '3105', '5347']);

    await tester.tap(find.textContaining('名3105'));
    await tester.pumpAndSettle();

    expect(router.state.matchedLocation, AppRoutes.stockDetail('3105'));
    expect(router.state.symbolsExtra, shown);
  });

  testWidgets('掃描：帶過去的＝觀察區在前、訊號區在後（觀察區展開時的畫面順序）', (tester) async {
    ScanStockItem item(String symbol) =>
        ScanStockItem(symbol: symbol, stockName: '名$symbol', score: 50);
    await pumpList(tester, const ScanScreen(), [
      settingsProvider.overrideWith(_FakeSettings.new),
      scanProvider.overrideWith(
        () => _FakeScan(
          ScanState(
            dataDate: DateTime(2026, 12, 25),
            hasMore: false,
            totalCount: 2,
            stocks: [item('2330'), item('2317')],
            observations: [item('2603'), item('1101')],
          ),
        ),
      ),
    ], size: const Size(1260, 6000)); // 420 寬：單欄，由上到下就是順序
    await tester.tap(find.text('scan.observationZone'));
    await tester.pumpAndSettle();
    final shown = topToBottom(tester, {
      for (final s in ['2330', '2317', '2603', '1101']) s: s,
    });
    expect(shown, ['2603', '1101', '2330', '2317']);

    await tester.tap(find.text('2330'));
    await tester.pumpAndSettle();

    expect(router.state.matchedLocation, AppRoutes.stockDetail('2330'));
    expect(router.state.symbolsExtra, shown);
  });

  testWidgets('掃描：觀察區收合著，帶過去的只有訊號區', (tester) async {
    ScanStockItem item(String symbol) =>
        ScanStockItem(symbol: symbol, stockName: '名$symbol', score: 50);
    await pumpList(tester, const ScanScreen(), [
      settingsProvider.overrideWith(_FakeSettings.new),
      scanProvider.overrideWith(
        () => _FakeScan(
          ScanState(
            dataDate: DateTime(2026, 12, 25),
            hasMore: false,
            totalCount: 2,
            stocks: [item('2330'), item('2317')],
            observations: [item('2603'), item('1101')],
          ),
        ),
      ),
    ], size: const Size(1260, 6000));
    expect(find.text('scan.observationZone'), findsOneWidget);
    expect(find.text('2603'), findsNothing, reason: '前提：觀察區收合著');

    await tester.tap(find.text('2330'));
    await tester.pumpAndSettle();

    expect(router.state.matchedLocation, AppRoutes.stockDetail('2330'));
    expect(router.state.symbolsExtra, ['2330', '2317']);
  });

  PinnedThesisEntry thesis(int id, String symbol, String status) =>
      PinnedThesisEntry(
        id: id,
        symbol: symbol,
        pinnedDate: DateTime(2026, 7),
        referencePrice: 100,
        mode: 'strength',
        triggeredRules: '[]',
        scoreShort: 20,
        scoreLong: 30,
        status: status,
        createdAt: DateTime(2026, 7),
        updatedAt: DateTime(2026, 7),
      );
  final pinned = PinnedThesisState(
    active: [thesis(1, '2454', 'ACTIVE'), thesis(2, '1101', 'ACTIVE')],
    invalidated: [
      thesis(3, '2454', 'INVALIDATED'),
      thesis(4, '2330', 'INVALIDATED'),
    ],
  );

  testWidgets('釘選論點的卡片（警示頁）：帶過去的只有列出來的已失效那幾檔', (tester) async {
    await pumpList(tester, const PinnedThesisSection(invalidatedOnly: true), [
      pinnedThesisProvider.overrideWith(() => _FakePinned(pinned)),
    ]);
    expect(find.textContaining('1101'), findsNothing, reason: '前提：有效的沒列');
    final shown = topToBottom(tester, {
      for (final s in ['2330', '2454']) s: s,
    });
    expect(shown, ['2454', '2330']);

    await tester.tap(find.textContaining('2330'));
    await tester.pumpAndSettle();

    expect(router.state.matchedLocation, AppRoutes.stockDetail('2330'));
    expect(router.state.symbolsExtra, shown);
  });

  testWidgets('釘選論點的卡片：帶過去的＝畫面上的順序，同一檔只算一次', (tester) async {
    await pumpList(tester, const PinnedThesisSection(), [
      pinnedThesisProvider.overrideWith(() => _FakePinned(pinned)),
    ]);

    expect(find.textContaining('2454'), findsNWidgets(2), reason: '前提：有兩張卡');
    final shown = topToBottom(tester, {
      for (final s in ['2330', '1101', '2454']) s: s,
    });
    expect(shown, ['2454', '1101', '2330']);

    await tester.tap(find.textContaining('1101'));
    await tester.pumpAndSettle();

    expect(router.state.matchedLocation, AppRoutes.stockDetail('1101'));
    expect(router.state.symbolsExtra, shown);
  });

  group('族群的成分股面板', () {
    const members = [
      IndustryMember(symbol: '2454', name: '名2454', retPct: 20),
      IndustryMember(symbol: '1101', name: '名1101', retPct: 5),
      IndustryMember(symbol: '2330', name: '名2330', retPct: 1),
    ];
    final overrides = [
      industryRankingProvider.overrideWith(
        (ref, window) async => const [
          IndustryRanking(
            industry: '半導體業',
            momentumPct: 12.3,
            memberCount: 42,
            institutionalNetShares: 5000000,
            advancingRatio: 0.7,
            topMembers: members,
          ),
        ],
      ),
      industryRotationProvider.overrideWith(
        (ref) async => [
          IndustryRotation(
            industry: '航運業',
            memberCount: 20,
            rankJump: 33,
            rank5d: 1,
            rank20d: 34,
            ret5dPct: 7.2,
            ret20dPct: -13.6,
            category: RotationCategory.reboundFromDeep,
            strongListCount: 1,
            topMembers: members.reversed.toList(),
            strongListSymbols: const {'2330'},
          ),
        ],
      ),
    ];
    const section = SingleChildScrollView(child: IndustryRankingSection());

    testWidgets('排行：帶過去的＝面板上的順序', (tester) async {
      await pumpList(tester, section, overrides);
      await tester.tap(find.text('半導體業'));
      await tester.pumpAndSettle();
      final shown = topToBottom(tester, {
        for (final m in members) m.symbol: m.name,
      });
      expect(shown, ['2454', '1101', '2330']);

      await tester.tap(find.text('名1101'));
      await tester.pumpAndSettle();

      expect(router.state.matchedLocation, AppRoutes.stockDetail('1101'));
      expect(router.state.symbolsExtra, shown);
    });

    testWidgets('轉向：帶過去的＝面板上的順序', (tester) async {
      await pumpList(tester, section, overrides);
      await tester.tap(find.text('today.industryRotation'));
      await tester.pumpAndSettle();
      // key 字串比實際的中文寬很多，會假溢位（同 industry_rotation_section_test）
      tester.takeException();
      await tester.tap(find.text('航運業'));
      await tester.pumpAndSettle();
      final shown = topToBottom(tester, {
        for (final m in members) m.symbol: m.name,
      });
      expect(shown, ['2330', '1101', '2454']);

      await tester.tap(find.text('名1101'));
      await tester.pumpAndSettle();

      expect(router.state.matchedLocation, AppRoutes.stockDetail('1101'));
      expect(router.state.symbolsExtra, shown);
    });
  });
}
