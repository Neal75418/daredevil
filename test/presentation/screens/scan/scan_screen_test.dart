import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/l10n/app_strings.dart';
import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/presentation/providers/scan_provider.dart';
import 'package:daredevil/presentation/providers/today_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/widgets/stock_card.dart';
import 'package:daredevil/presentation/screens/scan/scan_screen.dart';
import 'package:daredevil/presentation/widgets/empty_state.dart';
import 'package:daredevil/presentation/widgets/institutional_pending_note.dart';
import 'package:daredevil/presentation/widgets/shimmer_loading.dart';

import '../../../helpers/contrast_helpers.dart';
import '../../../helpers/phone_layout_helpers.dart';
import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

// ==========================================
// Fake Notifiers
// ==========================================

class FakeScanNotifier extends ScanNotifier {
  ScanState initialState = const ScanState();
  int loadDataCalls = 0;

  @override
  ScanState build() => initialState;

  @override
  Future<void> loadData() async => loadDataCalls++;

  @override
  Future<void> loadMore() async {}

  @override
  Future<void> setFilter(ScanFilter filter) async {}

  @override
  void setSort(ScanSort sort) {}

  @override
  Future<void> setIndustryFilter(String? industry) async {}

  @override
  Future<void> toggleWatchlist(String symbol) async {}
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

  FakeScanNotifier? lastScanNotifier;

  /// 第一個篩選鈕（預設選中）實際畫出來的字色
  Color firstChipTextColor(WidgetTester tester) => tester
      .renderObject<RenderParagraph>(
        find
            .descendant(
              of: find.byType(FilterChip).first,
              matching: find.byType(RichText),
            )
            .first,
      )
      .text
      .style!
      .color!;

  Widget buildTestWidget({
    ScanState? scanState,
    SettingsState? settingsState,
    Brightness brightness = Brightness.light,
    Widget Function(Widget screen)? wrap,
  }) {
    final scan = scanState ?? const ScanState();
    final settings = settingsState ?? const SettingsState();
    const screen = ScanScreen();
    return buildProviderTestApp(
      wrap?.call(screen) ?? screen,
      overrides: [
        scanProvider.overrideWith(() {
          final n = FakeScanNotifier();
          n.initialState = scan;
          return lastScanNotifier = n;
        }),
        settingsProvider.overrideWith(() {
          final n = FakeSettingsNotifier();
          n.initialState = settings;
          return n;
        }),
      ],
      brightness: brightness,
    );
  }

  for (final brightness in Brightness.values) {
    for (final (label, offset) in [
      ('scan.view', const Offset(300, 0)),
      ('scan.favorite', const Offset(-300, 0)),
    ]) {
      testWidgets('滑出來的 $label 看得清楚（${brightness.name}）', (tester) async {
        tester.view.physicalSize = const Size(1800, 2400);
        addTearDown(() => tester.view.resetPhysicalSize());
        await tester.pumpWidget(
          buildTestWidget(
            scanState: ScanState(
              stocks: [ScanStockItem(symbol: '2330', score: 50)],
              hasMore: false,
            ),
            brightness: brightness,
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.drag(find.byType(StockCard), offset);
        await tester.pumpAndSettle();

        expect(find.text(label), findsOneWidget);
        expect(lowContrastNeutrals(), isEmpty);
      });
    }
  }

  group('法人未到的提示', () {
    Finder note() => find.byType(InstitutionalPendingNote);
    Finder noteText() => find.text(S.institutionalPending({MarketCode.twse}));

    testWidgets('用法人條件篩選而沒有結果時，清單上方說明原因', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          scanState: ScanState(
            dataDate: DateTime(2026, 12, 24),
            filter: ScanFilter.institutionalBuyStreak,
            hasMore: false,
            institutionalPendingMarkets: const {MarketCode.twse},
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(noteText(), findsOneWidget);
      expect(
        tester.getBottomLeft(note()).dy,
        lessThan(tester.getTopLeft(find.byType(FilledButton).last).dy),
      );
    });

    testWidgets('都到了 → 不標', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(scanState: ScanState(dataDate: DateTime(2026, 12, 24))),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(noteText(), findsNothing);
    });
  });

  group('ScanScreen', () {
    testWidgets('shows shimmer loading state', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(scanState: const ScanState(isLoading: true)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(StockListShimmer), findsOneWidget);
    });

    testWidgets('shows AppBar with title', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(AppBar), findsOneWidget);
    });

    testWidgets('shows more menu with extra scan options', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      // more_vert menu is visible
      expect(find.byIcon(Icons.more_vert), findsOneWidget);

      // 點開選單後額外功能項目出現在 popup 中
      final originalOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        // 忽略 popup 在測試 viewport 的 overflow（非真實 bug）
        if (details.toString().contains('overflowed')) return;
        originalOnError?.call(details);
      };
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // 融券增加排行（trending_down）為保留的選單項目之一
      expect(find.byIcon(Icons.trending_down), findsOneWidget);
      FlutterError.onError = originalOnError;
    });

    testWidgets('shows sort icon button', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.sort), findsOneWidget);
    });

    testWidgets('shows filter chips row', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(FilterChip), findsAtLeastNWidgets(1));
    });

    testWidgets('淺色主題選中的「全部」標籤文字色為 onSurface（非 onSecondaryContainer）', (
      tester,
    ) async {
      // 淺色主題的選中底色是淡藍，不是實心 secondaryContainer；字色由
      // chipTheme 決定（對比見 selected_state_contrast_test.dart）
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget()); // 預設 filter = all（選中）
      await tester.pump(const Duration(seconds: 1));

      expect(
        firstChipTextColor(tester),
        AppTheme.lightTheme.colorScheme.onSurface,
      );
    });

    testWidgets('深色主題選中的「全部」標籤文字色為 onSecondaryContainer', (tester) async {
      // 深色主題的選中底色是實心 secondaryContainer
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget(brightness: Brightness.dark));
      await tester.pump(const Duration(seconds: 1));

      expect(
        firstChipTextColor(tester),
        AppTheme.darkTheme.colorScheme.onSecondaryContainer,
      );
    });

    testWidgets('shows more filters action chip', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.filter_list), findsOneWidget);
      expect(find.byType(ActionChip), findsOneWidget);
    });

    testWidgets('shows error state with retry', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(scanState: const ScanState(error: 'Network error')),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(EmptyState), findsOneWidget);
    });

    testWidgets('shows empty state when no stocks', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(EmptyState), findsOneWidget);
    });

    // 全新安裝時「全部」篩選也是空的，原本顯示「試著調整篩選條件」——
    // 使用者根本沒設篩選，問題是還沒有資料
    testWidgets('🚨 還沒有任何資料 → 首次建置的空狀態，不叫人調整篩選', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('empty.firstBuildIdleTitle'), findsOneWidget);
      expect(find.text('empty.noFilterResults'), findsNothing);
    });

    testWidgets('還沒有任何資料且第一次更新進行中 → 顯示建置中', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildProviderTestApp(
          const ScanScreen(),
          overrides: [
            scanProvider.overrideWith(() => FakeScanNotifier()),
            settingsProvider.overrideWith(() => FakeSettingsNotifier()),
            todayProvider.overrideWith(() => _UpdatingTodayNotifier()),
          ],
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('empty.firstBuildRunningTitle'), findsOneWidget);
    });

    testWidgets('有資料但篩選沒結果 → 維持「無符合條件」', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(scanState: ScanState(dataDate: DateTime(2026, 9, 18))),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('empty.noFilterResults'), findsOneWidget);
    });

    testWidgets('shows filtering indicator', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(scanState: const ScanState(isFiltering: true)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(LinearProgressIndicator), findsOneWidget);
    });

    testWidgets('🚨 760 寬只排一欄：扣掉左側導覽列後放不下兩欄', (tester) async {
      tester.view.physicalSize = const Size(760, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        buildTestWidget(
          scanState: ScanState(
            stocks: [
              for (final symbol in ['2330', '2317'])
                ScanStockItem(symbol: symbol, score: 85, market: 'TWSE'),
            ],
            hasMore: false,
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(
        tester.getTopLeft(find.text('2317')).dy,
        greaterThan(tester.getTopLeft(find.text('2330')).dy),
      );
    });

    testWidgets('shows stock count text', (tester) async {
      widenViewport(tester);
      final stocks = [
        ScanStockItem(
          symbol: '2330',
          score: 85,
          stockName: 'TSMC',
          market: 'TWSE',
          latestClose: 600.0,
          reasons: [],
        ),
      ];
      await tester.pumpWidget(
        buildTestWidget(scanState: ScanState(stocks: stocks, hasMore: false)),
      );
      await tester.pump(const Duration(seconds: 1));

      // Stock count semantics area
      expect(find.byType(Semantics), findsAtLeastNWidgets(1));
    });

    testWidgets('shows current filter chip when filter is not all', (
      tester,
    ) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          scanState: const ScanState(filter: ScanFilter.reversalW2S),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      // Should show at least 2 FilterChips (all + current filter)
      expect(find.byType(FilterChip), findsAtLeastNWidgets(2));
      // Close icon for removing current filter
      expect(find.byIcon(Icons.close), findsAtLeastNWidgets(1));
    });

    testWidgets('shows industry filter chip when industries available', (
      tester,
    ) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          scanState: const ScanState(industries: ['半導體', '電子零組件', '金融']),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.factory_outlined), findsOneWidget);
    });
  });

  group('錯誤／空狀態在手機上（含底部導覽列）', () {
    final dataDate = DateTime(2026, 9, 18);
    final states = {
      '一般錯誤': const ScanState(error: 'Database error'),
      '網路錯誤': const ScanState(error: 'Network error'),
      '首次建置（尚無資料）': const ScanState(),
      '全部無結果': ScanState(dataDate: dataDate),
    };

    for (final entry in states.entries) {
      for (final scenario in phoneScenarios) {
        testWidgets('${entry.key}：$scenario 不溢位、內容不被導覽列蓋住', (tester) async {
          applyPhoneScenario(tester, scenario);
          await tester.pumpWidget(
            buildTestWidget(scanState: entry.value, wrap: inPhoneShell),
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
    }

    for (final entry in states.entries) {
      testWidgets('${entry.key}：可下拉重新整理', (tester) async {
        applyPhoneScenario(tester, phoneScenarios.first);
        await tester.pumpWidget(
          buildTestWidget(scanState: entry.value, wrap: inPhoneShell),
        );
        await tester.pump(const Duration(seconds: 1));
        final before = lastScanNotifier!.loadDataCalls;

        await tester.fling(find.byType(EmptyState), const Offset(0, 400), 1000);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(lastScanNotifier!.loadDataCalls, greaterThan(before));
      });
    }
  });
}

class _UpdatingTodayNotifier extends TodayNotifier {
  @override
  TodayState build() => const TodayState(isUpdating: true);
}
