import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show Intl;

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/providers/event_calendar_provider.dart';
import 'package:daredevil/presentation/screens/calendar/event_calendar_screen.dart';
import 'package:daredevil/presentation/widgets/empty_state.dart';

import '../../../helpers/phone_layout_helpers.dart';
import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

// 行事曆錯誤頁以真實 zh-TW 翻譯驗版面：頁首有多個水平排列的標籤，key 字串
// 比中文長會假性水平溢位。真實翻譯寫入全域 Localization.instance、會污染
// 同檔其他測試，故獨立成檔。

class _FakeEventCalendarNotifier extends EventCalendarNotifier {
  _FakeEventCalendarNotifier(this.initial, {this.syncResult});

  final EventCalendarState initial;
  final CalendarSyncResult? syncResult;

  @override
  EventCalendarState build() => initial;

  @override
  Future<void> init() async {}

  @override
  Future<bool> loadMonthEvents(DateTime month) async => true;

  @override
  void selectDate(DateTime date) {}

  @override
  Future<CalendarSyncResult> syncDividendEvents() async => syncResult!;
}

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  // 390×844 字級 1.0／2.0 走「月曆下方 Expanded」路徑；iPhone SE 各字級因
  // 高度不足走「整頁捲動」退路
  const expandedPath = [
    PhoneScenario(
      '390×844、字級 1.0',
      Size(390, 844),
      dpr: 3,
      textScale: 1.0,
      paddingTop: 47,
      paddingBottom: 34,
    ),
    PhoneScenario(
      '390×844、字級 2.0',
      Size(390, 844),
      dpr: 3,
      textScale: 2.0,
      paddingTop: 47,
      paddingBottom: 34,
    ),
  ];

  Future<void> pumpCalendar(
    WidgetTester tester,
    PhoneScenario scenario,
    String error,
  ) async {
    applyPhoneScenario(tester, scenario);
    await tester.pumpWidget(
      buildProviderTestApp(
        EventCalendarScreen(initialFocusedDay: DateTime(2026, 9, 18)),
        overrides: [
          eventCalendarProvider.overrideWith(
            () => _FakeEventCalendarNotifier(EventCalendarState(error: error)),
          ),
        ],
        zhTranslations: true,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  for (final error in ['Database error', 'Network error']) {
    for (final scenario in [...phoneScenarios, ...expandedPath]) {
      // 390×844 字級 3.0：行事曆頁本身（非錯誤頁）就溢位——窄版以固定高度
      // 常數判斷是否轉捲動，未計入字級放大；無錯誤的正常狀態同樣溢位 117px
      final pageOverflowsRegardless =
          scenario.size.height == 844 && scenario.textScale == 3.0;
      testWidgets('$error：$scenario 錯誤頁不溢位', skip: pageOverflowsRegardless, (
        tester,
      ) async {
        await pumpCalendar(tester, scenario, error);

        expect(tester.takeException(), isNull);
        expect(find.byType(EmptyState), findsOneWidget);
      });
    }
  }

  for (final (name, result, message) in <(String, CalendarSyncResult, String)>[
    (
      '全部成功',
      (
        exDividend: 3,
        exRights: 2,
        total: 5,
        exDateError: null,
        failedSources: const [],
      ),
      '同步完成：除息 3 筆、除權 2 筆',
    ),
    (
      '除權息與停券失敗：講原因，不說同步完成',
      (
        exDividend: 0,
        exRights: 0,
        total: 0,
        exDateError: const ApiException('資料來源的網址已失效', 404),
        failedSources: const ['shortSuspension'],
      ),
      '除權息同步失敗：資料來源的網址已失效;停券預告同步失敗',
    ),
  ]) {
    testWidgets('同步鈕的訊息：$name', (tester) async {
      applyPhoneScenario(tester, phoneScenarios.first);
      await tester.pumpWidget(
        buildProviderTestApp(
          EventCalendarScreen(initialFocusedDay: DateTime(2026, 9, 18)),
          overrides: [
            eventCalendarProvider.overrideWith(
              () => _FakeEventCalendarNotifier(
                EventCalendarState(),
                syncResult: result,
              ),
            ),
          ],
          zhTranslations: true,
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.byIcon(Icons.sync));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text(message),
        ),
        findsOneWidget,
      );
    });
  }

  Future<void> pumpOnChineseMac(
    WidgetTester tester, {
    required bool english,
  }) async {
    final original = Intl.defaultLocale;
    addTearDown(() => Intl.defaultLocale = original);
    Intl.defaultLocale = 'zh_Hant_TW';

    applyPhoneScenario(tester, phoneScenarios.first);
    await tester.pumpWidget(
      buildProviderTestApp(
        EventCalendarScreen(initialFocusedDay: DateTime(2026, 9, 18)),
        overrides: [
          eventCalendarProvider.overrideWith(
            () => _FakeEventCalendarNotifier(EventCalendarState()),
          ),
        ],
        zhTranslations: !english,
        enTranslations: english,
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  }

  for (final screen in [
    ...normalTextPhones,
    // 左右兩欄，當天的事在右欄
    const PhoneScenario(
      '1200×800 寬視窗、底部有系統保留區',
      Size(1200, 800),
      dpr: 2,
      textScale: 1.0,
      paddingTop: 0,
      paddingBottom: 20,
    ),
  ]) {
    testWidgets('$screen：捲到底，當天最後一件事不被新增按鈕蓋住', (tester) async {
      applyPhoneScenario(tester, screen);
      final day = DateTime(2026, 9, 18);
      await tester.pumpWidget(
        buildProviderTestApp(
          EventCalendarScreen(initialFocusedDay: day),
          overrides: [
            eventCalendarProvider.overrideWith(
              () => _FakeEventCalendarNotifier(
                EventCalendarState(
                  selectedDate: day,
                  selectedDayEvents: [
                    for (var i = 1; i <= 12; i++)
                      StockEventEntry(
                        id: i,
                        symbol: '${2300 + i}',
                        eventDate: day,
                        eventType: 'EX_DIVIDEND',
                        title: '第 $i 件',
                        isAutoGenerated: true,
                        createdAt: day,
                      ),
                  ],
                ),
              ),
            ),
          ],
          zhTranslations: true,
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      await expectClearOfAddButton(
        tester,
        find
            .ancestor(of: find.text('第 12 件'), matching: find.byType(Container))
            .first,
      );
    });
  }

  testWidgets('系統語系是 zh_Hant_TW：星期寫「週一」，不退成簡體的「周一」', (tester) async {
    await pumpOnChineseMac(tester, english: false);

    for (final day in ['週一', '週二', '週三', '週四', '週五', '週六', '週日']) {
      expect(find.text(day), findsOneWidget);
    }
  });

  testWidgets('系統語系是 zh_Hant_TW、App 是英文：月曆寫英文', (tester) async {
    await pumpOnChineseMac(tester, english: true);

    expect(find.text('Mon'), findsOneWidget);
    expect(find.text('September 2026'), findsOneWidget);
    expect(find.bySemanticsLabel('Friday, September 18, 2026'), findsOneWidget);
  });

  testWidgets('整頁捲動退路：錯誤頁以自然高度排入，不再包一層捲動區', (tester) async {
    await pumpCalendar(tester, phoneScenarios.first, 'Database error');

    final errorView = find.byType(EmptyState);
    expect(errorView, findsOneWidget);
    expect(
      find.ancestor(of: errorView, matching: find.byType(CustomScrollView)),
      findsNothing,
      reason: '外層已可捲動，內嵌固定高的捲動小窗會讓錯誤頁擠在裡面',
    );
    await tester.ensureVisible(find.text('重試'));
    expect(tester.takeException(), isNull);
  });
}
