import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/theme/color_contrast.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/domain/models/live_quote.dart';
import 'package:daredevil/presentation/providers/live_quote_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/core/theme/semantic_colors.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/providers/price_alert_provider.dart';
import 'package:daredevil/presentation/screens/alerts/alerts_screen.dart';
import 'package:daredevil/presentation/widgets/price_alert_dialog.dart';
import 'package:daredevil/presentation/widgets/empty_state.dart';
import 'package:daredevil/presentation/widgets/shimmer_loading.dart';

import '../../../helpers/contrast_helpers.dart';
import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';
import '../../../helpers/phone_layout_helpers.dart';

// ==========================================
// Fake Notifier
// ==========================================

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
  }) async => true;
}

// ==========================================
// Test Helpers
// ==========================================

PriceAlertEntry createAlert({
  int id = 1,
  String symbol = '2330',
  String alertType = 'ABOVE',
  double targetValue = 900.0,
  bool isActive = true,
  DateTime? triggeredAt,
  String? note,
  String? managedBy,
}) {
  return PriceAlertEntry(
    id: id,
    symbol: symbol,
    alertType: alertType,
    targetValue: targetValue,
    isActive: isActive,
    triggeredAt: triggeredAt,
    note: note,
    managedBy: managedBy,
    createdAt: DateTime(2026, 2, 13),
  );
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
    PriceAlertState? alertState,
    Brightness brightness = Brightness.light,
    _LiveCenter? liveCenter,
    DateTime? now,
  }) {
    final state = alertState ?? const PriceAlertState();
    return buildProviderTestApp(
      const AlertsScreen(),
      overrides: [
        priceAlertProvider.overrideWith(() {
          final n = FakePriceAlertNotifier();
          n.initialState = state;
          return n;
        }),
        if (now != null) appClockProvider.overrideWithValue(_Clock(now)),
      ],
      brightness: brightness,
      liveQuoteCenter: liveCenter == null ? null : () => liveCenter,
    );
  }

  group('AlertsScreen', () {
    testWidgets('🚨 清單項目不得有 entrance 動畫——捲動會重播(2026-08-16 實機)', (tester) async {
      // ListView.builder 的 itemBuilder 在項目捲進畫面時才建構,把
      // `.animate().fadeIn(delay: 50ms * index)` 寫在裡面等於**每次捲動都
      // 重跑一次淡入**,而且越後面延遲越長(第 36 筆是 1750ms)。使用者實機
      // 回報「下捲很不順暢」。自選股清單沒有這個寫法,所以只有警示頁會卡。
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          alertState: PriceAlertState(
            alerts: [
              for (var i = 0; i < 12; i++)
                createAlert(
                  id: i + 1,
                  symbol: '23${i.toString().padLeft(2, '0')}',
                ),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(
        find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Animate),
        ),
        findsNothing,
        reason: '捲動清單的 item 不該有進場動畫——builder 重建即重播',
      );
    });

    testWidgets('每日自動的提醒要標示出來,手動的不標', (tester) async {
      // 使用者問「他又是怎麼判斷誰是手動的」——那正是因為畫面上看不出來
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          alertState: PriceAlertState(
            alerts: [
              createAlert(id: 1, symbol: '2330', managedBy: 'TRAILING_MA'),
              createAlert(id: 2, symbol: '2317'),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      // setupTestLocalization 不載入翻譯檔,`.tr()` 回傳原始 key
      // ——既有測試因此一律避開翻譯後文字的斷言
      expect(
        find.text('alert.trailingManaged'),
        findsOneWidget,
        reason: '兩筆裡只有一筆是自動的,手動那筆不得有標示',
      );
    });

    testWidgets('shows shimmer loading state', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(alertState: const PriceAlertState(isLoading: true)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(GenericListShimmer), findsOneWidget);
    });

    testWidgets('shows empty state when no alerts', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.byIcon(Icons.notifications_off_outlined), findsOneWidget);
    });

    testWidgets('shows error state', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          alertState: const PriceAlertState(error: 'Network error'),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(EmptyState), findsOneWidget);
    });

    testWidgets('shows app bar with title', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(AppBar), findsOneWidget);
    });

    testWidgets('新增鈕在標題列，不疊在清單右側那一排開關上', (tester) async {
      applyPhoneScenario(tester, normalTextPhones.last);
      await tester.pumpWidget(
        buildTestWidget(
          alertState: PriceAlertState(
            alerts: [
              for (var i = 0; i < 12; i++)
                createAlert(id: i + 1, symbol: '${2301 + i}'),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      final add = find.byTooltip('alert.create');
      expect(
        find.descendant(of: add, matching: find.byIcon(Icons.add)),
        findsOneWidget,
      );
      expect(
        tester.getRect(add).bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(ListView)).top),
      );
    });

    testWidgets('shows grouped alert cards', (tester) async {
      widenViewport(tester);
      final alerts = [
        createAlert(id: 1, symbol: '2330', alertType: 'ABOVE'),
        createAlert(id: 2, symbol: '2330', alertType: 'BELOW'),
      ];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      // One Card group for symbol 2330
      expect(find.byType(Card), findsOneWidget);
      // Two alert tiles
      expect(find.byType(ListTile), findsNWidgets(2));
    });

    testWidgets('shows symbol badge in group header', (tester) async {
      widenViewport(tester);
      final alerts = [createAlert(symbol: '2330')];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('2330'), findsAtLeastNWidgets(1));
    });

    for (final brightness in Brightness.values) {
      testWidgets('代號徽章與說明文字看得清楚（${brightness.name}）', (tester) async {
        widenViewport(tester);
        await tester.pumpWidget(
          buildTestWidget(
            alertState: PriceAlertState(
              alerts: [
                createAlert(symbol: '2330'),
                createAlert(id: 2, symbol: '2317', isActive: false),
              ],
            ),
            brightness: brightness,
          ),
        );
        await tester.pump(const Duration(seconds: 1));

        expect(find.text('2330'), findsOneWidget);
        expect(lowContrastNeutrals(), isEmpty);
      });
    }

    testWidgets('shows switch for active alert', (tester) async {
      widenViewport(tester);
      final alerts = [createAlert(isActive: true)];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(Switch), findsOneWidget);
    });

    testWidgets('shows note text', (tester) async {
      widenViewport(tester);
      final alerts = [createAlert(note: 'My note')];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('My note'), findsOneWidget);
    });

    testWidgets('🚨 主檔查不到的啟用中提醒要標「無法監控」', (tester) async {
      // release build 的 AppLogger 全等級靜默,monitor 的 warning 到不了
      // GUI 使用者——這顆徽章是「提醒掛在下市代號上永遠不會響」唯一的
      // 可見訊號,而唯一能修的人就是看這個畫面的人(2026-08-29 review)
      widenViewport(tester);
      final alerts = [createAlert(symbol: '9999', isActive: true)];
      await tester.pumpWidget(
        buildTestWidget(
          alertState: PriceAlertState(
            alerts: alerts,
            unmonitorableSymbols: const {'9999'},
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('alert.unmonitorable'), findsOneWidget);
    });

    testWidgets('已停用的提醒不標「無法監控」——它本來就不在監控隊列', (tester) async {
      widenViewport(tester);
      final alerts = [createAlert(symbol: '9999', isActive: false)];
      await tester.pumpWidget(
        buildTestWidget(
          alertState: PriceAlertState(
            alerts: alerts,
            unmonitorableSymbols: const {'9999'},
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('alert.unmonitorable'), findsNothing);
    });

    testWidgets('主檔查得到的提醒不標「無法監控」', (tester) async {
      widenViewport(tester);
      final alerts = [createAlert(symbol: '2330', isActive: true)];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('alert.unmonitorable'), findsNothing);
    });

    testWidgets('shows triggered alert with special styling', (tester) async {
      widenViewport(tester);
      final alerts = [
        createAlert(
          isActive: false,
          triggeredAt: DateTime(2026, 2, 14, 10, 30),
        ),
      ];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      // Triggered alert shows time: "2/14 10:30"
      expect(find.textContaining('2/14'), findsAtLeastNWidgets(1));
    });

    testWidgets('multiple symbol groups', (tester) async {
      widenViewport(tester);
      final alerts = [
        createAlert(id: 1, symbol: '2330'),
        createAlert(id: 2, symbol: '2317'),
      ];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      // Two Card groups
      expect(find.byType(Card), findsNWidgets(2));
    });

    // 圖示語意(2026-08-16 實機):`above`/`below` 原本是 Icons.trending_up /
    // trending_down 配股價紅綠,而自選股卡片的**趨勢狀態**用的是
    // Icons.trending_up_rounded 配同一組紅綠——兩個 20px 下分不出來的圖示,
    // 表達的卻是完全不同的事(提醒方向 vs 股票趨勢)。
    //
    // 均線階梯上線後矛盾天天出現:每檔強勢股都掛 BELOW,於是仁寶漲停 +9.92%
    // 在自選股頁是紅色上箭頭、在警示頁是綠色下箭頭。改用「穿越門檻線」的
    // 中性圖示 + 中性色,把紅綠趨勢箭頭留給股價專用。
    testWidgets('ABOVE 用穿越門檻線的中性圖示,不得借用趨勢箭頭', (tester) async {
      widenViewport(tester);
      final alerts = [createAlert(alertType: 'ABOVE')];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.vertical_align_top), findsOneWidget);
      expect(
        find.byIcon(Icons.trending_up),
        findsNothing,
        reason: '趨勢箭頭是股價趨勢專用,不得用來表達提醒方向',
      );
    });

    testWidgets('🚨 提醒圖示不得使用股價紅綠(專案色彩規則:紅綠專屬股價)', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          alertState: PriceAlertState(
            alerts: [
              createAlert(id: 1, symbol: '2330', alertType: 'ABOVE'),
              createAlert(id: 2, symbol: '2317', alertType: 'BELOW'),
            ],
          ),
          brightness: Brightness.dark,
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      final icons = tester
          .widgetList<Icon>(find.byType(Icon))
          .where(
            (i) =>
                i.icon == Icons.vertical_align_top ||
                i.icon == Icons.vertical_align_bottom,
          )
          .toList();
      expect(icons, hasLength(2), reason: '前提:兩筆提醒的圖示都找得到');
      for (final icon in icons) {
        expect(
          icon.color,
          isNot(AppTheme.upColor),
          reason: '${icon.icon} 用了股價漲色',
        );
        expect(
          icon.color,
          isNot(PriceColors.downFor(Brightness.dark)),
          reason: '${icon.icon} 用了股價跌色',
        );
      }
    });

    testWidgets('BELOW 用穿越門檻線的中性圖示,不得借用趨勢箭頭', (tester) async {
      widenViewport(tester);
      final alerts = [createAlert(alertType: 'BELOW')];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.vertical_align_bottom), findsOneWidget);
      expect(
        find.byIcon(Icons.trending_down),
        findsNothing,
        reason: '趨勢箭頭是股價趨勢專用,不得用來表達提醒方向',
      );
    });

    testWidgets(
      'shows percent icon for CHANGE_PCT alert（2026-07-23 稽核：兩處 switch 統一為 AlertTypeIcon extension）',
      (tester) async {
        widenViewport(tester);
        final alerts = [createAlert(alertType: 'CHANGE_PCT')];
        await tester.pumpWidget(
          buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
        );
        await tester.pump(const Duration(seconds: 1));

        expect(find.byIcon(Icons.percent), findsOneWidget);
      },
    );

    testWidgets('shows bar_chart icon for VOLUME_SPIKE alert', (tester) async {
      widenViewport(tester);
      final alerts = [createAlert(alertType: 'VOLUME_SPIKE')];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.bar_chart), findsOneWidget);
    });

    testWidgets('shows arrow icons for RSI alerts', (tester) async {
      widenViewport(tester);
      final alerts = [
        createAlert(id: 1, alertType: 'RSI_OVERBOUGHT'),
        createAlert(id: 2, alertType: 'RSI_OVERSOLD', symbol: '2317'),
      ];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.arrow_upward), findsOneWidget);
      expect(find.byIcon(Icons.arrow_downward), findsOneWidget);
    });

    testWidgets('shows circle icons for KD alerts', (tester) async {
      widenViewport(tester);
      final alerts = [
        createAlert(id: 1, alertType: 'KD_GOLDEN_CROSS'),
        createAlert(id: 2, alertType: 'KD_DEATH_CROSS', symbol: '2317'),
      ];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.add_circle_outline), findsOneWidget);
      expect(find.byIcon(Icons.remove_circle_outline), findsOneWidget);
    });

    testWidgets('shows directional icons for support/resistance', (
      tester,
    ) async {
      widenViewport(tester);
      final alerts = [
        createAlert(id: 1, alertType: 'BREAK_RESISTANCE'),
        createAlert(id: 2, alertType: 'BREAK_SUPPORT', symbol: '2317'),
      ];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.north_east), findsOneWidget);
      expect(find.byIcon(Icons.south_east), findsOneWidget);
    });

    testWidgets('shows emoji_events icon for 52-week high', (tester) async {
      widenViewport(tester);
      final alerts = [createAlert(alertType: 'WEEK_52_HIGH')];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.emoji_events), findsOneWidget);
    });

    testWidgets('shows timeline icon for MA cross alerts', (tester) async {
      widenViewport(tester);
      final alerts = [createAlert(alertType: 'CROSS_ABOVE_MA')];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.timeline), findsOneWidget);
    });

    testWidgets('shows analytics icon for fundamental alerts', (tester) async {
      widenViewport(tester);
      final alerts = [createAlert(alertType: 'REVENUE_YOY_SURGE')];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.analytics), findsOneWidget);
    });

    testWidgets('shows warning icon for trading warning', (tester) async {
      widenViewport(tester);
      final alerts = [createAlert(alertType: 'TRADING_WARNING')];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.warning_amber), findsOneWidget);
    });

    testWidgets('shows person icons for insider alerts', (tester) async {
      widenViewport(tester);
      final alerts = [
        createAlert(id: 1, alertType: 'INSIDER_SELLING'),
        createAlert(id: 2, alertType: 'INSIDER_BUYING', symbol: '2317'),
      ];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.person_remove), findsOneWidget);
      expect(find.byIcon(Icons.person_add), findsOneWidget);
    });

    testWidgets('shows lock icon for high pledge ratio', (tester) async {
      widenViewport(tester);
      final alerts = [createAlert(alertType: 'HIGH_PLEDGE_RATIO')];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.lock), findsOneWidget);
    });

    testWidgets('shows inactive alert without triggered state', (tester) async {
      widenViewport(tester);
      final alerts = [createAlert(isActive: false)];
      await tester.pumpWidget(
        buildTestWidget(alertState: PriceAlertState(alerts: alerts)),
      );
      await tester.pump(const Duration(seconds: 1));

      // Inactive non-triggered alert has a switch
      expect(find.byType(Switch), findsOneWidget);
    });
  });

  group('錯誤頁與空狀態在手機上（小螢幕、放大字級）', () {
    for (final error in ['Database error', 'Network error']) {
      for (final scenario in phoneScenarios) {
        testWidgets('$error：$scenario 不溢位', (tester) async {
          applyPhoneScenario(tester, scenario);
          await tester.pumpWidget(
            buildTestWidget(alertState: PriceAlertState(error: error)),
          );
          await tester.pump(const Duration(seconds: 1));

          expect(tester.takeException(), isNull);
          expect(find.byType(EmptyState), findsOneWidget);
          // 空狀態分支沒有按鈕：有重試才證明走到錯誤分支
          expect(find.text('common.retry'), findsOneWidget);
        });
      }
    }

    for (final scenario in phoneScenarios) {
      testWidgets('無提醒：$scenario 不溢位', (tester) async {
        applyPhoneScenario(tester, scenario);
        await tester.pumpWidget(buildTestWidget());
        await tester.pump(const Duration(seconds: 1));

        expect(tester.takeException(), isNull);
        expect(find.byType(EmptyState), findsOneWidget);
      });
    }
  });

  group('新增提醒：對話框拿到這一檔的盤後最新一筆與市場別', () {
    const symbol = '9871';

    /// 主檔與價格寫進共用的測試 DB（代號只有這裡用、測完刪掉），按「+」、
    /// 輸入代號、按下一步
    Future<_LiveCenter> enterSymbol(
      WidgetTester tester, {
      required bool listed,
      String typed = symbol,
    }) async {
      widenViewport(tester);
      final center = _LiveCenter(const LiveQuoteState());
      await tester.pumpWidget(
        buildTestWidget(liveCenter: center, now: DateTime(2026, 10, 6, 10, 15)),
      );
      await tester.pump(const Duration(seconds: 1));
      final db = ProviderScope.containerOf(
        tester.element(find.byType(AlertsScreen)),
      ).read(databaseProvider);
      addTearDown(() async {
        await (db.delete(
          db.dailyPrice,
        )..where((t) => t.symbol.equals(symbol))).go();
        await (db.delete(
          db.stockMaster,
        )..where((t) => t.symbol.equals(symbol))).go();
      });
      await tester.runAsync(() async {
        await db.upsertStock(
          StockMasterCompanion.insert(
            symbol: symbol,
            name: 'x',
            market: 'TWSE',
            isActive: Value(listed),
          ),
        );
        await db
            .into(db.dailyPrice)
            .insert(
              DailyPriceCompanion.insert(
                symbol: symbol,
                date: DateTime(2026, 10, 5),
                close: const Value(50),
              ),
            );
      });

      // 頁面有持續的動畫，pumpAndSettle 等不到靜止：用固定時間推進
      await tester.tap(find.byTooltip('alert.create'));
      await tester.pump(const Duration(seconds: 1));
      await tester.enterText(find.byType(TextField), typed);
      await tester.tap(find.text('common.next'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      return center;
    }

    testWidgets('🚨 對話框開著時登記這一檔；價格標成最近收盤並預填', (tester) async {
      final center = await enterSymbol(tester, listed: true);
      expect(find.byType(CreatePriceAlertDialog), findsOneWidget);
      expect(
        center.registered.values
            .expand((e) => e)
            .map((r) => (r.symbol, r.market, r.hasOfficialToday)),
        [(symbol, 'TWSE', false)],
      );
      expect(find.text('alert.lastClosePrice'), findsOneWidget);
      final field = tester.widget<TextField>(
        find
            .descendant(
              of: find.byType(CreatePriceAlertDialog),
              matching: find.byType(TextField),
            )
            .first,
      );
      expect(field.controller!.text, '50.00');
    });

    testWidgets('輸入全形代號照樣找得到，帶進下一步的是半形', (tester) async {
      final fullWidth = String.fromCharCodes(
        symbol.codeUnits.map((c) => c + 0xFEE0),
      );
      await enterSymbol(tester, listed: true, typed: fullWidth);

      final dialog = tester.widget<CreatePriceAlertDialog>(
        find.byType(CreatePriceAlertDialog),
      );
      expect(dialog.symbol, symbol);
    });

    testWidgets('🚨 已下市：輸入代號那步就擋下（不會再有價格，提醒不會觸發）', (tester) async {
      await enterSymbol(tester, listed: false);
      expect(find.text('alert.delisted'), findsOneWidget);
      expect(find.byType(CreatePriceAlertDialog), findsNothing);
    });
  });

  group('距現價多少(2026-10-06,路線圖第 2 項)', () {
    final morning = DateTime(2026, 10, 6, 10, 15);
    // 2330 跌破 885:盤後收 880 已越過;即時 890 還沒——用了即時才顯示距離
    final state = PriceAlertState(
      alerts: [
        createAlert(
          id: 1,
          symbol: '2330',
          alertType: 'BELOW',
          targetValue: 885,
        ),
        createAlert(id: 2, symbol: '2317', isActive: false),
        createAlert(
          id: 3,
          symbol: '2454',
          alertType: 'CHANGE_PCT',
          targetValue: 5,
        ),
        createAlert(
          id: 4,
          symbol: '1101',
          triggeredAt: DateTime(2026, 10, 6, 9, 30),
        ),
        createAlert(id: 5, symbol: '9999', alertType: 'BELOW', targetValue: 10),
      ],
      stockNames: const {'2330': '台積電'},
      stockMarkets: const {
        '2330': 'TWSE',
        '2317': 'TWSE',
        '2454': 'TWSE',
        '1101': 'TWSE',
      },
      latestPrices: {
        '2330': DailyPriceEntry(
          symbol: '2330',
          date: DateTime(2026, 10, 5),
          close: 880,
          priceChange: -5,
        ),
      },
    );
    _LiveCenter live(double price) => _LiveCenter(
      LiveQuoteState(
        entries: {
          '2330': LiveQuoteEntry(
            symbol: '2330',
            date: DateTime(2026, 10, 6),
            price: price,
            displaySource: LiveDisplaySource.trade,
            previousClose: 880,
            quoteTime: '10:14:50',
            isClosingQuote: false,
          ),
        },
      ),
    );

    testWidgets('🚨 只登記有啟用中、未觸發價位提醒且知道市場別的股票', (tester) async {
      widenViewport(tester);
      final center = live(890);
      await tester.pumpWidget(
        buildTestWidget(alertState: state, liveCenter: center, now: morning),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(
        {
          for (final entries in center.registered.values)
            for (final r in entries) r.symbol,
        },
        {'2330'},
        reason: '2317 停用、2454 不是價位型、1101 已觸發、9999 不知道市場別',
      );
    });

    testWidgets('🚨 距離用即時價;頁首顯示報價狀態', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(alertState: state, liveCenter: live(890), now: morning),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('alert.distanceFromPrice'), findsOneWidget);
      expect(find.text('alert.reached'), findsNothing);
      expect(find.text('liveQuote.quoteTime'), findsOneWidget);
    });

    testWidgets('🚨 無法監控的股票不顯示距離：提醒永遠不會響，「已達到」會誤導', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          alertState: state.copyWith(unmonitorableSymbols: const {'2330'}),
          now: morning,
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('alert.unmonitorable'), findsOneWidget);
      expect(find.text('alert.reached'), findsNothing);
      expect(find.text('alert.distanceFromPrice'), findsNothing);
    });

    testWidgets('沒有即時 → 用盤後最新一筆(已越過 → 已達到)', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget(alertState: state, now: morning));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('alert.reached'), findsOneWidget);
    });

    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets('🚨 距離灰字 $brightness:對卡片實際底色 ≥ 4.5', (tester) async {
        widenViewport(tester);
        await tester.pumpWidget(
          buildTestWidget(
            alertState: state,
            liveCenter: live(890),
            now: morning,
            brightness: brightness,
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        final finder = find.text('alert.distanceFromPrice');
        final color = tester.widget<Text>(finder).style!.color!;
        final card = tester.widget<Material>(
          find.ancestor(of: finder, matching: find.byType(Material)).first,
        );
        expect(
          ColorContrast.ratio(color, card.color!),
          greaterThanOrEqualTo(4.5),
        );
      });
    }
  });
}

class _Clock implements AppClock {
  _Clock(this.value);
  final DateTime value;
  @override
  DateTime now() => value;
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
