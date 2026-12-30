// 上一檔／下一檔只看「這一頁是從哪個清單點進來的」：不是從清單點進來就沒有，
// 上面再疊一頁個股也不影響底下那一頁。走 App 真的路由設定與真的個股頁。
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:daredevil/app/router.dart' as app;
import 'package:daredevil/core/constants/app_routes.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/dao/institutional_dao.dart';
import 'package:daredevil/domain/services/news/stock_name_matcher.dart';
import 'package:daredevil/presentation/providers/comparison_provider.dart';
import 'package:daredevil/presentation/providers/institutional_ranking_provider.dart';
import 'package:daredevil/presentation/providers/price_alert_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/stock_detail_provider.dart';
import 'package:daredevil/presentation/providers/stock_news_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';
import 'package:daredevil/presentation/screens/institutional/institutional_ranking_screen.dart';
import 'package:daredevil/presentation/screens/stock_detail/stock_detail_screen.dart';
import 'package:daredevil/presentation/widgets/news/news_widgets.dart';
import 'package:daredevil/presentation/widgets/stock_nav_bar.dart';

import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

class _Ranking extends InstitutionalRankingNotifier {
  @override
  InstitutionalRankingState build() => InstitutionalRankingState(
    view: InstitutionalView.trustSell,
    ranking: InstitutionalRanking(
      date: DateTime(2026, 10, 5),
      foreignBuy: const [],
      foreignSell: const [],
      trustBuy: const [],
      trustSell: [
        for (final s in ['2603', '1101', '2454'])
          InstitutionalRankingRow(
            symbol: s,
            name: '名$s',
            market: 'TWSE',
            netShares: 1000000,
            netAmount: 500000000,
            streakDays: 2,
            isDualSide: false,
          ),
      ],
    ),
  );
  @override
  Future<void> loadData() async {}
}

class _Watchlist extends WatchlistNotifier {
  @override
  WatchlistState build() => WatchlistState();
  @override
  Future<void> loadData() async {}
}

class _Detail extends StockDetailNotifier {
  _Detail(super.symbol);
  @override
  StockDetailState build() => const StockDetailState();
  @override
  Future<void> loadData() async {}
  @override
  Future<void> loadFundamentals() async {}
  @override
  Future<void> loadInsiderData() async {}
  @override
  Future<void> loadChipData() async {}
}

class _Alerts extends PriceAlertNotifier {
  @override
  PriceAlertState build() => const PriceAlertState();
  @override
  Future<void> loadAlerts() async {}
}

class _Settings extends SettingsNotifier {
  @override
  SettingsState build() => const SettingsState();
}

class _Comparison extends ComparisonNotifier {
  @override
  ComparisonState build() => const ComparisonState(symbols: ['2454', '2330']);
  @override
  Future<void> addStocks(List<String> symbols) async {}
}

void main() {
  setUpAll(() async => setupTestLocalization());

  late GoRouter router;

  Widget buildApp({Brightness brightness = Brightness.light}) =>
      buildProviderTestApp(
        const SizedBox(),
        router: router,
        brightness: brightness,
        switchableTranslations: true,
        overrides: [
          institutionalRankingProvider.overrideWith(_Ranking.new),
          watchlistProvider.overrideWith(_Watchlist.new),
          stockDetailProvider.overrideWith2(_Detail.new),
          priceAlertProvider.overrideWith(_Alerts.new),
          settingsProvider.overrideWith(_Settings.new),
          comparisonProvider.overrideWith(_Comparison.new),
          primaryRuleAccuracySummaryProvider.overrideWith(
            (ref, symbol) async => null,
          ),
          // 每一檔的新聞都提到 2603（它也在排行裡）
          stockNewsProvider.overrideWith(
            (ref, symbol) async => StockNews(
              items: [
                NewsItemEntry(
                  id: 'n',
                  source: '鉅亨網',
                  title: '新聞標題',
                  url: 'https://example.com/n',
                  category: 'OTHER',
                  publishedAt: DateTime(2026, 10, 5),
                  fetchedAt: DateTime(2026, 10, 5),
                ),
              ],
              otherStocksByNewsId: const {
                'n': ['2603'],
              },
              nameStatus: StockNameStatus.matched,
            ),
          ),
        ],
      );

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  /// 打開法人排行，點 [symbol] 那一列進個股頁
  Future<void> openFromRanking(WidgetTester tester, String symbol) async {
    tester.view.physicalSize = const Size(3000, 4000);
    addTearDown(tester.view.resetPhysicalSize);
    router = GoRouter(
      initialLocation: AppRoutes.institutionalRanking,
      routes: app.router.configuration.routes,
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(buildApp());
    await settle(tester);
    await tester.tap(find.textContaining('名$symbol'));
    await settle(tester);
  }

  /// 最上面那一頁個股的（代號，導覽列）；沒有導覽列＝null
  (String, String?) top(WidgetTester tester) {
    final page = find.byType(StockDetailScreen).last;
    final bars = tester.widgetList<StockNavBar>(
      find.descendant(of: page, matching: find.byType(StockNavBar)),
    );
    final bar = bars.isEmpty ? null : bars.single;
    return (
      tester.widget<StockDetailScreen>(page).symbol,
      bar == null
          ? null
          : '${bar.prev}<${bar.position}/${bar.total}>${bar.next}',
    );
  }

  testWidgets('從清單進個股再返回，改從比較頁點清單裡的另一檔：沒有上一檔／下一檔', (tester) async {
    await openFromRanking(tester, '1101');
    expect(top(tester), ('1101', '2603<2/3>2454'));

    router.pop();
    await settle(tester);
    expect(find.byType(InstitutionalRankingScreen), findsOneWidget);
    router.push(AppRoutes.compare);
    await settle(tester);
    await tester.tap(
      find.ancestor(
        of: find.textContaining('2454'),
        matching: find.byType(InputChip),
      ),
    );
    await settle(tester);

    expect(top(tester), ('2454', null));
  });

  testWidgets('個股頁的新聞分頁點清單裡的另一檔：那一頁沒有，返回後底下那一頁照樣能翻', (tester) async {
    await openFromRanking(tester, '1101');
    await tester.tap(find.text('新聞'));
    await settle(tester);

    await tester.tap(find.widgetWithText(NewsStockChip, '2603'));
    await settle(tester);
    expect(top(tester), ('2603', null));

    router.pop();
    await settle(tester);
    expect(top(tester), ('1101', '2603<2/3>2454'));

    await tester.tap(find.byIcon(Icons.chevron_right));
    await settle(tester);
    expect(top(tester).$2, '1101<3/3>null', reason: '返回後還能接著往下翻');
  });

  testWidgets('沒帶清單開個股頁（通知、搜尋）：沒有上一檔／下一檔', (tester) async {
    await openFromRanking(tester, '1101');
    router.push(AppRoutes.stockDetail('2454'));
    await settle(tester);
    expect(top(tester), ('2454', null));
  });

  testWidgets('在個股頁換主題、換語言：上一檔／下一檔還在', (tester) async {
    await openFromRanking(tester, '1101');

    await tester.pumpWidget(buildApp(brightness: Brightness.dark));
    await settle(tester);
    final page = tester.element(find.byType(StockDetailScreen));
    expect(Theme.of(page).brightness, Brightness.dark, reason: '前提');
    expect(top(tester), ('1101', '2603<2/3>2454'));

    expect(find.text('新聞'), findsOneWidget, reason: '前提：原本是中文');
    await tester.runAsync(() => page.setLocale(const Locale('en', 'US')));
    await settle(tester);
    expect(find.text('News'), findsOneWidget, reason: '前提');
    expect(top(tester), ('1101', '2603<2/3>2454'));
  });

  testWidgets('路由重新整理（帶的清單會編碼再解回來）：上一檔／下一檔還在', (tester) async {
    await openFromRanking(tester, '1101');

    router.refresh();
    await settle(tester);

    expect(router.state.extra, isNot(isA<List<String>>()), reason: '前提：解過碼');
    expect(top(tester), ('1101', '2603<2/3>2454'));
  });
}
