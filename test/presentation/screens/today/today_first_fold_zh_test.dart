// 真實 zh-TW 翻譯下今日頁第一屏放不放得下。key 字串比實際文字長，會把提示
// 擠成好幾行；zhTranslations 會寫入全域翻譯且不還原，所以獨立成檔
// （見 buildProviderTestApp 的說明）
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/data/models/twse/twse_market_index.dart';
import 'package:daredevil/domain/models/industry_ranking.dart';
import 'package:daredevil/domain/services/update/history_catch_up.dart';
import 'package:daredevil/presentation/providers/close_summary_provider.dart';
import 'package:daredevil/presentation/providers/history_catch_up_provider.dart';
import 'package:daredevil/presentation/providers/industry_ranking_provider.dart';
import 'package:daredevil/presentation/providers/market_overview_provider.dart';
import 'package:daredevil/presentation/providers/mode_recommendation_provider.dart';
import 'package:daredevil/presentation/providers/pinned_thesis_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/today_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';
import 'package:daredevil/presentation/screens/today/today_screen.dart';
import 'package:daredevil/presentation/screens/today/widgets/data_stale_banner.dart';
import 'package:daredevil/presentation/screens/today/widgets/history_catch_up_banner.dart';
import 'package:daredevil/presentation/widgets/section_header.dart';

import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

class _FixedClock implements AppClock {
  const _FixedClock(this.fixed);
  final DateTime fixed;
  @override
  DateTime now() => fixed;
}

class _Today extends TodayNotifier {
  @override
  TodayState build() => TodayState(
    dataDate: DateTime(2026, 9, 16),
    lastUpdate: DateTime(2026, 9, 16),
  );
  @override
  Future<void> loadData() async {}
}

/// 接近實機的大盤資料（指數＋走勢、漲跌家數、成交額歷史）：只有漲跌家數
/// 時舊版儀表板只渲染一小塊，第一屏測試會新舊版面都過、分辨不出來
MarketOverviewState _realisticMarket() {
  final history = List.generate(60, (i) => 47000.0 + i * 15);
  return MarketOverviewState(
    indices: [
      TwseMarketIndex(
        date: DateTime(2026, 9, 24),
        name: MarketIndexNames.taiex,
        close: 48024.6,
        change: -132.69,
        changePercent: -0.28,
      ),
      TwseMarketIndex(
        date: DateTime(2026, 9, 24),
        name: MarketIndexNames.tpexIndex,
        close: 285.3,
        change: 0.28,
        changePercent: 0.1,
      ),
    ],
    indexHistory: {MarketIndexNames.taiex: history},
    advanceDeclineByMarket: const {
      MarketCode.twse: AdvanceDecline(
        advance: 408,
        decline: 667,
        unchanged: 149,
      ),
    },
    historyTrends: HistoryTrends(
      turnover: {
        MarketCode.twse: [
          for (var i = 0; i < 20; i++)
            (date: DateTime(2026, 9, 1 + i), value: 7000.0 + i * 10),
        ],
      },
    ),
  );
}

class _Market extends MarketOverviewNotifier {
  @override
  MarketOverviewState build() => _realisticMarket();
  @override
  Future<void> loadData() async {}
}

class _Watchlist extends WatchlistNotifier {
  @override
  WatchlistState build() => WatchlistState();
  @override
  Future<void> loadData() async {}
}

class _Settings extends SettingsNotifier {
  @override
  SettingsState build() => const SettingsState();
}

class _NoPinnedThesis extends PinnedThesisNotifier {
  @override
  Future<PinnedThesisState> build() =>
      SynchronousFuture(const PinnedThesisState());
}

class _CatchUp extends HistoryCatchUpNotifier {
  @override
  HistoryCatchUpState build() => HistoryCatchUpState(
    phase: HistoryCatchUpPhase.running,
    checked: true,
    work: HistoryCatchUpWork({
      for (final stage in HistoryCatchUpStage.values)
        stage: (remaining: 60, total: 100),
    }),
    stage: HistoryCatchUpStage.prices,
    day: DateTime(2026, 3, 2),
  );
}

void main() {
  setUpAll(setupTestLocalization);

  // 資料日 9/16、時鐘 9/18 17:00 → 落後 2 個交易日（落後提示）；
  // 加上補過去資料的進度，兩條提示是常見的最多情況。
  testWidgets('🚨 390×844、兩條提示時「今日訊號」標題在第一屏', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      buildProviderTestApp(
        const TodayScreen(),
        zhTranslations: true,
        overrides: [
          todayProvider.overrideWith(_Today.new),
          appClockProvider.overrideWithValue(
            _FixedClock(DateTime(2026, 9, 18, 17)),
          ),
          historyCatchUpProvider.overrideWith(_CatchUp.new),
          watchlistProvider.overrideWith(_Watchlist.new),
          marketOverviewProvider.overrideWith(_Market.new),
          settingsProvider.overrideWith(_Settings.new),
          modeRecommendationsProvider.overrideWith(
            (ref, mode) => SynchronousFuture(const []),
          ),
          modeRecommendationsReadyProvider.overrideWithValue(true),
          pinnedThesisProvider.overrideWith(_NoPinnedThesis.new),
          pullbackPauseProvider.overrideWithValue(null),
          institutionalPendingMarketsProvider.overrideWithValue(const {}),
          closeSummaryProvider.overrideWith((ref) => SynchronousFuture(null)),
          // 實機族群排行都有資料（沒資料時是 0 高度，量不到它佔的位置）
          industryRankingProvider.overrideWith(
            (ref, window) async => const [
              IndustryRanking(
                industry: '半導體業',
                momentumPct: 12.3,
                memberCount: 42,
                institutionalNetShares: 5000000,
                advancingRatio: 0.73,
                topMembers: [],
              ),
            ],
          ),
        ],
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    // 族群排行放上畫面後，下一個 frame 才有資料
    await tester.pump();

    final header = find.widgetWithIcon(SectionHeader, Icons.trending_up);
    expect(find.byType(DataStaleBanner), findsOneWidget);
    expect(find.byType(HistoryCatchUpBanner), findsOneWidget);
    expect(find.textContaining('正在補過去的行情'), findsOneWidget);
    expect(header, findsOneWidget);
    // 底部導覽列約 80pt 會蓋住內容（測試裡沒有 Shell）
    expect(tester.getBottomLeft(header).dy, lessThanOrEqualTo(844 - 80));
    // 族群卡片進場動畫計時器推完（載入翻譯會晚一個 frame 才開始）
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
  });
}
