// 個股頁「新增提醒」面板的錯誤要看得到。用 hitTestable 判斷：寫在頁面底部的
// 提示條會被面板蓋住，find.text 照樣找得到。真實 zh-TW 翻譯會寫入全域、污染
// 同檔其他測試，故獨立成檔
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/providers/notification_provider.dart';
import 'package:daredevil/presentation/providers/price_alert_provider.dart';
import 'package:daredevil/presentation/providers/stock_detail_provider.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/alerts_tab.dart';
import 'package:daredevil/presentation/widgets/common/drag_handle.dart';
import 'package:daredevil/presentation/widgets/number_text_field.dart';

import '../../../../helpers/provider_test_helpers.dart';
import '../../../../helpers/widget_test_helpers.dart';

class _StockDetail extends StockDetailNotifier {
  _StockDetail(super.symbol);

  @override
  StockDetailState build() => const StockDetailState();

  @override
  Future<void> loadInsiderData() async {}

  @override
  Future<void> loadData() async {}
}

class _Alerts extends PriceAlertNotifier {
  final created = <({AlertType type, double target})>[];

  /// 存檔的結果；測試要停在「存檔中」時換成還沒完成的
  Future<bool> result = Future.value(true);

  @override
  PriceAlertState build() => const PriceAlertState();

  @override
  Future<void> loadAlerts() async {}

  @override
  Future<bool> createAlert({
    required String symbol,
    required AlertType alertType,
    required double targetValue,
    String? note,
  }) {
    created.add((type: alertType, target: targetValue));
    return result;
  }
}

class _Notifications extends NotificationNotifier {
  _Notifications(this.granted);
  final bool granted;

  @override
  NotificationState build() => NotificationState(hasPermission: granted);

  @override
  Future<bool> ensurePermission() async => granted;
}

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  late _Alerts alerts;

  /// 個股頁的鈕、面板的標題與面板的鈕都叫「新增提醒」；面板的鈕在最後面
  final createButton = find.text('新增提醒').last;
  final sheet = find.byType(BottomSheet);
  Finder visible(String text) => find.text(text).hitTestable();

  Future<void> openSheet(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    bool granted = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    alerts = _Alerts();
    await tester.pumpWidget(
      buildProviderTestApp(
        const AlertsTab(symbol: '2330'),
        overrides: [
          stockDetailProvider.overrideWith2(_StockDetail.new),
          priceAlertProvider.overrideWith(() => alerts),
          notificationProvider.overrideWith(() => _Notifications(granted)),
        ],
        zhTranslations: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(createButton);
    await tester.pumpAndSettle();
    await tester.tap(createButton);
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
  }

  Future<void> submit(WidgetTester tester, String value) async {
    await tester.enterText(find.byType(NumberTextField), value);
    await tester.tap(createButton);
    await tester.pumpAndSettle();
  }

  for (final (value, message) in [
    ('', '請輸入數值'),
    ('.', '請輸入有效的數字'),
    ('0', '數值必須大於零'),
  ]) {
    testWidgets('填「$value」：欄位下方寫「$message」，改了就收起來', (tester) async {
      await openSheet(tester);
      await submit(tester, value);

      expect(visible(message), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(NumberTextField),
          matching: find.text(message),
        ),
        findsOneWidget,
      );
      expect(alerts.created, isEmpty);

      await tester.enterText(find.byType(NumberTextField), '900');
      await tester.pumpAndSettle();
      expect(find.text(message), findsNothing);
      await tester.tap(createButton);
      await tester.pumpAndSettle();
      expect(alerts.created.single, (type: AlertType.above, target: 900));
      expect(sheet, findsNothing);
      expect(visible('提醒建立成功'), findsOneWidget);
    });
  }

  testWidgets('沒有通知權限：存好後寫明不會跳通知，不寫「建立成功」', (tester) async {
    await openSheet(tester, granted: false);
    await submit(tester, '900');
    expect(alerts.created, hasLength(1));
    expect(sheet, findsNothing);
    expect(find.textContaining('提醒已建立,但系統未授權通知').hitTestable(), findsOneWidget);
    expect(find.text('提醒建立成功'), findsNothing);
  });

  testWidgets('存檔失敗寫在面板裡，再按一次就收起來', (tester) async {
    await openSheet(tester);
    alerts.result = Future.value(false);
    await submit(tester, '900');
    expect(visible('建立提醒失敗'), findsOneWidget);
    expect(sheet, findsOneWidget);

    final saving = Completer<bool>();
    alerts.result = saving.future;
    await tester.tap(createButton);
    await tester.pump();
    expect(find.text('建立提醒失敗'), findsNothing);
    saving.complete(true);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
  });

  testWidgets('存檔失敗之後清空再按：只剩「請輸入數值」', (tester) async {
    await openSheet(tester);
    alerts.result = Future.value(false);
    await submit(tester, '900');
    await submit(tester, '');
    expect(visible('請輸入數值'), findsOneWidget);
    expect(find.text('建立提醒失敗'), findsNothing);
  });

  testWidgets('存檔途中關掉面板，存完不出錯', (tester) async {
    await openSheet(tester);
    final saving = Completer<bool>();
    alerts.result = saving.future;
    await tester.enterText(find.byType(NumberTextField), '900');
    await tester.tap(createButton);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(sheet, findsNothing);
    saving.complete(true);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final (where, size, keyboard, textScale, fieldHidden) in [
    ('矮的手機開著鍵盤', const Size(375, 667), 260.0, 1.0, false),
    ('小手機橫放、字級放大，欄位捲在外面', const Size(568, 320), 0.0, 1.3, true),
  ]) {
    testWidgets('$where：捲到按鈕按下去，錯誤在看得到的地方', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openSheet(tester, size: size);
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '面板放不下要能捲');

      Future<void> scrollAndSubmit(String value) async {
        await tester.enterText(find.byType(NumberTextField), value);
        // 打字時輸入框會把自己捲回來：等它停了再往下捲
        await tester.pumpAndSettle();
        await tester.ensureVisible(createButton);
        await tester.pumpAndSettle();
        final hidden =
            tester.getBottomLeft(find.byType(NumberTextField)).dy <
            tester
                .getTopLeft(
                  find.ancestor(
                    of: find.byType(NumberTextField),
                    matching: find.byType(SingleChildScrollView),
                  ),
                )
                .dy;
        expect(hidden, fieldHidden);
        await tester.tap(createButton);
        await tester.pumpAndSettle();
      }

      for (final (value, message) in [('', '請輸入數值'), ('0', '數值必須大於零')]) {
        await scrollAndSubmit(value);
        expect(visible(message), findsOneWidget);
      }
      alerts.result = Future.value(false);
      await scrollAndSubmit('900');
      expect(visible('建立提醒失敗'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('內容放不下時，往下拉最上面的把手照樣關掉面板', (tester) async {
    await openSheet(tester, size: const Size(375, 667));
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(DragHandle), const Offset(0, 300), 1500);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
  });
}
