import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/dao/revenue_dao.dart';
import 'package:daredevil/presentation/providers/revenue_overview_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';
import 'package:daredevil/presentation/screens/revenue/revenue_overview_screen.dart';
import 'package:daredevil/presentation/widgets/revenue_yoy_histogram.dart';

import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

class _FakeRevenue extends RevenueOverviewNotifier {
  @override
  RevenueOverviewState build() => RevenueOverviewState(
    overview: RevenueOverview(
      year: 2026,
      month: 7,
      rows: [
        for (final (symbol, yoy) in [
          ('2330', 30.0),
          ('2317', 10.0),
          ('1101', -20.0),
          // 去年同月沒有營收，算不出年增率
          ('6838', null),
        ])
          RevenueOverviewRow(
            symbol: symbol,
            name: '名$symbol',
            market: 'TWSE',
            revenue: 1000,
            momGrowth: 1,
            yoyGrowth: yoy,
            isNewHigh: false,
          ),
      ],
      filedByMarket: const {'TWSE': 4},
    ),
  );
  @override
  Future<void> loadData() async {}
}

class _FakeWatchlist extends WatchlistNotifier {
  @override
  WatchlistState build() => WatchlistState();
  @override
  Future<void> loadData() async {}
}

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  for (final (:zh, :header, :caption) in [
    (zh: true, header: '本月完整(4 家)', caption: '年增中位 +10.0% · 年增為正 67%'),
    (
      zh: false,
      header: 'Month complete (4 companies)',
      caption: 'Median YoY +10.0% · 67% positive',
    ),
  ]) {
    testWidgets('家數只在頁首寫一次，分佈圖不另寫一個（${zh ? '中文' : '英文'}）', (tester) async {
      tester.view.physicalSize = const Size(5000, 4000);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        buildProviderTestApp(
          const RevenueOverviewScreen(),
          zhTranslations: zh,
          enTranslations: !zh,
          overrides: [
            revenueOverviewProvider.overrideWith(_FakeRevenue.new),
            watchlistProvider.overrideWith(_FakeWatchlist.new),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(header), findsOneWidget);
      final texts = tester.widgetList<Text>(
        find.descendant(
          of: find.byType(RevenueYoyHistogram),
          matching: find.byType(Text),
        ),
      );
      expect(texts.first.data, caption);
    });
  }
}
