import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:daredevil/core/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daredevil/domain/models/market_regime.dart';
import 'package:go_router/go_router.dart';

import 'package:daredevil/core/constants/scoring_mode.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/presentation/providers/industry_ranking_provider.dart';
import 'package:daredevil/domain/models/industry_ranking.dart';
import 'package:daredevil/data/models/twse/twse_market_index.dart';
import 'package:daredevil/presentation/widgets/section_header.dart';
import 'package:daredevil/presentation/widgets/market_dashboard/market_dashboard.dart';
import 'package:daredevil/presentation/widgets/industry_ranking_section.dart';
import 'package:daredevil/presentation/screens/today/widgets/history_catch_up_banner.dart';
import 'package:daredevil/presentation/screens/today/widgets/market_summary_strip.dart';
import 'package:daredevil/presentation/screens/today/widgets/signal_card_guide_sheet.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/app_routes.dart';
import 'package:daredevil/core/extensions/router_extensions.dart';
import 'package:daredevil/core/l10n/app_strings.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/presentation/providers/live_quote_provider.dart';
import 'package:daredevil/domain/models/live_quote.dart';
import 'package:daredevil/domain/services/update_service.dart';
import 'package:daredevil/domain/services/update/history_catch_up.dart';
import 'package:daredevil/presentation/providers/data_update_epoch_provider.dart';
import 'package:daredevil/presentation/providers/history_catch_up_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';

import 'package:daredevil/presentation/providers/market_overview_provider.dart';
import 'package:daredevil/presentation/providers/mode_recommendation_provider.dart';
import 'package:daredevil/presentation/providers/pinned_thesis_provider.dart';
import 'package:daredevil/presentation/providers/selected_mode_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/today_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';
import 'package:daredevil/presentation/screens/today/today_screen.dart';
import 'package:daredevil/presentation/screens/today/widgets/data_stale_banner.dart';
import 'package:daredevil/presentation/screens/today/widgets/quarterly_filing_entry.dart';
import 'package:daredevil/presentation/screens/today/widgets/revenue_filing_entry.dart';
import 'package:daredevil/presentation/widgets/score_tier_badge.dart';
import 'package:daredevil/presentation/widgets/stock_card.dart';
import 'package:daredevil/presentation/widgets/stock_preview_sheet.dart';
import 'package:daredevil/presentation/widgets/shimmer_loading.dart';
import 'package:daredevil/presentation/widgets/empty_state.dart';
import 'package:daredevil/presentation/widgets/update_progress_banner.dart';
import 'package:daredevil/presentation/widgets/themed_refresh_indicator.dart';

import 'package:daredevil/domain/models/close_summary.dart';
import 'package:daredevil/presentation/providers/close_summary_provider.dart';
import 'package:daredevil/presentation/screens/today/widgets/close_summary_entry_card.dart';
import 'package:daredevil/presentation/widgets/pinned_thesis_section.dart';

import '../../../helpers/contrast_helpers.dart';
import '../../../helpers/phone_layout_helpers.dart';
import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

// ==========================================
// Fake Notifiers
// ==========================================

class FakeTodayNotifier extends TodayNotifier {
  TodayState initialState = const TodayState();
  int runUpdateCalls = 0;
  List<String> updateErrors = const [];

  @override
  TodayState build() => initialState;

  @override
  Future<void> loadData() async {}

  int reloadCalls = 0;

  /// 模擬重讀 DB 後的狀態（例如 launchd 已在 App 外寫入新資料）
  TodayState? stateAfterReload;

  @override
  Future<void> reloadAfterResume() async {
    reloadCalls++;
    if (stateAfterReload case final s?) state = s;
  }

  @override
  Future<UpdateResult> runUpdate({bool force = false}) async {
    runUpdateCalls++;
    return UpdateResult(date: DateTime(2026, 9, 18))
      ..success = true
      ..errors = updateErrors;
  }
}

class _SettableTodayNotifier extends FakeTodayNotifier {
  void set(TodayState next) => state = next;
}

class _PullbackModeNotifier extends SelectedModeNotifier {
  @override
  ScoringMode build() => ScoringMode.weaknessObserve;
}

class _StrengthModeNotifier extends SelectedModeNotifier {
  @override
  ScoringMode build() => ScoringMode.strengthObserve;
}

final _catchUpRunning = HistoryCatchUpState(
  phase: HistoryCatchUpPhase.running,
  checked: true,
  work: HistoryCatchUpWork({
    for (final stage in HistoryCatchUpStage.values)
      stage: (remaining: 60, total: 100),
  }),
  stage: HistoryCatchUpStage.prices,
  day: DateTime(2026, 3, 2),
);

class _CatchUp extends HistoryCatchUpNotifier {
  _CatchUp(this.initial);
  final HistoryCatchUpState initial;
  final calls = <String>[];
  @override
  HistoryCatchUpState build() => initial;
  @override
  void pause() {
    calls.add('pause');
    state = HistoryCatchUpState(
      phase: HistoryCatchUpPhase.paused,
      checked: true,
      work: state.work,
    );
  }

  @override
  void start() => calls.add('start');
}

class _FixedClock implements AppClock {
  const _FixedClock(this.fixed);
  final DateTime fixed;
  @override
  DateTime now() => fixed;
}

class FakeWatchlistNotifier extends WatchlistNotifier {
  WatchlistState initialState = WatchlistState();

  @override
  WatchlistState build() => initialState;

  @override
  Future<void> loadData() async {}

  @override
  Future<void> loadMore() async {}

  @override
  void setSearchQuery(String query) {}

  @override
  void setSort(WatchlistSort sort) {}

  @override
  void setGroup(WatchlistGroup group) {}

  @override
  Future<bool> addStock(String symbol) async => true;

  @override
  Future<bool> removeStock(String symbol) async => true;

  @override
  Future<void> restoreStock(String symbol) async {}
}

class FakeMarketOverviewNotifier extends MarketOverviewNotifier {
  MarketOverviewState initialState = const MarketOverviewState();

  /// 設定後 loadData 會卡住直到完成（模擬網路慢）
  static Completer<void>? hold;

  /// loadData 被呼叫的次數（跨實例累計；讀前後差值）
  static int loadCalls = 0;

  @override
  MarketOverviewState build() => initialState;

  @override
  Future<void> loadData() async {
    loadCalls++;
    await hold?.future;
  }

  /// 不改 state：真的會先標成載入中，而這裡的 loadData 不會把它改回來
  @override
  Future<void> loadDataAfter(Future<void> ready) async {
    await ready;
    await loadData();
  }
}

class _NoPinnedThesis extends PinnedThesisNotifier {
  @override
  Future<PinnedThesisState> build() =>
      SynchronousFuture(const PinnedThesisState());
}

/// 等待那段用真的實作，只有實際載入換成計數
class _WaitingMarketNotifier extends MarketOverviewNotifier {
  int loads = 0;

  /// [loadData] 之後的狀態；null 表示一直停在載入中
  MarketOverviewState? loaded = const MarketOverviewState();

  @override
  Future<void> loadData() async {
    loads++;
    if (loaded case final next?) state = next;
  }

  void set(MarketOverviewState next) => state = next;
}

class FakeSettingsNotifier extends SettingsNotifier {
  SettingsState initialState = const SettingsState();

  @override
  SettingsState build() => initialState;

  @override
  void setThemeMode(ThemeMode mode) {}

  @override
  void setShowROCYear(bool value) {}

  @override
  void setShowWarningBadges(bool value) {}

  @override
  void setInsiderNotifications(bool value) {}

  @override
  void setDisposalUrgentAlerts(bool value) {}

  @override
  void setLimitAlerts(bool value) {}

  @override
  void setAutoUpdateEnabled(bool value) {}
}

// ==========================================
// Tests
// ==========================================

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  void widenViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(5000, 8000);
    addTearDown(() => tester.view.resetPhysicalSize());
  }

  Widget buildTestWidget({
    TodayState? todayState,
    WatchlistState? watchlistState,
    MarketOverviewState? marketState,
    SettingsState? settingsState,
    Brightness brightness = Brightness.light,
    Future<List<ModeRecommendation>> Function(Ref, ScoringMode)?
    modeRecommendations,
    AppClock? clock,
    FakeTodayNotifier? todayNotifier,
    MarketOverviewNotifier? marketNotifier,
    _CatchUp? catchUp,
    GoRouter? router,
    List<Override> extraOverrides = const [],
    Widget Function(Widget screen)? wrap,
    _LiveCenter? liveCenter,
    CloseSummary? closeSummary,
    Future<CloseSummary?> Function()? closeSummaryFn,
    MarketRegimeReading? pullbackPause,
    Set<String> institutionalPending = const {},
  }) {
    final today = todayState ?? const TodayState();
    final watchlist = watchlistState ?? WatchlistState();
    final market = marketState ?? const MarketOverviewState();
    final settings = settingsState ?? const SettingsState();
    const screen = TodayScreen();
    return buildProviderTestApp(
      wrap?.call(screen) ?? screen,
      overrides: [
        ...extraOverrides,
        todayProvider.overrideWith(() {
          final n = todayNotifier ?? FakeTodayNotifier();
          n.initialState = today;
          return n;
        }),
        if (clock != null) appClockProvider.overrideWithValue(clock),
        if (catchUp != null) historyCatchUpProvider.overrideWith(() => catchUp),
        watchlistProvider.overrideWith(() {
          final n = FakeWatchlistNotifier();
          n.initialState = watchlist;
          return n;
        }),
        marketOverviewProvider.overrideWith(() {
          if (marketNotifier != null) return marketNotifier;
          final n = FakeMarketOverviewNotifier();
          n.initialState = market;
          return n;
        }),
        settingsProvider.overrideWith(() {
          final n = FakeSettingsNotifier();
          n.initialState = settings;
          return n;
        }),
        // 2026-06-19：3-tab Mode UI 加上。Today 篩選器改 FutureProvider.family，
        // 用 SynchronousFuture 同步 resolve、跳過 loading state、避開
        // CircularProgressIndicator 的 ticker 留下 pending timer 的 test infra bug。
        modeRecommendationsProvider.overrideWith(
          modeRecommendations ?? (ref, mode) => SynchronousFuture(const []),
        ),
        // 跟著上面那份假清單走，不讓今日頁測試去讀共用的 in-memory DB
        modeRecommendationsReadyProvider.overrideWith((ref) {
          final list = ref.watch(
            modeRecommendationsProvider(ScoringMode.momentumEntry),
          );
          return !list.isLoading || list.hasError;
        }),
        pinnedThesisProvider.overrideWith(_NoPinnedThesis.new),
        // 預設沒有回檔暫停，不讓今日頁測試去讀共用的 in-memory DB
        pullbackPauseProvider.overrideWithValue(pullbackPause),
        // 預設法人都到了，同樣不去讀共用的 in-memory DB
        institutionalPendingMarketsProvider.overrideWithValue(
          institutionalPending,
        ),
        // 收盤摘要預設沒有資料（入口卡不顯示），不讓今日頁測試去讀共用的
        // in-memory DB
        closeSummaryProvider.overrideWith(
          (ref) => closeSummaryFn?.call() ?? SynchronousFuture(closeSummary),
        ),
      ],
      brightness: brightness,
      router: router,
      liveQuoteCenter: liveCenter == null ? null : () => liveCenter,
    );
  }

  ModeRecommendation rec(String symbol, {String? trend}) => ModeRecommendation(
    symbol: symbol,
    rank: 1,
    modeScoreShort: 20,
    modeScoreLong: 20,
    reasons: const [],
    stockName: '測試$symbol',
    latestClose: 100,
    priceChange: 1.0,
    trendState: trend,
  );

  testWidgets('🚨 760 寬只排一欄：扣掉左側導覽列後放不下兩欄', (tester) async {
    tester.view.physicalSize = const Size(760, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      buildTestWidget(
        todayState: TodayState(dataDate: DateTime(2026, 9, 24)),
        modeRecommendations: (ref, mode) => SynchronousFuture([
          rec('2330', trend: 'UP'),
          rec('2317', trend: 'UP'),
        ]),
      ),
    );
    await tester.pump(const Duration(seconds: 1));

    expect(
      tester.getTopLeft(find.text('2317')).dy,
      greaterThan(tester.getTopLeft(find.text('2330')).dy),
    );
  });

  // 標籤依注入的時鐘判斷「今天」（原本用 DateTime.now()，與落後提示的
  // 時間來源不一致）。
  group('資料日期標籤', () {
    final now = DateTime(2026, 9, 17, 17);

    test('同一天 → 今日', () {
      expect(formatDataDateLabel(DateTime(2026, 9, 17), now), S.todayDataToday);
    });

    test('前一天 → 昨日', () {
      expect(
        formatDataDateLabel(DateTime(2026, 9, 16), now),
        S.todayDataYesterday,
      );
    });

    test('更早 → M/D', () {
      expect(formatDataDateLabel(DateTime(2026, 9, 14), now), '9/14');
    });
  });

  // 資料日期原本只是一行灰字「M/D」，落後好幾天也看不出來。以交易日判斷
  // 落後：週一早上的上週五資料、連假後的節前資料都不算。
  group('資料落後提示', () {
    Future<FakeTodayNotifier> pumpAt(
      WidgetTester tester, {
      required DateTime? dataDate,
      required DateTime now,
      bool isUpdating = false,
    }) async {
      widenViewport(tester);
      final notifier = FakeTodayNotifier();
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(
            dataDate: dataDate,
            lastUpdate: dataDate,
            isUpdating: isUpdating,
          ),
          clock: _FixedClock(now),
          todayNotifier: notifier,
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      return notifier;
    }

    testWidgets('🚨 落後交易日時顯示提示，並可直接更新', (tester) async {
      final notifier = await pumpAt(
        tester,
        dataDate: DateTime(2026, 9, 14),
        now: DateTime(2026, 9, 18, 17),
      );

      expect(find.text('today.dataStale'), findsOneWidget);
      // 元件內的文字另有真實翻譯測試；這裡驗今日頁傳進去的值
      final banner = tester.widget<DataStaleBanner>(
        find.byType(DataStaleBanner),
      );
      expect(banner.tradingDaysBehind, 4);
      expect(banner.dataDate, DateTime(2026, 9, 14));

      await tester.tap(find.text('today.updateNow'));
      await tester.pump();
      expect(notifier.runUpdateCalls, 1);
    });

    for (final brightness in Brightness.values) {
      testWidgets('更新完有步驟失敗時，訊息列看得清楚（${brightness.name}）', (tester) async {
        widenViewport(tester);
        await tester.pumpWidget(
          buildTestWidget(
            brightness: brightness,
            todayState: TodayState(
              dataDate: DateTime(2026, 9, 14),
              lastUpdate: DateTime(2026, 9, 14),
            ),
            clock: _FixedClock(DateTime(2026, 9, 18, 17)),
            todayNotifier: FakeTodayNotifier()..updateErrors = ['新聞'],
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(find.text('today.updateNow'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));

        Finder inBar(Finder finder) =>
            find.descendant(of: find.byType(SnackBar), matching: finder);
        expect(inBar(find.byIcon(Icons.close)), findsOneWidget);
        expect(inBar(find.byType(Text)), findsNWidgets(2), reason: '內文與「詳情」');
        expect(lowContrastNeutrals(), isEmpty);
      });
    }

    testWidgets('週一早上看上週五資料 → 不提示', (tester) async {
      await pumpAt(
        tester,
        dataDate: DateTime(2026, 9, 18),
        now: DateTime(2026, 9, 21, 9),
      );
      expect(find.text('today.dataStale'), findsNothing);
    });

    testWidgets('更新進行中 → 不提示（進度條已在顯示）', (tester) async {
      await pumpAt(
        tester,
        dataDate: DateTime(2026, 9, 14),
        now: DateTime(2026, 9, 18, 17),
        isUpdating: true,
      );
      expect(find.text('today.dataStale'), findsNothing);
    });

    testWidgets('還沒有任何資料 → 不提示（屬於首次安裝的空狀態）', (tester) async {
      await pumpAt(tester, dataDate: null, now: DateTime(2026, 9, 18, 17));
      expect(find.text('today.dataStale'), findsNothing);
    });
  });

  // 下拉原本只重讀 DB、不抓新資料（台股 App 的慣例是下拉＝抓最新），而且
  // loadData 會把整頁換成骨架、捲動位置跟著消失。
  group('下拉重新整理', () {
    Future<FakeTodayNotifier> pumpAt(
      WidgetTester tester, {
      required DateTime? dataDate,
      required DateTime now,
      bool isLoading = false,
      TodayState? afterReload,
    }) async {
      widenViewport(tester);
      final notifier = FakeTodayNotifier()..stateAfterReload = afterReload;
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(
            dataDate: dataDate,
            lastUpdate: dataDate,
            isLoading: isLoading,
          ),
          clock: _FixedClock(now),
          todayNotifier: notifier,
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      return notifier;
    }

    Future<void> pullToRefresh(WidgetTester tester) async {
      await tester
          .widget<ThemedRefreshIndicator>(find.byType(ThemedRefreshIndicator))
          .onRefresh();
      await tester.pump();
    }

    testWidgets('🚨 資料落後 → 下拉就跑更新', (tester) async {
      final notifier = await pumpAt(
        tester,
        dataDate: DateTime(2026, 9, 14),
        now: DateTime(2026, 9, 18, 17),
      );

      await pullToRefresh(tester);

      expect(notifier.runUpdateCalls, 1);
    });

    testWidgets('資料已是最新 → 不白跑更新，重讀並告知已是最新', (tester) async {
      final notifier = await pumpAt(
        tester,
        dataDate: DateTime(2026, 9, 18),
        now: DateTime(2026, 9, 18, 17),
      );

      await pullToRefresh(tester);

      expect(notifier.runUpdateCalls, 0);
      expect(notifier.reloadCalls, 1, reason: 'App 外的更新要能被帶進來');
      expect(find.text('today.alreadyLatest'), findsOneWidget);
    });

    testWidgets('🚨 先重讀 DB 再判斷：launchd 已寫入今天 → 不白跑更新', (tester) async {
      // App 開著、離開不到 30 分鐘，記憶體還是昨天；DB 其實已有今天
      final notifier = await pumpAt(
        tester,
        dataDate: DateTime(2026, 9, 17),
        now: DateTime(2026, 9, 18, 17),
        afterReload: TodayState(
          dataDate: DateTime(2026, 9, 18),
          lastUpdate: DateTime(2026, 9, 18, 15, 31),
        ),
      );

      await pullToRefresh(tester);

      expect(notifier.reloadCalls, 1);
      expect(notifier.runUpdateCalls, 0);
      expect(find.text('today.alreadyLatest'), findsOneWidget);
    });

    testWidgets('🚨 要跑更新時不必先等大盤的網路載入', (tester) async {
      FakeMarketOverviewNotifier.hold = Completer<void>();
      addTearDown(() => FakeMarketOverviewNotifier.hold = null);
      final notifier = await pumpAt(
        tester,
        dataDate: DateTime(2026, 9, 14),
        now: DateTime(2026, 9, 18, 17),
      );

      unawaited(
        tester
            .widget<ThemedRefreshIndicator>(find.byType(ThemedRefreshIndicator))
            .onRefresh(),
      );
      await tester.pump();

      expect(notifier.runUpdateCalls, 1, reason: '大盤載入卡住也不該擋住更新');
      FakeMarketOverviewNotifier.hold!.complete();
      await tester.pump();
    });

    testWidgets('已有推薦清單時重讀失敗 → 部分錯誤橫幅顯示、不說已是最新', (tester) async {
      widenViewport(tester);
      final notifier = FakeTodayNotifier()
        ..stateAfterReload = TodayState(
          dataDate: DateTime(2026, 9, 18),
          lastUpdate: DateTime(2026, 9, 18),
          error: 'db busy',
        );
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(
            dataDate: DateTime(2026, 9, 18),
            lastUpdate: DateTime(2026, 9, 18),
          ),
          clock: _FixedClock(DateTime(2026, 9, 18, 17)),
          todayNotifier: notifier,
          modeRecommendations: (ref, mode) =>
              SynchronousFuture([rec('2330', trend: 'UP')]),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      await tester
          .widget<ThemedRefreshIndicator>(find.byType(ThemedRefreshIndicator))
          .onRefresh();
      await tester.pump();

      expect(find.textContaining('db busy'), findsOneWidget);
      expect(find.text('today.alreadyLatest'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('重讀失敗 → 不說「已是最新」', (tester) async {
      await pumpAt(
        tester,
        dataDate: DateTime(2026, 9, 18),
        now: DateTime(2026, 9, 18, 17),
        afterReload: TodayState(
          dataDate: DateTime(2026, 9, 18),
          lastUpdate: DateTime(2026, 9, 18),
          error: 'db busy',
        ),
      );

      await pullToRefresh(tester);

      expect(find.text('today.alreadyLatest'), findsNothing);
      // 重讀失敗會切到錯誤畫面，其進場動畫的 timer 要跑完
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('更新進行中 → 不說「已是最新」', (tester) async {
      await pumpAt(
        tester,
        dataDate: DateTime(2026, 9, 18),
        now: DateTime(2026, 9, 18, 17),
        afterReload: TodayState(
          dataDate: DateTime(2026, 9, 18),
          lastUpdate: DateTime(2026, 9, 18),
          isUpdating: true,
        ),
      );

      await pullToRefresh(tester);

      expect(find.text('today.alreadyLatest'), findsNothing);
    });

    testWidgets('還沒有任何資料 → 下拉就跑更新', (tester) async {
      final notifier = await pumpAt(
        tester,
        dataDate: null,
        now: DateTime(2026, 9, 18, 17),
      );

      await pullToRefresh(tester);

      expect(notifier.runUpdateCalls, 1);
    });

    testWidgets('🚨 推薦清單重算時保留舊清單，不換成轉圈', (tester) async {
      // DB 有變就 bump epoch → 推薦 provider 重算；AsyncValue.when 預設
      // reload 時回到 loading，清單被整塊換掉、捲動位置消失
      widenViewport(tester);
      var calls = 0;
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(
            dataDate: DateTime(2026, 9, 18),
            lastUpdate: DateTime(2026, 9, 18),
          ),
          clock: _FixedClock(DateTime(2026, 9, 18, 17)),
          // 與正式 provider 相同：watch epoch，bump 時以「依賴改變」reload
          modeRecommendations: (ref, mode) {
            final epoch = ref.watch(dataUpdateEpochProvider);
            calls++;
            return epoch == 0
                ? SynchronousFuture([rec('2330', trend: 'UP')])
                : Completer<List<ModeRecommendation>>().future;
          },
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('2330'), findsOneWidget, reason: '前提');

      ProviderScope.containerOf(
        tester.element(find.byType(TodayScreen)),
      ).read(dataUpdateEpochProvider.notifier).bump();
      await tester.pump();
      expect(calls, greaterThan(1), reason: '前提：確實觸發了重算');

      expect(find.text('2330'), findsOneWidget);
    });

    testWidgets('🚨 已有內容時重新載入 → 不換成骨架（保留畫面與捲動位置）', (tester) async {
      await pumpAt(
        tester,
        dataDate: DateTime(2026, 9, 18),
        now: DateTime(2026, 9, 18, 17),
        isLoading: true,
      );

      expect(find.byType(StockListShimmer), findsNothing);
      expect(find.byType(CustomScrollView), findsOneWidget);
    });
  });

  // 所有查詢在同一條資料庫連線上排隊：慢的先送出，訊號就排在它們後面才出來。
  // 要等哪些區塊、失敗與自動重試怎麼算見 today_first_screen_provider_test。
  group('剛開啟時先載入訊號與它上方的區塊，再載入其他慢的', () {
    late _WaitingMarketNotifier market;
    setUp(() => market = _WaitingMarketNotifier());

    // 這三個區塊一掛上就各自查資料庫
    const lowerSections = [
      IndustryRankingSection,
      RevenueFilingEntrySection,
      QuarterlyFilingEntrySection,
    ];

    void expectLowerSections(Matcher matcher) {
      for (final type in lowerSections) {
        // 沒有資料時高度是 0，預設會被當成畫面外而略過
        expect(
          find.byType(type, skipOffstage: false),
          matcher,
          reason: '$type',
        );
      }
    }

    testWidgets('訊號還在算 → 大盤、族群排行、財報入口都還沒開始載入', (tester) async {
      widenViewport(tester);
      final signals = Completer<List<ModeRecommendation>>();
      await tester.pumpWidget(
        buildTestWidget(
          marketNotifier: market,
          modeRecommendations: (ref, mode) => signals.future,
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(market.loads, 0);
      expectLowerSections(findsNothing);
      // 摘要條先佔好位置，大盤開始載入時才不會把剛出現的清單往下推
      expect(
        find.descendant(
          of: find.byType(MarketSummaryStrip),
          matching: find.byType(ShimmerContainer),
        ),
        findsNWidgets(2),
      );
    });

    testWidgets('訊號算完 → 其他區塊開始載入，大盤只載入一次', (tester) async {
      widenViewport(tester);
      final signals = Completer<List<ModeRecommendation>>();
      await tester.pumpWidget(
        buildTestWidget(
          marketNotifier: market,
          modeRecommendations: (ref, mode) => signals.future,
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      signals.complete([rec('2330', trend: 'UP')]);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('2330'), findsOneWidget);
      expect(market.loads, 1);
      expectLowerSections(findsOneWidget);
      // 卡片進場動畫計時器推完
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('🚨 大盤摘要條還沒有數字 → 族群排行、財報入口繼續等', (tester) async {
      // 它們的查詢會插到摘要條最後幾個查詢前面，摘要條晚一秒多才出來
      widenViewport(tester);
      market.loaded = null;
      await tester.pumpWidget(buildTestWidget(marketNotifier: market));
      await tester.pump(const Duration(seconds: 1));
      expect(market.loads, 1, reason: '前提：已經輪到大盤');
      expectLowerSections(findsNothing);

      // 其他大盤區塊還在載入，摘要條有數字就放行
      market.set(
        const MarketOverviewState(
          isLoading: true,
          summaryOnly: true,
          advanceDeclineByMarket: {
            MarketCode.twse: AdvanceDecline(
              advance: 408,
              decline: 667,
              unchanged: 149,
            ),
          },
        ),
      );
      await tester.pump();
      expect(find.textContaining('408'), findsOneWidget);
      expectLowerSections(findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('🚨 大盤先有數字、訊號還沒算完 → 族群排行、財報入口繼續等', (tester) async {
      // 例如訊號還在算時，更新剛好完成、大盤重新載入
      widenViewport(tester);
      final signals = Completer<List<ModeRecommendation>>();
      await tester.pumpWidget(
        buildTestWidget(
          marketNotifier: market,
          modeRecommendations: (ref, mode) => signals.future,
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      market.set(
        const MarketOverviewState(
          advanceDeclineByMarket: {
            MarketCode.twse: AdvanceDecline(
              advance: 408,
              decline: 667,
              unchanged: 149,
            ),
          },
        ),
      );
      await tester.pump();
      expect(find.textContaining('408'), findsOneWidget, reason: '前提');
      expectLowerSections(findsNothing);
    });

    testWidgets('🚨 大盤載入失敗、一直沒有數字 → 族群排行、財報入口照樣載入', (tester) async {
      widenViewport(tester);
      market.loaded = const MarketOverviewState(error: '讀取失敗');
      await tester.pumpWidget(buildTestWidget(marketNotifier: market));
      await tester.pump(const Duration(seconds: 1));

      expectLowerSections(findsOneWidget);
      final rankingSection = find.byType(
        IndustryRankingSection,
        skipOffstage: false,
      );
      final ranking = tester.element(rankingSection);

      // 按重試：大盤回到載入中、仍沒有數字，已經出現的區塊不收掉重載
      market.set(const MarketOverviewState(isLoading: true));
      await tester.pump();
      expectLowerSections(findsOneWidget);
      expect(tester.element(rankingSection), ranking);
    });

    testWidgets('🚨 訊號失敗 → 其他區塊照樣載入', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          marketNotifier: market,
          modeRecommendations: (ref, mode) async =>
              throw const DatabaseException('讀取失敗'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(market.loads, 1);
      expectLowerSections(findsOneWidget);
    });

    testWidgets('🚨 清單上方的收盤摘要還沒算完 → 訊號先顯示，其他慢的繼續等', (tester) async {
      widenViewport(tester);
      final summary = Completer<CloseSummary?>();
      await tester.pumpWidget(
        buildTestWidget(
          marketNotifier: market,
          modeRecommendations: (ref, mode) =>
              SynchronousFuture([rec('2330', trend: 'UP')]),
          closeSummaryFn: () => summary.future,
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('2330'), findsOneWidget);
      expect(market.loads, 0);
      expectLowerSections(findsNothing);

      summary.complete(null);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(market.loads, 1);
      expectLowerSections(findsOneWidget);
      // 卡片進場動畫計時器推完
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('首次載入時整頁換成骨架再換回來 → 收盤摘要不重算', (tester) async {
      widenViewport(tester);
      final signals = Completer<List<ModeRecommendation>>();
      final today = _SettableTodayNotifier();
      var calls = 0;
      await tester.pumpWidget(
        buildTestWidget(
          marketNotifier: market,
          todayNotifier: today,
          modeRecommendations: (ref, mode) => signals.future,
          closeSummaryFn: () async {
            calls++;
            return null;
          },
        ),
      );
      today.set(const TodayState(isLoading: true));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(StockListShimmer), findsOneWidget, reason: '前提');
      today.set(TodayState(dataDate: DateTime(2026, 9, 24)));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.byType(CloseSummaryEntryCard, skipOffstage: false),
        findsOneWidget,
        reason: '前提：換回內容',
      );

      expect(calls, 1);
      // 標題進場動畫計時器推完
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('🚨 載完後切到別的分頁 → 資料更新時不在背景重算訊號', (tester) async {
      widenViewport(tester);
      var calls = 0;
      Widget build({required bool visible}) => buildTestWidget(
        marketNotifier: market,
        modeRecommendations: (ref, mode) {
          ref.watch(dataUpdateEpochProvider);
          calls++;
          return SynchronousFuture(const []);
        },
        wrap: (screen) => TickerMode(enabled: visible, child: screen),
      );
      await tester.pumpWidget(build(visible: true));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(build(visible: false));
      await tester.pump(const Duration(seconds: 1));
      final before = calls;

      ProviderScope.containerOf(
        tester.element(find.byType(TodayScreen)),
      ).read(dataUpdateEpochProvider.notifier).bump();
      await tester.pump(const Duration(seconds: 1));
      expect(calls, before);

      await tester.pumpWidget(build(visible: true));
      await tester.pump(const Duration(seconds: 1));
      expect(calls, before + 1, reason: '回到這一頁才重算');
    });

    testWidgets('🚨 失敗後重試成功 → 不再重複載入大盤', (tester) async {
      widenViewport(tester);
      var calls = 0;
      await tester.pumpWidget(
        buildTestWidget(
          marketNotifier: market,
          modeRecommendations: (ref, mode) async {
            if (++calls == 1) throw StateError('第一次失敗');
            return [rec('2330', trend: 'UP')];
          },
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text(S.retry));
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('2330'), findsOneWidget, reason: '前提：重試成功');
      expect(tester.takeException(), isNull);
      expect(market.loads, 1);
      // 卡片進場動畫計時器推完
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('🚨 訊號還沒算完就切到別的分頁 → 算完後大盤仍會載入', (tester) async {
      widenViewport(tester);
      final signals = Completer<List<ModeRecommendation>>();
      Widget build({required bool visible}) => buildTestWidget(
        marketNotifier: market,
        modeRecommendations: (ref, mode) => signals.future,
        wrap: (screen) => TickerMode(enabled: visible, child: screen),
      );
      await tester.pumpWidget(build(visible: true));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(build(visible: false));
      signals.complete(const []);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(market.loads, 1);
    });
  });

  // 訊號是這個 App 的核心；原本大盤儀表板約佔 4.5 屏、訊號在第 6 屏
  group('資訊層次', () {
    MarketOverviewState marketWithData() => const MarketOverviewState(
      advanceDeclineByMarket: {
        MarketCode.twse: AdvanceDecline(
          advance: 408,
          decline: 667,
          unchanged: 149,
        ),
      },
    );

    Finder signalsHeader() =>
        find.widgetWithIcon(SectionHeader, Icons.trending_up);

    // 族群排行沒資料時是 0 高度（finder 視為不可見）；給一筆才驗得到位置
    final withIndustry = [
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
    ];

    testWidgets('順序：摘要條 → 今日訊號 → 族群排行，完整儀表板不在今日頁', (tester) async {
      // 夠高才能讓三者同時建出來、在同一個捲動位置比較（清單之後的區塊
      // 超出預載範圍就不會建）
      tester.view.physicalSize = const Size(1200, 8000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(dataDate: DateTime(2026, 9, 24)),
          marketState: marketWithData(),
          extraOverrides: withIndustry,
          // 有訊號時清單是一般 SliverList；載入中是 SliverFillRemaining，
          // 會把後面的區塊推出畫面
          modeRecommendations: (ref, mode) =>
              SynchronousFuture([rec('2330', trend: 'UP')]),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      // 族群排行放上畫面後，下一個 frame 才有資料
      await tester.pump();

      final stripY = tester.getTopLeft(find.byType(MarketSummaryStrip)).dy;
      final headerY = tester.getTopLeft(signalsHeader()).dy;
      final industryY = tester
          .getTopLeft(find.byType(IndustryRankingSection))
          .dy;
      expect(stripY, lessThan(headerY));
      expect(headerY, lessThan(industryY));
      expect(find.byType(MarketDashboard), findsNothing);
      // 族群卡片與訊號卡片的進場動畫計時器推完
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('收盤摘要入口卡在大盤摘要條之後、釘選論點之前', (tester) async {
      tester.view.physicalSize = const Size(1200, 8000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(dataDate: DateTime(2026, 9, 24)),
          marketState: marketWithData(),
          closeSummary: CloseSummary(
            dataDate: DateTime(2026, 9, 24),
            pricePendingMarkets: const {},
            institutionalPendingMarkets: const {},
            indexReady: false,
            throttle: null,
            strongListGroupMissing: false,
            sections: const [
              CloseSummarySection(
                isHoldings: false,
                groupId: null,
                groupName: null,
                rows: [
                  CloseSummaryRow(
                    symbol: '2330',
                    name: '台積電',
                    market: 'TWSE',
                    groupId: null,
                    groupName: null,
                    role: GroupRole.other,
                    status: RowDataStatus.ok,
                  ),
                ],
              ),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      final stripY = tester.getTopLeft(find.byType(MarketSummaryStrip)).dy;
      final cardY = tester.getTopLeft(find.byType(CloseSummaryEntryCard)).dy;
      // 沒有釘選論點時那一區高度為 0，算 offstage，要明講不略過
      final pinnedY = tester
          .getTopLeft(find.byType(PinnedThesisSection, skipOffstage: false))
          .dy;
      expect(stripY, lessThan(cardY));
      expect(cardY, lessThan(pinnedY));
      expect(find.byType(Card), findsWidgets);
      await tester.pump(const Duration(seconds: 2));
    });

    // 原大盤卡的「錯誤＋重試」接線從來沒有測試；搬到摘要條時補上
    testWidgets('大盤載入失敗可從摘要條重試', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(dataDate: DateTime(2026, 9, 24)),
          marketState: const MarketOverviewState(error: '網路錯誤'),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      final before = FakeMarketOverviewNotifier.loadCalls;

      await tester.tap(find.text('common.retry'));
      await tester.pump();

      expect(FakeMarketOverviewNotifier.loadCalls, before + 1);
    });

    // 分數、5日／60日、箭頭與走勢圖原本全無說明；入口放標題旁（點徽章會
    // 與「點卡片進個股」衝突）
    testWidgets('今日訊號標題旁的 ⓘ → 開啟「訊號卡怎麼看」', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(dataDate: DateTime(2026, 9, 24)),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(
        find.descendant(
          of: signalsHeader(),
          matching: find.byIcon(Icons.info_outline),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(SignalCardGuideSheet), findsOneWidget);
    });

    // 「弱」的收在清單下面的收合列：收著時不算在上一檔／下一檔裡，展開才算
    for (final (name, expand, expected) in [
      ('收合', false, ['2330', '2454']),
      ('展開', true, ['2330', '2454', '1101']),
    ]) {
      testWidgets('點推薦卡進個股：帶過去的＝看得到的順序（弱的$name）', (tester) async {
        // 420 寬：單欄，由上到下就是順序
        tester.view.physicalSize = const Size(1260, 9000);
        addTearDown(tester.view.resetPhysicalSize);
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => const Scaffold(body: TodayScreen()),
            ),
            GoRoute(
              path: AppRoutes.stockDetailTemplate,
              builder: (_, state) =>
                  Text('detail ${state.pathParameters['symbol']}'),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          buildTestWidget(
            todayState: TodayState(dataDate: DateTime(2026, 9, 24)),
            marketState: marketWithData(),
            router: router,
            modeRecommendations: (ref, mode) => SynchronousFuture([
              rec('2330', trend: 'UP'),
              rec('1101', trend: 'DOWN'),
              rec('2454', trend: 'UP'),
            ]),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        if (expand) {
          await tester.tap(find.byIcon(Icons.expand_more).last);
          await tester.pump(const Duration(seconds: 1));
        }

        final shown = topToBottom(tester, {
          for (final s in ['1101', '2330', '2454'])
            if (find.text(s).evaluate().isNotEmpty) s: s,
        });
        expect(shown, expected);

        await tester.tap(find.text('2454'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));

        expect(find.text('detail 2454'), findsOneWidget);
        expect(router.state.symbolsExtra, shown);
      });
    }

    testWidgets('點摘要條 → 進 /market', (tester) async {
      widenViewport(tester);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: TodayScreen()),
          ),
          GoRoute(
            path: AppRoutes.market,
            builder: (_, _) => const Text('market-page'),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(dataDate: DateTime(2026, 9, 24)),
          marketState: marketWithData(),
          router: router,
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.byType(MarketSummaryStrip));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('market-page'), findsOneWidget);
    });

    // 分頁沒有訊號時，空狀態曾用 SliverFillRemaining 撐滿剩下的畫面，族群
    // 排行與財報入口必定落在第一屏下緣之外、也沒有提示。用手機尺寸（大畫面
    // 任何排版都會過）。
    for (final (name, icon, recs) in [
      (
        '沒有訊號',
        Icons.inbox_outlined,
        (Ref ref, ScoringMode mode) =>
            SynchronousFuture(const <ModeRecommendation>[]),
      ),
      (
        '訊號載入失敗',
        Icons.error_outline_rounded,
        (Ref ref, ScoringMode mode) =>
            Future<List<ModeRecommendation>>.error(StateError('boom')),
      ),
      (
        '網路錯誤',
        Icons.wifi_off_rounded,
        (Ref ref, ScoringMode mode) => Future<List<ModeRecommendation>>.error(
          const SocketException('offline'),
        ),
      ),
    ]) {
      testWidgets('$name時空狀態用精簡版、族群排行緊接在後', (tester) async {
        // 畫面拉高：844 高時測試字型下內容已超過剩餘空間，撐滿與不撐滿
        // 量起來一樣，退化抓不到；1600 高時撐滿會把空狀態拉到近千高
        tester.view.physicalSize = const Size(390, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          buildTestWidget(
            todayState: TodayState(dataDate: DateTime(2026, 9, 24)),
            marketState: marketWithData(),
            modeRecommendations: recs,
            extraOverrides: withIndustry,
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        // 族群排行等清單與它上方的區塊都載完（失敗也算）才掛上，它的資料
        // 再下一幀才到
        await tester.pump();
        // 測試字型會高估文字高度、CI 也沒有中文字型，「第一屏看得到」無法
        // 在這裡精確判斷。這裡驗修法的本質：空狀態是精簡版、不被撐滿，
        // 族群排行緊接在後
        // 2026-09-26 以真實字型在 390×844 量：精簡版 224 高、族群排行頂端
        // 在 702（底部導覽列之上的可見範圍到 764）
        final empty = find.byType(EmptyState);
        final industry = find.byType(IndustryRankingSection);
        expect(find.byIcon(icon), findsOneWidget); // 確認走到該狀態的分支
        expect(tester.widget<EmptyState>(empty).compact, isTrue);
        expect(tester.getSize(empty).height, lessThan(400));
        expect(industry, findsOneWidget);
        expect(
          tester.getTopLeft(industry).dy,
          moreOrLessEquals(tester.getBottomLeft(empty).dy, epsilon: 1),
        );
        // 族群卡片進場動畫計時器推完
        await tester.pump(const Duration(seconds: 2));
      });
    }

    testWidgets('推薦清單為空時族群排行仍在頁面上', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(dataDate: DateTime(2026, 9, 24)),
          modeRecommendations: (ref, mode) => SynchronousFuture(const []),
          extraOverrides: withIndustry,
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.scrollUntilVisible(
        find.byType(IndustryRankingSection),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byType(IndustryRankingSection), findsOneWidget);
      // 族群卡片的進場動畫計時器推完
      await tester.pump(const Duration(seconds: 2));
    });
  });

  // 回檔分頁不顯示強中弱：四條主訊號擇一成立，幾乎每檔只觸發一條，98% 的
  // 卡片都是「弱」——分級在這個分頁沒有資訊量，哪種回檔看規則標籤
  group('回檔分頁不顯示分級', () {
    final pullback = ModeRecommendation(
      symbol: '2330',
      rank: 1,
      modeScoreShort: 15,
      modeScoreLong: 15,
      reasons: const [],
      stockName: '台積電',
      latestClose: 1000,
      priceChange: -1.2,
      trendState: 'UP',
    );

    Future<void> pumpMode(
      WidgetTester tester, {
      required bool pullbackTab,
    }) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(dataDate: DateTime(2026, 9, 24)),
          modeRecommendations: (ref, mode) => SynchronousFuture([pullback]),
          extraOverrides: [
            if (pullbackTab)
              selectedModeProvider.overrideWith(_PullbackModeNotifier.new),
          ],
        ),
      );
      await tester.pump(const Duration(seconds: 1));
    }

    // 卡片自己的朗讀標籤（StockCard 最外層 Semantics 的 label）
    String cardLabel(WidgetTester tester) => tester
        .widget<Semantics>(
          find
              .descendant(
                of: find.byType(StockCard),
                matching: find.byType(Semantics),
              )
              .first,
        )
        .properties
        .label!;

    testWidgets('回檔卡片沒有分級徽章、朗讀標籤不念分數', (tester) async {
      await pumpMode(tester, pullbackTab: true);
      expect(find.byType(ScoreTierBadge), findsNothing);
      expect(cardLabel(tester), contains('台積電')); // 確認讀到的是這張卡
      expect(cardLabel(tester), isNot(contains(S.accessibilityScore(15))));
    });

    testWidgets('從回檔分頁長按的預覽沒有評分區', (tester) async {
      await pumpMode(tester, pullbackTab: true);
      await tester.longPress(find.byType(StockCard));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(StockPreviewSheet), findsOneWidget);
      expect(find.byType(ScoreTierBadge), findsNothing);
      expect(find.text('score.modeRules'), findsNothing);
    });

    testWidgets('起漲分頁照常顯示分級徽章與朗讀分數', (tester) async {
      await pumpMode(tester, pullbackTab: false);
      expect(find.byType(ScoreTierBadge), findsOneWidget);
      expect(cardLabel(tester), contains(S.accessibilityScore(15)));
    });

    // 起漲分頁有未確認上升趨勢的股票時走分艙路徑（前艙＋收合的後艙），
    // 那條路徑也要照常顯示分級
    testWidgets('起漲分頁分艙時前艙卡片照常顯示分級徽章', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(dataDate: DateTime(2026, 9, 24)),
          modeRecommendations: (ref, mode) => SynchronousFuture([
            rec('1111', trend: 'UP'),
            rec('2222', trend: 'DOWN'),
          ]),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      final cards = find.byType(StockCard).evaluate().length;
      expect(cards, greaterThan(0));
      expect(find.byType(ScoreTierBadge), findsNWidgets(cards));
    });
  });

  // 卡片徽章只顯示較高分（5日、60日取大）：朗讀標籤與長按預覽的分數要同
  // 一個，否則卡片寫 30、朗讀唸 15、預覽也畫 15
  group('顯示分數一致', () {
    final mixed = ModeRecommendation(
      symbol: '2208',
      rank: 1,
      modeScoreShort: 15,
      modeScoreLong: 30,
      reasons: const [],
      stockName: '台船',
      latestClose: 19.4,
      priceChange: -1.02,
      trendState: 'UP',
    );

    Future<void> pumpMixed(
      WidgetTester tester, {
      SelectedModeNotifier Function()? modeNotifier,
    }) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(dataDate: DateTime(2026, 9, 24)),
          modeRecommendations: (ref, mode) => SynchronousFuture([mixed]),
          extraOverrides: [
            if (modeNotifier != null)
              selectedModeProvider.overrideWith(modeNotifier),
          ],
        ),
      );
      await tester.pump(const Duration(seconds: 1));
    }

    test('ModeRecommendation.displayScore＝兩者較高', () {
      expect(mixed.displayScore, 30);
    });

    testWidgets('卡片的 score（朗讀標籤用）取較高分', (tester) async {
      await pumpMixed(tester);
      expect(tester.widget<StockCard>(find.byType(StockCard)).score, 30);
    });

    testWidgets('長按預覽的分數取較高分', (tester) async {
      await pumpMixed(tester);
      await tester.longPress(find.byType(StockCard));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final badge = tester.widget<ScoreTierBadge>(
        find.descendant(
          of: find.byType(StockPreviewSheet),
          matching: find.byType(ScoreTierBadge),
        ),
      );
      expect(badge.shortScore, 30);
    });

    // 分數只算這個分頁的規則；掃描、自選頁的預覽是全部規則的總分
    for (final (mode, notifier) in [
      (ScoringMode.momentumEntry, null),
      (ScoringMode.strengthObserve, _StrengthModeNotifier.new),
    ]) {
      testWidgets('🚨 ${mode.name}：長按預覽知道分數只算這個模式的規則', (tester) async {
        await pumpMixed(tester, modeNotifier: notifier);
        await tester.longPress(find.byType(StockCard));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(
          tester
              .widget<StockPreviewSheet>(find.byType(StockPreviewSheet))
              .data
              .scoreMode,
          mode,
        );
      });
    }
  });

  // 補過去資料的進度；沒有任何資料時的空狀態不能跟「今天沒訊號」同一句
  group('全新安裝', () {
    Future<void> pump(
      WidgetTester tester, {
      required DateTime? dataDate,
      _CatchUp? catchUp,
      bool isUpdating = false,
    }) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(
            dataDate: dataDate,
            lastUpdate: dataDate,
            isUpdating: isUpdating,
          ),
          clock: _FixedClock(DateTime(2026, 9, 18, 17)),
          catchUp: catchUp,
        ),
      );
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('正在補過去的資料 → 顯示進度，可以暫停再繼續', (tester) async {
      final catchUp = _CatchUp(_catchUpRunning);
      await pump(tester, dataDate: DateTime(2026, 9, 18), catchUp: catchUp);
      expect(find.byType(HistoryCatchUpBanner), findsOneWidget);

      await tester.tap(find.text('today.catchUp.pause'));
      await tester.pump();
      expect(catchUp.calls, ['pause']);
      await tester.tap(find.text('today.catchUp.resume'));
      expect(catchUp.calls, ['pause', 'start']);
    });

    testWidgets('不必補 → 不顯示', (tester) async {
      await pump(tester, dataDate: DateTime(2026, 9, 18));
      expect(find.byType(HistoryCatchUpBanner), findsNothing);
    });

    testWidgets('更新進行中 → 不顯示（進度條已在）', (tester) async {
      await pump(
        tester,
        dataDate: DateTime(2026, 9, 18),
        catchUp: _CatchUp(_catchUpRunning),
        isUpdating: true,
      );
      expect(find.byType(HistoryCatchUpBanner), findsNothing);
    });

    testWidgets('🚨 完全沒有資料 → 首次建置的空狀態，不是「今日無訊號」', (tester) async {
      await pump(tester, dataDate: null, catchUp: _CatchUp(_catchUpRunning));
      expect(find.text('empty.firstBuildIdleTitle'), findsOneWidget);
      expect(find.text('empty.firstBuildStart'), findsOneWidget);
      expect(find.text('empty.noRecommendations'), findsNothing);
      expect(find.byType(HistoryCatchUpBanner), findsNothing);
    });

    testWidgets('完全沒有資料且正在跑第一次更新 → 顯示建置中、不給按鈕', (tester) async {
      await pump(tester, dataDate: null, isUpdating: true);
      expect(find.text('empty.firstBuildRunningTitle'), findsOneWidget);
      expect(find.text('empty.firstBuildStart'), findsNothing);
      // 朗讀文字也不能提到一顆不存在的按鈕
      final semantics = tester.ensureSemantics();
      expect(
        find.bySemanticsLabel(RegExp('empty.firstBuildStart')),
        findsNothing,
      );
      semantics.dispose();
    });

    testWidgets('有資料但今天沒訊號 → 維持原本的「今日無訊號」', (tester) async {
      await pump(tester, dataDate: DateTime(2026, 9, 18));
      expect(find.text('empty.noRecommendations'), findsOneWidget);
    });
  });

  group('法人未到的提示', () {
    Future<void> pump(
      WidgetTester tester, {
      required Set<String> pending,
      bool pullbackTab = false,
      bool withStock = true,
    }) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(dataDate: DateTime(2026, 12, 24)),
          institutionalPending: pending,
          modeRecommendations: (ref, mode) =>
              SynchronousFuture([if (withStock) rec('2330', trend: 'UP')]),
          extraOverrides: [
            if (pullbackTab)
              selectedModeProvider.overrideWith(_PullbackModeNotifier.new),
          ],
        ),
      );
      await tester.pump(const Duration(seconds: 1));
    }

    Finder note() => find.text(S.institutionalPending({MarketCode.twse}));

    testWidgets('上市未到 → 標在分頁說明與清單之間', (tester) async {
      await pump(tester, pending: {MarketCode.twse});
      expect(note(), findsOneWidget);
      expect(
        tester.getTopLeft(note()).dy,
        greaterThan(
          tester.getBottomLeft(find.text('scoringMode.momentumEntryDesc')).dy,
        ),
      );
      expect(
        tester.getBottomLeft(note()).dy,
        lessThan(tester.getTopLeft(find.byType(StockCard).first).dy),
      );
    });

    testWidgets('其他分頁、清單空白時也標', (tester) async {
      await pump(
        tester,
        pending: {MarketCode.twse},
        pullbackTab: true,
        withStock: false,
      );
      expect(find.byType(StockCard), findsNothing, reason: '前提：清單是空的');
      expect(note(), findsOneWidget);
    });

    testWidgets('都到了 → 不標', (tester) async {
      await pump(tester, pending: const {});
      expect(note(), findsNothing);
      expect(find.byType(StockCard), findsOneWidget);
    });
  });

  group('回檔觀察空白時說明大盤暫停', () {
    const bear = MarketRegimeReading(
      eligibleCount: 455,
      upCount: 132,
      medianReturn: -0.1609,
      isUptrend: false,
      lookbackDays: 120,
    );

    Future<void> pump(
      WidgetTester tester, {
      required bool pullbackTab,
      MarketRegimeReading? pause,
    }) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(dataDate: DateTime(2026, 11, 24)),
          pullbackPause: pause,
          extraOverrides: [
            if (pullbackTab)
              selectedModeProvider.overrideWith(_PullbackModeNotifier.new),
          ],
        ),
      );
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('🚨 大盤偏空：寫明暫停、比例與恢復條件，不放「更新」按鈕', (tester) async {
      await pump(tester, pullbackTab: true, pause: bear);
      expect(find.text(S.emptyPullbackPausedTitle), findsOneWidget);
      expect(find.text(S.emptyPullbackPausedHint(29)), findsOneWidget);
      expect(find.text(S.emptyNoRecommendations), findsNothing);
      expect(find.text(S.refresh), findsNothing);
    });

    testWidgets('沒有暫停（多頭或沒有讀數）：維持原本的「今日無訊號」與更新按鈕', (tester) async {
      await pump(tester, pullbackTab: true);
      expect(find.text(S.emptyNoRecommendations), findsOneWidget);
      expect(find.text(S.refresh), findsOneWidget);
      expect(find.text(S.emptyPullbackPausedTitle), findsNothing);
    });

    testWidgets('其他分頁空白：就算回檔暫停也照舊顯示「今日無訊號」', (tester) async {
      await pump(tester, pullbackTab: false, pause: bear);
      expect(find.text(S.emptyNoRecommendations), findsOneWidget);
      expect(find.text(S.emptyPullbackPausedTitle), findsNothing);
    });
  });

  // 訊號清單是最容易被當成「明牌」的地方；全文聲明只在首次同意頁與「關於」，
  // 清單底部要常駐短版。有訊號、沒訊號都要在。
  group('今日清單常駐短版免責聲明', () {
    testWidgets('有訊號時顯示在清單下方', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          modeRecommendations: (ref, mode) =>
              SynchronousFuture([rec('2330', trend: 'UP')]),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('2330'), findsOneWidget, reason: '前提：清單有渲染');
      expect(find.text('disclaimer.short'), findsOneWidget);
    });

    testWidgets('全新安裝的空狀態下方也顯示聲明', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      await tester.scrollUntilVisible(
        find.text('disclaimer.short'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('disclaimer.short'), findsOneWidget);
    });
  });

  group('起漲候選趨勢分艙(2026-08-12)', () {
    Widget appWith(List<ModeRecommendation> momentum) => buildTestWidget(
      todayState: const TodayState(),
      modeRecommendations: (ref, mode) => SynchronousFuture(
        mode == ScoringMode.momentumEntry ? momentum : const [],
      ),
    );

    testWidgets('🚨 DOWN 卡預設收合:清單只見 UP/RANGE,收合列帶數量', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        appWith([
          rec('2376', trend: 'RANGE'),
          rec('1314', trend: 'DOWN'),
          rec('2201', trend: 'DOWN'),
        ]),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('2376'), findsOneWidget);
      expect(find.text('1314'), findsNothing, reason: 'DOWN 卡預設不可見');
      expect(find.text('2201'), findsNothing);
      // 測試環境 .tr() 渲染原始 key(不做參數替換)
      expect(
        find.textContaining('today.trendGateCollapsed'),
        findsOneWidget,
        reason: '必須有收合列讓使用者知道有東西被收起來,不可無聲吞掉',
      );
    });

    testWidgets('🚨 點收合列展開:DOWN 卡出現且被淡化', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        appWith([rec('2376', trend: 'RANGE'), rec('1314', trend: 'DOWN')]),
      );
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.textContaining('today.trendGateCollapsed'));
      // Use multiple pumps to handle flutter_animate timers(檔內既有慣例)
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('1314'), findsOneWidget, reason: '展開後資料要在——分艙不是過濾');
      final dimmed = tester
          .widgetList<Opacity>(
            find.ancestor(
              of: find.text('1314'),
              matching: find.byType(Opacity),
            ),
          )
          .any((o) => o.opacity < 0.6);
      expect(dimmed, isTrue, reason: '後艙卡片必須淡化,與前艙有視覺區隔');
      // 鏡像斷言(2026-08-13 審查變異實測:全部淡化時整套照樣綠)——
      // 「視覺區隔」是雙邊性質,單邊斷言守不住它
      final qualifiedDimmed = tester
          .widgetList<Opacity>(
            find.ancestor(
              of: find.text('2376'),
              matching: find.byType(Opacity),
            ),
          )
          .any((o) => o.opacity < 0.6);
      expect(qualifiedDimmed, isFalse, reason: '前艙卡片不可淡化——區隔就在這');
    });

    testWidgets('🚨 全 DOWN 日自動展開:不可只剩一條收合列的空畫面', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        appWith([rec('1314', trend: 'DOWN'), rec('2201', trend: 'DOWN')]),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('1314'), findsOneWidget, reason: '前艙全空時強制展開');
      expect(find.text('2201'), findsOneWidget);
      expect(
        find.byIcon(Icons.expand_less),
        findsNothing,
        reason: '鎖定狀態不顯示收合箭頭——收起來就什麼都沒有',
      );
    });

    testWidgets('全部過門檻時不顯示收合列', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(appWith([rec('2376', trend: 'UP')]));
      await tester.pump(const Duration(seconds: 1));

      expect(find.textContaining('today.trendGateCollapsed'), findsNothing);
    });

    testWidgets('🚨 強勢觀察 tab 不分艙(DOWN 卡直接可見)', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          modeRecommendations: (ref, mode) => SynchronousFuture(
            mode == ScoringMode.strengthObserve
                ? [rec('1314', trend: 'DOWN')]
                : const [],
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      // 切到強勢觀察 tab
      await tester.tap(find.text('scoringMode.strengthObserve'));
      // Use multiple pumps to handle flutter_animate timers(檔內既有慣例)
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('1314'), findsOneWidget, reason: 'B/C tab 的語意不同,不套趨勢門檻');
      expect(find.textContaining('today.trendGateCollapsed'), findsNothing);
    });
  });

  group('TodayScreen', () {
    testWidgets('shows shimmer loading state', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(todayState: const TodayState(isLoading: true)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(StockListShimmer), findsOneWidget);
    });

    testWidgets('shows error state', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(todayState: const TodayState(error: 'Network error')),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(EmptyState), findsOneWidget);
    });

    testWidgets('mode 推薦載入失敗:可重試的錯誤狀態,tap 後重新載入(2026-07-30 審查)', (
      tester,
    ) async {
      widenViewport(tester);
      var calls = 0;
      await tester.pumpWidget(
        buildTestWidget(
          modeRecommendations: (ref, mode) {
            calls++;
            if (calls == 1) throw StateError('mode 資料炸了');
            return SynchronousFuture(const []);
          },
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      // 裸 Text('Error: ...') 升級成 EmptyStates.error(帶重試)
      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.text(S.retry), findsOneWidget);
      expect(find.textContaining('Error:'), findsNothing);

      // tap 重試 → provider invalidate → 第二次成功(空清單空狀態)
      await tester.tap(find.text(S.retry));
      await tester.pump(const Duration(seconds: 1));
      expect(calls, 2, reason: '重試必須真的 invalidate 重新載入');
      expect(find.text(S.emptyError), findsNothing);
    });

    testWidgets('自選跌破警示條:有跌破顯示紅條、無跌破不渲染(2026-07-31)', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          watchlistState: WatchlistState(
            items: [
              const WatchlistItemData(symbol: '2330', stockName: '台積電'),
              const WatchlistItemData(
                symbol: '6414',
                stockName: '樺漢',
                reasons: ['BREAK_MA60', 'RSI_EXTREME_OVERSOLD'],
              ),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      // 測試 localization 是 key-passthrough(namedArgs 不代入),驗 key+icon
      expect(find.text('today.watchlistMaBreak'), findsOneWidget);
      expect(find.byIcon(Icons.trending_down), findsOneWidget);
    });

    testWidgets('自選無跌破:警示條不渲染(零噪音)', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          watchlistState: WatchlistState(
            items: [const WatchlistItemData(symbol: '2330', stockName: '台積電')],
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('today.watchlistMaBreak'), findsNothing);
      expect(find.byIcon(Icons.trending_down), findsNothing);
    });

    // ── 站回均線警示條(2026-08-21)────────────────────────────────
    //
    // 跌破那半 2026-07-31 就做了,站回這半的訊號(RECLAIM_MA20/60)一直有算、
    // 有落庫、有分數,卻沒有任何地方顯示——實機 8/21 台積電站回季線,
    // 使用者的第一屏完全沒提示。風控看跌破、找機會看站回,兩邊對稱才完整。
    testWidgets('🚨 自選站回均線顯示綠條(對稱於跌破條)', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          watchlistState: WatchlistState(
            items: [
              const WatchlistItemData(symbol: '2317', stockName: '鴻海'),
              const WatchlistItemData(
                symbol: '2330',
                stockName: '台積電',
                reasons: ['RECLAIM_MA60'],
              ),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('today.watchlistMaReclaim'), findsOneWidget);
      // 用 _rounded 變體辨識:trending_up 在本頁 SectionHeader 已被佔用,
      // 拿它斷言會誤判(2026-08-21 寫測試時實際踩到)
      final icon = tester.widget<Icon>(find.byIcon(Icons.trending_up_rounded));
      // 🚨 站回條**不得是紅色**。第一版用了 AppTheme.upColor(= PriceColors.up
      // #FF4757,台股「漲=紅」),結果與跌破條的 error 紅在畫面上撞成一模一樣
      // ——使用者實機一眼就看出兩條都紅(2026-08-21)。這條 banner 表達的是
      // 「事件好壞」不是股價漲跌,紅綠是股價保留區(semantic_colors.dart),
      // 正向事件該走 successColor(品牌藍)。
      expect(
        icon.color,
        isNot(AppTheme.upColor),
        reason: '站回是正向事件,不得借用股價漲色——會與跌破紅條撞色',
      );
      expect(icon.color, AppTheme.successColor);
    });

    testWidgets('自選無站回:綠條不渲染(零噪音,與跌破條同標準)', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          watchlistState: WatchlistState(
            items: [const WatchlistItemData(symbol: '2330', stockName: '台積電')],
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('today.watchlistMaReclaim'), findsNothing);
      expect(find.byIcon(Icons.trending_up_rounded), findsNothing);
    });

    testWidgets('🚨 跌破與站回同時發生時兩條並存(不得互相吃掉)', (tester) async {
      // 修復期的典型盤面:有人剛垮、有人剛回來。任一條被另一條蓋掉,
      // 使用者就會漏看其中一半。
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          watchlistState: WatchlistState(
            items: [
              const WatchlistItemData(
                symbol: '3711',
                stockName: '日月光投控',
                reasons: ['BREAK_MA20'],
              ),
              const WatchlistItemData(
                symbol: '2330',
                stockName: '台積電',
                reasons: ['RECLAIM_MA60'],
              ),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('today.watchlistMaBreak'), findsOneWidget);
      expect(find.text('today.watchlistMaReclaim'), findsOneWidget);
    });

    testWidgets('shows refresh icon when not updating', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.refresh), findsOneWidget);
    });

    testWidgets('shows progress indicator when updating', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(todayState: const TodayState(isUpdating: true)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byIcon(Icons.refresh), findsNothing);
    });

    testWidgets('shows notifications icon', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.notifications_outlined), findsOneWidget);
    });

    testWidgets('shows more menu with settings', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      // Settings is now in the overflow menu
      expect(find.byIcon(Icons.more_vert), findsOneWidget);
    });

    testWidgets('shows empty recommendations state', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      // EmptyState for no recommendations
      expect(find.byType(EmptyState), findsOneWidget);
    });

    testWidgets('shows SliverAppBar with app name', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(SliverAppBar), findsOneWidget);
    });

    testWidgets('shows last update and data date', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          todayState: TodayState(
            lastUpdate: DateTime(2026, 2, 20, 18, 0),
            dataDate: DateTime(2026, 2, 20),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      // 最後更新與資料日期兩個資訊區塊都應渲染
      // （測試環境未載入翻譯，.tr() 回傳 key）
      expect(find.text('today.lastUpdate'), findsOneWidget);
      expect(find.text('today.dataDate'), findsOneWidget);
    });

    testWidgets('shows update progress banner', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          todayState: const TodayState(
            isUpdating: true,
            updateProgress: UpdateProgress(
              currentStep: 3,
              totalSteps: 10,
              message: 'Updating...',
            ),
          ),
        ),
      );
      // Use multiple pumps to handle flutter_animate timers
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));

      // banner 本體必須渲染（AppBar 在 isUpdating 時本來就有一顆 spinner，
      // 驗 CircularProgressIndicator 無法區分兩者）
      expect(find.byType(UpdateProgressBanner), findsOneWidget);
    });

    testWidgets('shows section header for recommendations', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      // trending_up icon from SectionHeader
      expect(find.byIcon(Icons.trending_up), findsAtLeastNWidgets(1));
    });
  });

  for (final scenario in phoneScenarios) {
    testWidgets('🚨 $scenario 捲到底，最後的免責聲明不被導覽列蓋住', (tester) async {
      applyPhoneScenario(tester, scenario);
      await tester.pumpWidget(buildTestWidget(wrap: inPhoneShell));
      await tester.pump(const Duration(seconds: 1));
      await scrollToBottom(tester);
      await tester.pump(const Duration(seconds: 1));

      await expectAboveNavBar(tester, find.text('disclaimer.short'));
    });
  }

  group('頂層錯誤在手機上（含底部導覽列）', () {
    final states = {
      '一般錯誤': const TodayState(error: 'Database error'),
      '網路錯誤': const TodayState(error: 'Network error'),
    };

    for (final entry in states.entries) {
      for (final scenario in phoneScenarios) {
        testWidgets('${entry.key}：$scenario 不溢位、內容不被導覽列蓋住', (tester) async {
          applyPhoneScenario(tester, scenario);
          await tester.pumpWidget(
            buildTestWidget(todayState: entry.value, wrap: inPhoneShell),
          );
          await tester.pump(const Duration(seconds: 1));

          expect(tester.takeException(), isNull);
          await expectAboveNavBar(
            tester,
            find
                .descendant(
                  of: find.byType(EmptyState),
                  matching: find.byType(Text),
                )
                .last,
          );
        });
      }

      testWidgets('${entry.key}：可下拉重新整理', (tester) async {
        applyPhoneScenario(tester, phoneScenarios.first);
        final notifier = FakeTodayNotifier();
        await tester.pumpWidget(
          buildTestWidget(
            todayState: entry.value,
            todayNotifier: notifier,
            wrap: inPhoneShell,
          ),
        );
        await tester.pump(const Duration(seconds: 1));

        await tester.fling(find.byType(EmptyState), const Offset(0, 400), 1000);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(notifier.reloadCalls, greaterThan(0));
      });
    }
  });

  group('盤中即時報價(大盤列)', () {
    final market = MarketOverviewState(
      indices: [
        TwseMarketIndex(
          date: DateTime(2026, 10, 5),
          name: MarketIndexNames.taiex,
          close: 20000,
          change: 100,
          changePercent: 0.5,
        ),
      ],
      advanceDeclineByMarket: const {
        MarketCode.twse: AdvanceDecline(
          advance: 500,
          decline: 400,
          unchanged: 100,
        ),
      },
    );

    testWidgets('🚨 只登記兩個指數;訊號卡片不登記(維持盤後)', (tester) async {
      widenViewport(tester);
      final center = _LiveCenter(const LiveQuoteState());
      await tester.pumpWidget(
        buildTestWidget(
          marketState: market,
          liveCenter: center,
          modeRecommendations: (ref, mode) =>
              SynchronousFuture([rec('2330'), rec('2317')]),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      final symbols = {
        for (final entries in center.registered.values)
          for (final r in entries) r.symbol,
      };
      expect(symbols, {'t00', 'o00'});
    });

    testWidgets('有即時指數 → 大盤列顯示即時點數', (tester) async {
      widenViewport(tester);
      final center = _LiveCenter(
        LiveQuoteState(
          entries: {
            't00': LiveQuoteEntry(
              symbol: 't00',
              date: DateTime(2026, 10, 6),
              price: 20200,
              displaySource: LiveDisplaySource.trade,
              previousClose: 20000,
              quoteTime: '10:14:55',
              isClosingQuote: false,
            ),
          },
        ),
      );
      await tester.pumpWidget(
        buildTestWidget(
          marketState: market,
          liveCenter: center,
          clock: _FixedClock(DateTime(2026, 10, 6, 10, 15)),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('20,200.00'), findsOneWidget);
    });
  });
}

/// 記錄登記、不發請求的報價中心
class _LiveCenter extends LiveQuoteCenter {
  _LiveCenter(this.initial);
  final LiveQuoteState initial;
  final registered = <Object, List<LiveQuoteRegistration>>{};

  @override
  LiveQuoteState build() => initial;

  @override
  void register(Object owner, List<LiveQuoteRegistration> entries) =>
      registered[owner] = entries;

  @override
  void unregister(Object owner) => registered.remove(owner);

  @override
  void setAppVisible(bool visible) {}
}
