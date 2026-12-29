import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/domain/models/live_quote.dart';
import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/domain/services/news/stock_name_matcher.dart';
import 'package:daredevil/presentation/providers/live_quote_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/widgets/live_quote_scope.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/providers/price_alert_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/stock_browsing_context_provider.dart';
import 'package:daredevil/presentation/providers/stock_detail_provider.dart';
import 'package:daredevil/presentation/providers/stock_news_provider.dart';
import 'package:daredevil/presentation/screens/stock_detail/stock_detail_screen.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/stock_detail_header.dart';
import 'package:daredevil/presentation/widgets/empty_state.dart';
import 'package:daredevil/presentation/widgets/shimmer_loading.dart';
import 'package:daredevil/presentation/widgets/stock_nav_bar.dart';

import '../../../helpers/price_flash_helpers.dart';
import '../../../helpers/phone_layout_helpers.dart';
import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

// ==========================================
// Fake Notifiers
// ==========================================

class FakeStockDetailNotifier extends StockDetailNotifier {
  FakeStockDetailNotifier(super.symbol);

  StockDetailState initialState = const StockDetailState();
  int loadDataCalls = 0;

  @override
  StockDetailState build() => initialState;

  @override
  Future<void> loadData() async => loadDataCalls++;

  @override
  Future<void> loadFundamentals() async {}

  @override
  Future<void> loadInsiderData() async {}

  @override
  Future<void> loadChipData() async {}

  Object? toggleError;
  int toggleWatchlistCalls = 0;

  @override
  Future<void> toggleWatchlist() async {
    toggleWatchlistCalls++;
    if (toggleError case final error?) throw error;
  }
}

class FakePriceAlertNotifier extends PriceAlertNotifier {
  PriceAlertState initialState = const PriceAlertState();

  @override
  PriceAlertState build() => initialState;

  @override
  Future<void> loadAlerts() async {}

  @override
  Future<void> deleteAlert(int id) async {}

  @override
  Future<void> toggleAlert(int id, bool isActive) async {}

  @override
  Future<bool> createAlert({
    required String symbol,
    required AlertType alertType,
    required double targetValue,
    String? note,
  }) async {
    return true;
  }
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

  @override
  void setSummaryExpanded(bool value) =>
      state = state.copyWith(summaryExpanded: value);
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

  FakeStockDetailNotifier? lastStockNotifier;

  Widget buildTestWidget({
    StockDetailState? stockState,
    StockDetailState Function(String symbol)? stockStateOf,
    PriceAlertState? alertState,
    SettingsState? settingsState,
    Brightness brightness = Brightness.light,
    List<String> browsingContext = const [],
    _LiveCenter? liveCenter,
    DateTime? now,
    AppClock? clock,
    Future<String?> Function()? ruleAccuracy,
    List<Override> extraOverrides = const [],
  }) {
    final stock = stockState ?? const StockDetailState();
    final alert = alertState ?? const PriceAlertState();
    final settings = settingsState ?? const SettingsState();
    return buildProviderTestApp(
      const StockDetailScreen(symbol: '2330'),
      overrides: [
        stockDetailProvider.overrideWith2((symbol) {
          final n = FakeStockDetailNotifier(symbol);
          n.initialState = stockStateOf?.call(symbol) ?? stock;
          return lastStockNotifier = n;
        }),
        priceAlertProvider.overrideWith(() {
          final n = FakePriceAlertNotifier();
          n.initialState = alert;
          return n;
        }),
        settingsProvider.overrideWith(() {
          final n = FakeSettingsNotifier();
          n.initialState = settings;
          return n;
        }),
        primaryRuleAccuracySummaryProvider.overrideWith(
          (ref, symbol) => ruleAccuracy?.call() ?? Future.value(null),
        ),
        stockBrowsingContextProvider.overrideWith(
          () => _FixedBrowsingContext(browsingContext),
        ),
        if (clock != null)
          appClockProvider.overrideWithValue(clock)
        else if (now != null)
          appClockProvider.overrideWithValue(_Clock(now)),
        ...extraOverrides,
      ],
      brightness: brightness,
      liveQuoteCenter: liveCenter == null ? null : () => liveCenter,
    );
  }

  group('StockDetailScreen', () {
    testWidgets('shows shimmer loading state', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          stockState: const StockDetailState(
            loading: LoadingState(isLoading: true),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(StockDetailShimmer), findsOneWidget);
    });

    testWidgets('shows error state with retry', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          stockState: const StockDetailState(error: 'Network error'),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(EmptyState), findsOneWidget);
    });

    testWidgets('shows SliverAppBar with symbol', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(SliverAppBar), findsOneWidget);
      expect(find.text('2330'), findsAtLeastNWidgets(1));
    });

    testWidgets('shows compare button', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.compare_arrows), findsOneWidget);
    });

    testWidgets('shows watchlist star button', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      // Not in watchlist → star_border
      expect(find.byIcon(Icons.star_border), findsOneWidget);
    });

    testWidgets('加自選失敗：自己寫的理由照顯示，其他例外換成看得懂的說法', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      for (final (error, message) in <(Object, String)>[
        (StateError('自選股已達上限'), '自選股已達上限'),
        (const NetworkException('TWSE network error'), 'error.network'),
        (const DatabaseException('Failed to write'), 'error.unknown'),
      ]) {
        lastStockNotifier!.toggleError = error;
        await tester.tap(find.byIcon(Icons.star_border));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text(message),
          ),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 10));
        await tester.pump(const Duration(seconds: 1));
      }
    });

    testWidgets('shows filled star when in watchlist', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          stockState: const StockDetailState(isInWatchlist: true),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.star), findsOneWidget);
    });

    testWidgets('shows TabBar with 6 tabs', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(TabBar), findsOneWidget);
      expect(find.byType(Tab), findsNWidgets(6));
    });

    testWidgets('新聞分頁在基本面與提醒之間', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      final labels = tester
          .widgetList<Tab>(find.byType(Tab))
          .map((t) => t.text)
          .toList();
      expect(labels.indexOf('stockDetail.tabNews'), 4);
      expect(labels.last, 'stockDetail.tabAlerts');
    });

    testWidgets('shows tab content when loaded', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(TabBarView), findsOneWidget);
    });
  });

  group('已有內容時的重載（背景 epoch）', () {
    final withContent = StockPriceState(
      latestPrice: DailyPriceEntry(
        symbol: '2330',
        date: DateTime(2026, 2, 13),
        close: 600,
      ),
    );

    testWidgets('載入中仍顯示內容，不切成整頁 shimmer', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          stockState: StockDetailState(
            price: withContent,
            loading: const LoadingState(isLoading: true),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(StockDetailShimmer), findsNothing);
      expect(find.byType(TabBarView), findsOneWidget);
    });

    testWidgets('重載失敗：保留內容，以 banner 顯示錯誤與重試', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          stockState: StockDetailState(
            price: withContent,
            error: 'Database error',
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(EmptyState), findsNothing);
      expect(find.byType(TabBarView), findsOneWidget);
      expect(find.byType(MaterialBanner), findsOneWidget);
      expect(find.text('Database error'), findsOneWidget);
    });

    testWidgets('只有股名（無價格）也算有內容', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          stockState: StockDetailState(
            price: StockPriceState(
              stock: StockMasterEntry(
                symbol: '2330',
                name: '台積電',
                market: 'TWSE',
                isActive: true,
                updatedAt: DateTime(2026, 2, 13),
              ),
            ),
            error: 'Database error',
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(EmptyState), findsNothing);
      expect(find.byType(MaterialBanner), findsOneWidget);
    });

    testWidgets('banner：重試呼叫 loadData、關閉清掉錯誤', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          stockState: StockDetailState(
            price: withContent,
            error: 'Database error',
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      final callsBefore = lastStockNotifier!.loadDataCalls;

      await tester.tap(find.text('common.retry'));
      await tester.pump();
      expect(lastStockNotifier!.loadDataCalls, callsBefore + 1);

      await tester.tap(find.text('common.dismiss'));
      await tester.pump();
      expect(find.byType(MaterialBanner), findsNothing);
      expect(find.byType(TabBarView), findsOneWidget);
    });

    testWidgets('沒有內容時照舊顯示整頁錯誤，不顯示 banner', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          stockState: const StockDetailState(error: 'Database error'),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.byType(MaterialBanner), findsNothing);
    });
  });

  group('錯誤頁在手機上（從清單進入、有巡檢導覽列）', () {
    for (final error in ['Database error', 'Network error']) {
      for (final scenario in phoneScenarios) {
        testWidgets('$error：$scenario 不溢位', (tester) async {
          applyPhoneScenario(tester, scenario);
          await tester.pumpWidget(
            buildTestWidget(
              stockState: StockDetailState(error: error),
              browsingContext: const ['2330', '2317'],
            ),
          );
          await tester.pump(const Duration(seconds: 1));

          expect(find.byType(StockNavBar), findsOneWidget, reason: '前提：導覽列有出現');
          expect(tester.takeException(), isNull);
          expect(find.text('common.retry'), findsOneWidget);
        });
      }
    }
  });

  // 連續翻閱一整串時，每換一檔就回到頂部等於每檔都要重捲一次
  group('頁首捲動與上一檔／下一檔', () {
    /// 規則摘要有 [lines] 行（展開時頁首高度跟著變）；null 是摘要還沒算好
    StockDetailState stateWith(String symbol, {required int? lines}) =>
        StockDetailState(
          price: StockPriceState(
            stock: StockMasterEntry(
              symbol: symbol,
              name: '測試$symbol',
              market: 'TWSE',
              isActive: true,
              updatedAt: DateTime(2026, 10, 5),
            ),
            latestPrice: DailyPriceEntry(
              symbol: symbol,
              date: DateTime(2026, 10, 5),
              close: 100,
              priceChange: -1,
            ),
            priceHistory: [
              for (var day = 1; day <= 5; day++)
                DailyPriceEntry(
                  symbol: symbol,
                  date: DateTime(2026, 10, day),
                  open: 100,
                  high: 101,
                  low: 99,
                  close: 100,
                  volume: 1000,
                ),
            ],
          ),
          dataDate: DateTime(2026, 10, 5),
          aiSummary: lines == null
              ? null
              : StockSummary(
                  overallLines: [for (var i = 0; i < lines; i++) '總評 $i'],
                  sentiment: SummarySentiment.neutral,
                  confidence: AnalysisConfidence.low,
                ),
        );

    Future<void> openFirst(
      WidgetTester tester, {
      bool summaryExpanded = false,
      List<String> symbols = const ['2330', '2317', '2454'],
      Future<String?> Function()? ruleAccuracy,
      double safeAreaTop = 0,
    }) async {
      tester.view.physicalSize = const Size(1200, 700);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = FakeViewPadding(top: safeAreaTop);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        buildTestWidget(
          stockStateOf: (symbol) =>
              stateWith(symbol, lines: symbol == '2317' ? 12 : 2),
          settingsState: SettingsState(summaryExpanded: summaryExpanded),
          browsingContext: symbols,
          ruleAccuracy: ruleAccuracy,
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> goNext(WidgetTester tester, String symbol) async {
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(SliverAppBar),
          matching: find.text('測試$symbol'),
        ),
        findsOneWidget,
        reason: '前提：已換股',
      );
    }

    /// 從頁首往上捲（在分頁內容上捲不會帶動頁首）
    Future<void> scrollHeader(WidgetTester tester, double distance) async {
      await tester.drag(
        find.byType(StockDetailHeader),
        Offset(0, -distance),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
    }

    /// 整頁（頁首）的捲動位置；分頁內容各有自己的
    ScrollPosition outer(WidgetTester tester) =>
        Scrollable.of(tester.element(find.byType(SliverAppBar))).position;

    testWidgets('🚨 捲到一半換股：停在原位置', (tester) async {
      await openFirst(tester);
      await scrollHeader(tester, 60);
      final before = outer(tester).pixels;
      expect(before, greaterThan(0), reason: '前提：有捲動');
      expect(before, lessThan(outer(tester).maxScrollExtent), reason: '前提');

      await goNext(tester, '2317');

      expect(outer(tester).pixels, before);
    });

    double tabBarTop(WidgetTester tester) =>
        tester.getTopLeft(find.byType(TabBar)).dy;

    /// 分頁內容上緣到分頁列下緣的距離：0 是剛好接著，負的是被分頁列蓋住
    double bodyGap(WidgetTester tester) =>
        tester.getTopLeft(find.byType(TabBarView)).dy -
        tester.getBottomLeft(find.byType(TabBar)).dy;

    testWidgets('🚨 頁首捲到底：分頁列貼在 App Bar 下面，分頁內容接在分頁列下面', (tester) async {
      await openFirst(tester);
      expect(bodyGap(tester), 0, reason: '前提：還沒捲的時候接著');

      await scrollHeader(tester, 900);

      expect(outer(tester).extentAfter, 0, reason: '前提：捲到底');
      expect(tabBarTop(tester), kToolbarHeight);
      expect(bodyGap(tester), 0);
    });

    testWidgets('🚨 用滾輪捲到底：一樣停在分頁列貼到頂端的地方', (tester) async {
      await openFirst(tester);
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(
        mouse.hover(tester.getCenter(find.byType(StockDetailHeader))),
      );
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 900)));
      await tester.pumpAndSettle();

      expect(outer(tester).extentAfter, 0, reason: '前提：捲到底');
      expect(tabBarTop(tester), kToolbarHeight);
      expect(bodyGap(tester), 0);
    });

    testWidgets('🚨 用觸控板捲到底：一樣停在分頁列貼到頂端的地方', (tester) async {
      await openFirst(tester);
      await tester.drag(
        find.byType(StockDetailHeader),
        const Offset(0, -900),
        kind: PointerDeviceKind.trackpad,
      );
      await tester.pumpAndSettle();

      expect(outer(tester).extentAfter, 0, reason: '前提：捲到底');
      expect(tabBarTop(tester), kToolbarHeight);
      expect(bodyGap(tester), 0);
    });

    testWidgets('🚨 頂端有安全區域時捲到底：分頁內容一樣接在分頁列下面', (tester) async {
      const safeAreaTop = 59.0;
      await openFirst(tester, safeAreaTop: safeAreaTop);

      await scrollHeader(tester, 900);

      expect(outer(tester).extentAfter, 0, reason: '前提：捲到底');
      expect(tabBarTop(tester), safeAreaTop + kToolbarHeight);
      expect(bodyGap(tester), 0);
    });

    testWidgets('頁首往上捲多少，頁首與分頁列就上移多少', (tester) async {
      await openFirst(tester);
      double headerTop() =>
          tester.getTopLeft(find.byType(StockDetailHeader)).dy;
      final tabBarAtRest = tabBarTop(tester);
      expect(headerTop(), kToolbarHeight, reason: '前提：接在 App Bar 下面');

      // 30 還在 App Bar 的高度以內，80 超過
      for (final offset in [30.0, 80.0]) {
        outer(tester).jumpTo(offset);
        await tester.pump();

        expect(headerTop(), kToolbarHeight - offset);
        expect(tabBarTop(tester), tabBarAtRest - offset);
        expect(bodyGap(tester), 0);
      }
    });

    testWidgets('視窗矮到放不下 App Bar 與分頁列時不出錯', (tester) async {
      await openFirst(tester);
      tester.view.physicalSize = const Size(1200, 150);
      await tester.pump();

      final viewport = tester.getSize(
        find.byWidget(
          Scrollable.of(tester.element(find.byType(SliverAppBar))).widget,
        ),
      );
      expect(viewport.height, lessThan(kToolbarHeight + 48), reason: '前提');
      expect(tester.takeException(), isNull);
    });

    testWidgets('鍵盤 Tab：先到頁首按鈕、後到分頁標籤，按鈕捲到整顆看得見', (tester) async {
      await openFirst(tester, summaryExpanded: true);
      tester.view.physicalSize = const Size(1200, 420);
      await tester.pumpAndSettle();
      await goNext(tester, '2317');
      final chip = find.widgetWithText(
        ActionChip,
        'summary.actionCompare',
        skipOffstage: false,
      );
      final viewportBottom = tester.getTopLeft(find.byType(StockNavBar)).dy;
      expect(
        tester.getRect(chip).top,
        greaterThan(viewportBottom),
        reason: '前提：按鈕在畫面下方',
      );

      bool focused() => Focus.of(
        tester.element(find.text('summary.actionCompare', skipOffstage: false)),
      ).hasFocus;
      var tabLabelCameFirst = false;
      for (var presses = 0; presses < 20 && !focused(); presses++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        tabLabelCameFirst |=
            FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<TabBar>() !=
            null;
      }

      expect(focused(), isTrue, reason: '前提：焦點到了按鈕');
      expect(tabLabelCameFirst, isFalse);
      expect(tester.getRect(chip).top, greaterThanOrEqualTo(kToolbarHeight));
      expect(tester.getRect(chip).bottom, lessThanOrEqualTo(viewportBottom));
    });

    testWidgets('把畫面下方的頁首按鈕捲到看得見（螢幕報讀用的動作）：整顆在畫面內', (tester) async {
      await openFirst(tester, summaryExpanded: true);
      tester.view.physicalSize = const Size(1200, 420);
      await tester.pumpAndSettle();
      await goNext(tester, '2317');
      final chip = find.widgetWithText(
        ActionChip,
        'summary.actionCompare',
        skipOffstage: false,
      );
      final viewportBottom = tester.getTopLeft(find.byType(StockNavBar)).dy;
      expect(
        tester.getRect(chip).top,
        greaterThan(viewportBottom),
        reason: '前提：按鈕在畫面下方',
      );

      tester.renderObject(chip).showOnScreen();
      await tester.pumpAndSettle();

      expect(tester.getRect(chip).top, greaterThanOrEqualTo(kToolbarHeight));
      expect(tester.getRect(chip).bottom, lessThanOrEqualTo(viewportBottom));
    });

    testWidgets(
      '捲到頭再拉不回彈（Mac 與 iPhone 預設會）',
      (tester) async {
        await openFirst(tester);
        final onHeader = tester.getCenter(find.byType(StockDetailHeader));

        final pullDown = await tester.startGesture(onHeader);
        await pullDown.moveBy(const Offset(0, 40));
        await pullDown.moveBy(const Offset(0, 200));
        await tester.pump();
        expect(outer(tester).pixels, 0);
        await pullDown.up();
        await tester.pumpAndSettle();

        outer(tester).jumpTo(outer(tester).maxScrollExtent);
        await tester.pump();
        final pushUp = await tester.startGesture(
          tester.getCenter(find.byType(TabBar)),
        );
        await pushUp.moveBy(const Offset(0, -40));
        await pushUp.moveBy(const Offset(0, -200));
        await tester.pump();
        expect(outer(tester).pixels, outer(tester).maxScrollExtent);
        await pushUp.up();
        await tester.pumpAndSettle();
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.iOS,
      }),
    );

    testWidgets(
      'Mac 上整頁不顯示捲軸（捲的只有頁首）',
      (tester) async {
        await openFirst(tester);

        expect(
          find.ancestor(
            of: find.byType(SliverAppBar),
            matching: find.byType(Scrollbar),
          ),
          findsNothing,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets('頁首的捲動不接整頁共用的 PrimaryScrollController', (tester) async {
      await openFirst(tester);

      expect(
        PrimaryScrollController.of(
          tester.element(find.byType(SliverAppBar)),
        ).hasClients,
        isFalse,
      );
    });

    testWidgets('捲到底之後 App Bar 的按鈕與分頁照樣點得到', (tester) async {
      await openFirst(tester);
      await scrollHeader(tester, 900);

      await tester.tap(find.text('stockDetail.tabChip'));
      await tester.pumpAndSettle();
      expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 1);

      await tester.tap(find.byIcon(Icons.star_border));
      await tester.pump();
      expect(lastStockNotifier!.toggleWatchlistCalls, 1);
    });

    testWidgets('🚨 分頁列貼在頂端時換股：頁首變高變矮都仍貼在頂端', (tester) async {
      await openFirst(tester, summaryExpanded: true);
      final short = outer(tester).maxScrollExtent;
      outer(tester).jumpTo(short);
      await tester.pumpAndSettle();
      expect(tabBarTop(tester), kToolbarHeight, reason: '前提：貼在 App Bar 下面');

      await goNext(tester, '2317');
      final tall = outer(tester).maxScrollExtent;
      expect(tall, greaterThan(short), reason: '前提：這一檔的頁首比較高');
      expect(tabBarTop(tester), kToolbarHeight);
      expect(bodyGap(tester), 0);

      await goNext(tester, '2454');
      expect(outer(tester).maxScrollExtent, short, reason: '前提：變回比較矮');
      expect(tabBarTop(tester), kToolbarHeight);
      expect(bodyGap(tester), 0);
    });

    testWidgets('🚨 頁首的資料晚一點才到：連續換股時分頁列每一格都貼在頂端', (tester) async {
      final symbols = [for (var i = 0; i < 6; i++) '${3001 + i}'];
      await openFirst(
        tester,
        summaryExpanded: true,
        symbols: ['2330', ...symbols],
        ruleAccuracy: () =>
            Future.delayed(const Duration(milliseconds: 500), () => '命中率'),
      );
      outer(tester).jumpTo(outer(tester).maxScrollExtent);
      await tester.pumpAndSettle();

      for (final symbol in symbols) {
        await tester.tap(find.byIcon(Icons.chevron_right));
        final heights = <double>{};
        for (var frame = 0; frame < 60; frame++) {
          await tester.pump(const Duration(milliseconds: 20));
          heights.add(outer(tester).maxScrollExtent);
          expect(
            tabBarTop(tester),
            kToolbarHeight,
            reason: '$symbol 第 $frame 格',
          );
          expect(bodyGap(tester), 0, reason: '$symbol 第 $frame 格');
        }
        expect(heights.length, greaterThan(1), reason: '前提：$symbol 的頁首高度有變');
      }
      expect(find.text('測試${symbols.last}'), findsWidgets, reason: '前提：都換到了');
    });

    testWidgets('分頁列還沒貼到頂端、頁首一下子矮很多：馬上停在新的最底，不會捲過頭', (tester) async {
      await openFirst(tester, summaryExpanded: true);
      await goNext(tester, '2317');
      final tall = outer(tester).maxScrollExtent;
      outer(tester).jumpTo(tall - 110);
      await tester.pump();

      // 摘要換成載入中的佔位（沒有動畫）
      lastStockNotifier!.state = stateWith('2317', lines: null);
      await tester.pump();

      expect(
        outer(tester).maxScrollExtent,
        lessThan(tall - 110),
        reason: '前提：矮到原本的位置超出範圍',
      );
      expect(outer(tester).pixels, outer(tester).maxScrollExtent);
    });

    testWidgets('捲動與頁首變高在同一格發生：照捲完的位置算', (tester) async {
      await openFirst(tester);
      final short = outer(tester).maxScrollExtent;
      outer(tester).jumpTo(short);
      // 錯誤橫幅沒有動畫，下一格就把頁首撐高
      lastStockNotifier!.state = lastStockNotifier!.state.copyWith(
        error: '讀取失敗',
      );
      await tester.pumpAndSettle();

      expect(
        outer(tester).maxScrollExtent,
        greaterThan(short),
        reason: '前提：頁首變高',
      );
      expect(tabBarTop(tester), kToolbarHeight);
      expect(bodyGap(tester), 0);
    });

    testWidgets('從頁首捲過頭：上下都停在邊界', (tester) async {
      await openFirst(tester);
      await scrollHeader(tester, 900);
      expect(outer(tester).pixels, outer(tester).maxScrollExtent);

      await tester.drag(
        find.descendant(
          of: find.byType(SliverAppBar),
          matching: find.text('測試2330'),
        ),
        const Offset(0, 900),
      );
      await tester.pump();
      expect(outer(tester).pixels, 0);
    });

    testWidgets('位置比最底少一個浮點誤差時換股：仍貼在頂端', (tester) async {
      await openFirst(tester, summaryExpanded: true);
      final short = outer(tester).maxScrollExtent;
      outer(tester).jumpTo(short - 1e-12);
      await tester.pumpAndSettle();
      expect(outer(tester).pixels, lessThan(short), reason: '前提：比最底少一點點');

      await goNext(tester, '2317');
      expect(
        outer(tester).maxScrollExtent,
        greaterThan(short),
        reason: '前提：這一檔的頁首比較高',
      );
      expect(tabBarTop(tester), kToolbarHeight);
      expect(bodyGap(tester), 0);
    });

    testWidgets('分頁列差一點才貼到頂端時換股：停在原位置', (tester) async {
      await openFirst(tester, summaryExpanded: true);
      final before = outer(tester).maxScrollExtent - 1;
      outer(tester).jumpTo(before);
      await tester.pumpAndSettle();
      expect(tabBarTop(tester), kToolbarHeight + 1, reason: '前提');

      await goNext(tester, '2317');
      expect(outer(tester).pixels, before);
    });

    testWidgets('規則摘要維持上一檔的展開或收合', (tester) async {
      await openFirst(tester);
      expect(find.text('總評 0'), findsNothing, reason: '預設收合');

      await tester.tap(find.text('summary.title'));
      await tester.pumpAndSettle();
      expect(find.text('總評 0'), findsOneWidget);

      await goNext(tester, '2317');
      expect(find.text('總評 11'), findsOneWidget);
    });
  });

  group('盤中即時報價', () {
    final morning = DateTime(2026, 10, 6, 10, 15);
    final content = StockDetailState(
      price: StockPriceState(
        stock: StockMasterEntry(
          symbol: '2330',
          name: '台積電',
          market: 'TWSE',
          isActive: true,
          updatedAt: DateTime(2026, 10, 5),
        ),
        latestPrice: DailyPriceEntry(
          symbol: '2330',
          date: DateTime(2026, 10, 5),
          close: 100,
          priceChange: -1,
        ),
      ),
      dataDate: DateTime(2026, 10, 5),
    );

    LiveQuoteEntry entry(String symbol, double price) => LiveQuoteEntry(
      symbol: symbol,
      date: DateTime(2026, 10, 6),
      price: price,
      displaySource: LiveDisplaySource.trade,
      previousClose: 100,
      quoteTime: '10:14:50',
      isClosingQuote: false,
    );

    testWidgets('🚨 登記這一檔(市場別、還沒有今天的正式資料)', (tester) async {
      widenViewport(tester);
      final center = _LiveCenter(const LiveQuoteState());
      await tester.pumpWidget(
        buildTestWidget(stockState: content, liveCenter: center, now: morning),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(center.registered.values.single, const [
        LiveQuoteRegistration(symbol: '2330', market: 'TWSE'),
      ]);
    });

    testWidgets('🚨 有即時:上方顯示即時價,背景漸層方向跟著即時(資料庫是跌)', (tester) async {
      widenViewport(tester);
      final center = _LiveCenter(
        LiveQuoteState(entries: {'2330': entry('2330', 103)}),
      );
      await tester.pumpWidget(
        buildTestWidget(stockState: content, liveCenter: center, now: morning),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('103.00'), findsOneWidget);
      // 背景是 LiveQuoteScope 底下的第一個 Container(上方區塊的漲跌膠囊
      // 也有漸層,不可用「第一個有漸層的 Container」找)
      final body = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(LiveQuoteScope),
              matching: find.byType(Container),
            )
            .first,
      );
      final gradient =
          (body.decoration! as BoxDecoration).gradient! as LinearGradient;
      expect(gradient.colors.first, AppTheme.upColor.withValues(alpha: 0.15));
    });

    testWidgets('🚨 鎖漲停 → 上方徽章「漲停鎖」(以交易所漲跌停價判斷)', (tester) async {
      widenViewport(tester);
      final center = _LiveCenter(
        LiveQuoteState(
          entries: {
            '2330': LiveQuoteEntry(
              symbol: '2330',
              date: DateTime(2026, 10, 6),
              price: 110,
              displaySource: LiveDisplaySource.locked,
              previousClose: 100,
              quoteTime: '10:14:50',
              isClosingQuote: false,
              limitUp: 110,
              limitDown: 90,
              isLimitUpLocked: true,
            ),
          },
        ),
      );
      await tester.pumpWidget(
        buildTestWidget(stockState: content, liveCenter: center, now: morning),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('price.limitUpLocked'), findsOneWidget);
    });

    testWidgets('🚨 上下滑換股 → 新代號帶著的閃色事件不閃(使用者沒看到那次變動)', (tester) async {
      widenViewport(tester);
      LiveQuoteEntry flashing(String symbol, double price, int id) =>
          LiveQuoteEntry(
            symbol: symbol,
            date: DateTime(2026, 10, 6),
            price: price,
            displaySource: LiveDisplaySource.trade,
            previousClose: 100,
            quoteTime: '10:14:50',
            isClosingQuote: false,
            flash: LiveQuoteFlash(id: id, up: true),
          );
      final center = _LiveCenter(
        LiveQuoteState(
          entries: {
            '2330': flashing('2330', 103, 1),
            '2317': flashing('2317', 257, 2),
          },
        ),
      );
      await tester.pumpWidget(
        buildTestWidget(
          stockState: content,
          liveCenter: center,
          now: morning,
          browsingContext: const ['2330', '2317'],
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pump();
      await tester.pump();
      expect(find.text('257.00'), findsOneWidget, reason: '前提:已換到 2317');

      final tint = priceFlashTint(tester);
      expect(tint, isNull);
    });

    testWidgets('新聞分頁載入中原地換股：換股後只顯示新股票的新聞', (tester) async {
      widenViewport(tester);
      final pending2330 = Completer<StockNews>();
      NewsItemEntry n(String id) => NewsItemEntry(
        id: id,
        source: '鉅亨網',
        title: '標題$id',
        url: 'https://example.com/$id',
        category: 'OTHER',
        publishedAt: DateTime.now(),
        fetchedAt: DateTime.now(),
      );
      StockNews news(String id) => StockNews(
        items: [n(id)],
        otherStocksByNewsId: const {},
        nameStatus: StockNameStatus.matched,
      );
      await tester.pumpWidget(
        buildTestWidget(
          stockState: content,
          browsingContext: const ['2330', '2317'],
          extraOverrides: [
            stockNewsProvider.overrideWith(
              (ref, s) => s == '2330'
                  ? pending2330.future
                  : Future.value(news('2317-only')),
            ),
          ],
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('stockDetail.tabNews'));
      await tester.pump(
        const Duration(seconds: 1),
      ); // 2330 仍在載入（shimmer，不可 pumpAndSettle）

      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      pending2330.complete(news('2330-only'));
      await tester.pump();

      expect(find.text('標題2317-only'), findsOneWidget);
      expect(find.text('標題2330-only'), findsNothing);
    });

    testWidgets('🚨 App 開著跨過午夜、畫面沒重建 → 登記改成還沒有今天正式資料', (tester) async {
      widenViewport(tester);
      final center = _LiveCenter(const LiveQuoteState());
      final clock = _FakeTimeClock(DateTime(2026, 10, 6, 23, 59, 30), tester);
      final today = StockDetailState(
        price: StockPriceState(
          stock: content.price.stock,
          latestPrice: DailyPriceEntry(
            symbol: '2330',
            date: DateTime(2026, 10, 6),
            close: 100,
            priceChange: -1,
          ),
        ),
        dataDate: DateTime(2026, 10, 6),
      );
      await tester.pumpWidget(
        buildTestWidget(stockState: today, liveCenter: center, clock: clock),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(
        center.registered.values.single.single.hasOfficialToday,
        isTrue,
        reason: '前提:10/6 晚上,資料是 10/6',
      );

      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(center.registered.values.single.single.hasOfficialToday, isFalse);
    });

    testWidgets('🚨 上下滑換股 → 登記與上方價格換到新的代號', (tester) async {
      widenViewport(tester);
      final center = _LiveCenter(
        LiveQuoteState(
          entries: {'2330': entry('2330', 103), '2317': entry('2317', 257)},
        ),
      );
      await tester.pumpWidget(
        buildTestWidget(
          stockState: content,
          liveCenter: center,
          now: morning,
          browsingContext: const ['2330', '2317'],
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('103.00'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(
        [for (final r in center.registered.values.single) r.symbol],
        ['2317'],
      );
      expect(find.text('257.00'), findsOneWidget);
      expect(find.text('103.00'), findsNothing);
    });
  });
}

class _FixedBrowsingContext extends StockBrowsingContext {
  _FixedBrowsingContext(this.symbols);

  final List<String> symbols;

  @override
  List<String> build() => symbols;
}

/// 跟著 testWidgets 假時間走的時鐘:pump 推進多久,現在就晚多久
class _FakeTimeClock implements AppClock {
  _FakeTimeClock(this.base, this.tester) : _start = tester.binding.clock.now();
  final DateTime base;
  final WidgetTester tester;
  final DateTime _start;

  @override
  DateTime now() => base.add(tester.binding.clock.now().difference(_start));
}

class _Clock implements AppClock {
  _Clock(this.value);
  final DateTime value;
  @override
  DateTime now() => value;
}

/// 記錄登記、可推送新狀態的報價中心(不發請求)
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
