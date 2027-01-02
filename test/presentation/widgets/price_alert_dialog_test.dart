import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/rule_params_alert.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/models/live_quote.dart';
import 'package:daredevil/presentation/providers/live_quote_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/notification_provider.dart';
import 'package:daredevil/presentation/providers/price_alert_provider.dart';
import 'package:daredevil/presentation/widgets/price_alert_dialog.dart';

import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

/// 盤後最新一筆（預設是過去的日子：預填照樣用它）
DailyPriceEntry closeOf(double close, {DateTime? date}) => DailyPriceEntry(
  symbol: '2330',
  date: date ?? DateTime(2026, 10, 5),
  close: close,
  priceChange: 0,
);

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  void widenViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(8000, 6000);
    addTearDown(() => tester.view.resetPhysicalSize());
  }

  group('CreatePriceAlertDialog', () {
    testWidgets('displays symbol', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildProviderTestApp(const CreatePriceAlertDialog(symbol: '2330')),
      );
      await tester.pump();

      expect(find.text('2330'), findsOneWidget);
    });

    testWidgets('displays stock name when provided', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildProviderTestApp(
          const CreatePriceAlertDialog(symbol: '2330', stockName: '台積電'),
        ),
      );
      await tester.pump();

      expect(find.text('台積電'), findsOneWidget);
    });

    testWidgets('hides stock name when null', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildProviderTestApp(const CreatePriceAlertDialog(symbol: '2330')),
      );
      await tester.pump();

      expect(find.text('2330'), findsOneWidget);
      expect(find.text('台積電'), findsNothing);
    });

    testWidgets('pre-fills value field with the latest price', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildProviderTestApp(
          CreatePriceAlertDialog(symbol: '2330', latestPrice: closeOf(850)),
        ),
      );
      await tester.pump();

      expect(find.text('850.00'), findsAtLeastNWidgets(1));
    });

    testWidgets('shows current price hint text', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildProviderTestApp(
          CreatePriceAlertDialog(symbol: '2330', latestPrice: closeOf(850)),
        ),
      );
      await tester.pump();

      // The current price hint uses .tr() which returns the key
      // but the actual price value appears in the pre-filled field
      expect(find.textContaining('850.00'), findsAtLeastNWidgets(1));
    });

    testWidgets('提醒類型以可換行的 ChoiceChip 呈現(每種一顆)', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildProviderTestApp(const CreatePriceAlertDialog(symbol: '2330')),
      );
      await tester.pump();

      final implemented = AlertType.values.where((t) => t.isImplemented).length;
      expect(find.byType(ChoiceChip), findsNWidgets(implemented));
      // 分組必須依 AlertParams.intradayMonitoredTypes(單一事實來源),
      // 不可在 UI 另外硬編碼一份——兩邊各自維護必然漂移(2026-08-08)
      final intraday = AlertType.values
          .where(
            (t) =>
                t.isImplemented &&
                AlertParams.intradayMonitoredTypes.contains(t.value),
          )
          .length;
      expect(intraday, 2, reason: '只有價格高於/低於會被盤中 CLI 每 5 分鐘檢查');
      expect(implemented - intraday, 21, reason: '其餘每日更新後才檢查——UI 必須讓使用者看得出差別');
      expect(
        find.byType(SegmentedButton<AlertType>),
        findsNothing,
        reason: 'SegmentedButton 是 Row,不換行不捲動——23 種類型必然爆版',
      );
    });

    testWidgets('有給 stockName 時標題顯示名稱,沒給時只顯示代碼', (tester) async {
      // 2026-08-08 實機:清單修好了顯示「3231 緯創」,但點進編輯對話框
      // 又變回只有「3231」——「新增」路徑一直有傳 stockName,只有
      // 「編輯」路徑漏了。同一個資訊在兩條路徑不一致。
      widenViewport(tester);
      await tester.pumpWidget(
        buildProviderTestApp(
          const CreatePriceAlertDialog(symbol: '3231', stockName: '緯創'),
        ),
      );
      await tester.pump();
      expect(find.text('緯創'), findsOneWidget);
      expect(find.text('3231'), findsOneWidget);
    });

    testWidgets('🚨 超寬視窗下對話框不得無限拉寬', (tester) async {
      // 2026-08-08 實機(3740px 視窗):對話框整個拉滿,目標價欄位橫跨
      // 全寬,「179.95」在最左、「元」在最右,視覺上斷開。AlertDialog
      // 本身不限內容寬度,而裡面的 Wrap 會吃滿可用寬度。
      //
      // 這條與「窄視窗不得爆版」是**反方向**的守門:一個測太窄、一個
      // 測太寬。原本的 widenViewport 慣例只會撐寬,所以這一側從來沒被
      // 檢查過——爆版看得見,拉太寬看起來只是「有點怪」,更容易忽略。
      tester.view.physicalSize = const Size(3600, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        buildProviderTestApp(const CreatePriceAlertDialog(symbol: '2330')),
      );
      await tester.pump();

      final w = tester.getSize(find.byType(SingleChildScrollView).first).width;
      expect(
        w,
        lessThanOrEqualTo(560.0),
        reason: '對話框內容寬度必須有上限(Material 3 標準 560dp),實測 $w',
      );
    });

    testWidgets('🚨 窄視窗不得 RenderFlex overflow', (tester) async {
      // 2026-08-08 實機:視窗縮小時對話框出現黃黑斜紋
      // 「OVERFLOWED BY 25 PIXELS」,類型標籤被壓成直排。
      //
      // ⚠️ 這個 bug 能活下來,是因為**本檔原本每一條測試都先呼叫
      // widenViewport**(把視窗撐寬以避開 overflow)——那個
      // 慣例的用意是好的(避免無關的 overflow 噪音),但副作用是
      // 「窄視窗爆版」這一整類 bug 在測試裡**結構上不可能被抓到**。
      // 所以這條刻意**不**撐寬,用接近真實的小視窗跑。
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        buildProviderTestApp(const CreatePriceAlertDialog(symbol: '2330')),
      );
      await tester.pump();

      expect(tester.takeException(), isNull, reason: '800px 寬就爆版的話,一般視窗大小都會爆');
    });

    testWidgets('has target value TextField', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildProviderTestApp(const CreatePriceAlertDialog(symbol: '2330')),
      );
      await tester.pump();

      // Two TextFields: target value + note
      expect(find.byType(TextField), findsNWidgets(2));
    });

    testWidgets('has cancel and create buttons', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildProviderTestApp(const CreatePriceAlertDialog(symbol: '2330')),
      );
      await tester.pump();

      // FilledButton is the create button (only one in the dialog)
      expect(find.byType(FilledButton), findsOneWidget);
      // AlertDialog has actions — verify it renders
      expect(find.byType(AlertDialog), findsOneWidget);
    });

    testWidgets('renders in dark mode', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildProviderTestApp(
          const CreatePriceAlertDialog(symbol: '2330', stockName: '台積電'),
          brightness: Brightness.dark,
        ),
      );
      await tester.pump();

      expect(find.text('2330'), findsOneWidget);
      expect(find.text('台積電'), findsOneWidget);
    });

    testWidgets('shows all 23 alert types', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildProviderTestApp(const CreatePriceAlertDialog(symbol: '2330')),
      );
      await tester.pump();

      // 驗證 23 種提醒類型（全部已實作）
      // 基本價格提醒 (3)
      expect(find.text('alert.alertType.above'), findsOneWidget);
      expect(find.text('alert.alertType.below'), findsOneWidget);
      expect(find.text('alert.alertType.changePct'), findsOneWidget);

      // 成交量提醒 (2)
      expect(find.text('alert.alertType.volumeSpike'), findsOneWidget);
      expect(find.text('alert.alertType.volumeAbove'), findsOneWidget);

      // 52 週高低提醒 (2)
      expect(find.text('alert.alertType.week52High'), findsOneWidget);
      expect(find.text('alert.alertType.week52Low'), findsOneWidget);

      // RSI/KD 指標提醒 (4)
      expect(find.text('alert.alertType.rsiOverbought'), findsOneWidget);
      expect(find.text('alert.alertType.rsiOversold'), findsOneWidget);
      expect(find.text('alert.alertType.kdGoldenCross'), findsOneWidget);
      expect(find.text('alert.alertType.kdDeathCross'), findsOneWidget);

      // MA 交叉 + 注意/處置提醒 (4)
      expect(find.text('alert.alertType.crossAboveMa'), findsOneWidget);
      expect(find.text('alert.alertType.crossBelowMa'), findsOneWidget);
      expect(find.text('alert.alertType.tradingWarning'), findsOneWidget);
      expect(find.text('alert.alertType.tradingDisposal'), findsOneWidget);

      // Phase 3: 進階警示類型 (8) — 全部已實作
      expect(find.text('alert.alertType.breakResistance'), findsOneWidget);
      expect(find.text('alert.alertType.breakSupport'), findsOneWidget);
      expect(find.text('alert.alertType.revenueYoySurge'), findsOneWidget);
      expect(find.text('alert.alertType.highDividendYield'), findsOneWidget);
      expect(find.text('alert.alertType.peUndervalued'), findsOneWidget);
      expect(find.text('alert.alertType.insiderSelling'), findsOneWidget);
      expect(find.text('alert.alertType.insiderBuying'), findsOneWidget);
      expect(find.text('alert.alertType.highPledgeRatio'), findsOneWidget);
    });
  });

  // 建立模式會把現價預填進數值欄;切換類型時欄位原本不跟著換,於是
  // 「850 元」被當成任何類型的門檻存下去——質押比 ≥850% 永不觸發、
  // RSI ≥850 永不觸發、PE ≤850 幾乎天天觸發。
  String valueFieldText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField).first).controller!.text;

  group('切換類型時目標值要跟著類型走', () {
    late _RecordingAlertNotifier alerts;

    Future<void> openDialog(
      WidgetTester tester, {
      double? close = 850,
      PriceAlertEntry? existingAlert,
    }) async {
      widenViewport(tester);
      alerts = _RecordingAlertNotifier();
      await tester.pumpWidget(
        buildProviderTestApp(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showCreatePriceAlertDialog(
                context: context,
                symbol: '2330',
                latestPrice: close == null ? null : closeOf(close),
                existingAlert: existingAlert,
              ),
              child: const Text('open'),
            ),
          ),
          overrides: [
            priceAlertProvider.overrideWith(() => alerts),
            notificationProvider.overrideWith(_GrantedNotificationNotifier.new),
          ],
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('🚨 切到不需目標值的類型後儲存,不得把預填現價存成門檻', (tester) async {
      await openDialog(tester);
      expect(valueFieldText(tester), '850.00', reason: '前提:建立模式預填現價');

      await tester.tap(find.text('alert.alertType.highPledgeRatio'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(alerts.created, hasLength(1));
      expect(alerts.created.single.type, AlertType.highPledgeRatio);
      expect(alerts.created.single.target, 0);
    });

    testWidgets('不需目標值的類型不顯示數值欄(只剩備註欄)', (tester) async {
      await openDialog(tester);
      expect(find.byType(TextField), findsNWidgets(2), reason: '前提:數值+備註');

      await tester.tap(find.text('alert.alertType.kdGoldenCross'));
      await tester.pumpAndSettle();

      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('切到有預設值的類型換成該預設,切回價格類型換回現價', (tester) async {
      await openDialog(tester);

      await tester.tap(find.text('alert.alertType.rsiOverbought'));
      await tester.pumpAndSettle();
      expect(valueFieldText(tester), '70');

      await tester.tap(find.text('alert.alertType.peUndervalued'));
      await tester.pumpAndSettle();
      expect(valueFieldText(tester), '10');

      await tester.tap(find.text('alert.alertType.changePct'));
      await tester.pumpAndSettle();
      expect(valueFieldText(tester), '', reason: '漲跌幅沒有合理預設,留空讓使用者填');

      await tester.tap(find.text('alert.alertType.below'));
      await tester.pumpAndSettle();
      expect(valueFieldText(tester), '850.00');
    });

    testWidgets('突破壓力、跌破支撐不填價位，存 0', (tester) async {
      await openDialog(tester);

      await tester.tap(find.text('alert.alertType.breakSupport'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget, reason: '只剩備註');

      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(alerts.created.single, (
        type: AlertType.breakSupport,
        target: 0.0,
      ));
    });

    testWidgets('有條件才判斷的類型，選了就寫出條件；其他的沒有', (tester) async {
      await openDialog(tester);
      for (final (type, hint) in [
        (AlertType.week52High, 'alert.hint.week52'),
        (AlertType.week52Low, 'alert.hint.week52'),
        (AlertType.breakResistance, 'alert.hint.resistance'),
        (AlertType.breakSupport, 'alert.hint.support'),
        (AlertType.crossAboveMa, 'alert.hint.maCross'),
        (AlertType.crossBelowMa, 'alert.hint.maCross'),
        (AlertType.kdGoldenCross, null),
      ]) {
        final chip = find.text('alert.alertType.${type.name}');
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(
          [
            for (final key in [
              'alert.hint.week52',
              'alert.hint.resistance',
              'alert.hint.support',
              'alert.hint.maCross',
            ])
              if (find.text(key).evaluate().isNotEmpty) key,
          ],
          [?hint],
          reason: type.name,
        );
      }
    });

    /// 寫在對話框裡的才算：對話框後面的提示在手機上會被蓋住
    Finder inDialog(String text) => find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(text),
    );

    for (final type in [AlertType.crossAboveMa, AlertType.crossBelowMa]) {
      testWidgets('${type.name} 的天數要是算得出來的整數：其他的不存，寫出範圍', (tester) async {
        await openDialog(tester);
        await tester.tap(find.text('alert.alertType.${type.name}'));
        await tester.pumpAndSettle();

        for (final text in ['1', '20.5', '241']) {
          await tester.enterText(find.byType(TextField).first, text);
          await tester.pump();
          expect(
            inDialog('alert.maDaysOutOfRange'),
            findsNothing,
            reason: '改了內容就收起來',
          );
          await tester.tap(find.byType(FilledButton));
          await tester.pumpAndSettle();
          expect(
            inDialog('alert.maDaysOutOfRange'),
            findsOneWidget,
            reason: text,
          );
          expect(alerts.created, isEmpty, reason: text);
        }

        await tester.enterText(find.byType(TextField).first, '240');
        await tester.tap(find.byType(FilledButton));
        await tester.pumpAndSettle();
        expect(alerts.created.single.target, 240);
      });
    }

    testWidgets('沒填、填 0：寫在欄位下方；換類型就收起來', (tester) async {
      await openDialog(tester);
      for (final (text, message) in [
        ('', 'alert.emptyValue'),
        ('0', 'alert.mustBePositive'),
      ]) {
        await tester.enterText(find.byType(TextField).first, text);
        await tester.tap(find.byType(FilledButton));
        await tester.pumpAndSettle();
        expect(inDialog(message), findsOneWidget);
      }
      await tester.tap(find.text('alert.alertType.changePct'));
      await tester.pumpAndSettle();
      expect(inDialog('alert.mustBePositive'), findsNothing);

      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(inDialog('alert.emptyValue'), findsOneWidget);
      await tester.tap(find.text('alert.alertType.volumeAbove'));
      await tester.pumpAndSettle();
      expect(inDialog('alert.emptyValue'), findsNothing, reason: '兩種都是空白');
      expect(alerts.created, isEmpty);
    });

    testWidgets('畫面矮、欄位捲在外面時，按下去捲到寫著錯誤的欄位', (tester) async {
      await openDialog(tester);
      tester.view.physicalSize = const Size(420, 560);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('alert.alertType.changePct'));
      await tester.tap(find.text('alert.alertType.changePct'));
      await tester.pumpAndSettle();
      final button = find.byType(FilledButton);
      double fieldBottom() =>
          tester.getBottomLeft(find.byType(TextField).first).dy;
      expect(fieldBottom(), greaterThan(tester.getTopLeft(button).dy));

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(inDialog('alert.emptyValue'), findsOneWidget);
      expect(fieldBottom(), lessThan(tester.getTopLeft(button).dy));
    });

    testWidgets('畫面矮、往下捲過頭時，按下去捲回寫著錯誤的欄位', (tester) async {
      await openDialog(tester);
      tester.view.physicalSize = const Size(420, 360);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '');
      // 打字時輸入框會把自己捲回來：等它停了再往下捲
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.textContaining('alert.lastClosePrice'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField).first.hitTestable(), findsNothing);

      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(inDialog('alert.emptyValue').hitTestable(), findsOneWidget);
    });

    for (final (name, message, existing) in [
      ('新增', 'alert.createFailed', null),
      (
        '編輯',
        'alert.editFailed',
        PriceAlertEntry(
          id: 7,
          symbol: '2330',
          alertType: AlertType.above.value,
          targetValue: 900,
          isActive: true,
          createdAt: DateTime(2026, 10, 5),
        ),
      ),
    ]) {
      testWidgets('$name存不進去：寫在對話框裡並捲到那一句，再按一次就收起來', (tester) async {
        await openDialog(tester, existingAlert: existing);
        tester.view.physicalSize = const Size(420, 560);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpAndSettle();
        alerts.result = Future.value(false);
        await tester.tap(find.byType(FilledButton));
        await tester.pumpAndSettle();
        expect(inDialog(message).hitTestable(), findsOneWidget);

        final saving = Completer<bool>();
        alerts.result = saving.future;
        await tester.tap(find.byType(FilledButton));
        await tester.pump();
        expect(find.text(message), findsNothing);
        saving.complete(true);
        await tester.pumpAndSettle();
        expect(find.byType(CreatePriceAlertDialog), findsNothing);
      });
    }

    testWidgets('存檔途中關掉對話框，後來存不進去也不出錯', (tester) async {
      await openDialog(tester);
      final saving = Completer<bool>();
      alerts.result = saving.future;
      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(CreatePriceAlertDialog), findsNothing);
      saving.complete(false);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('存不進去之後清空再按：只剩「請輸入數值」', (tester) async {
      await openDialog(tester);
      alerts.result = Future.value(false);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '');
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(inDialog('alert.emptyValue'), findsOneWidget);
      expect(find.text('alert.createFailed'), findsNothing);
    });

    testWidgets('切到 RSI 後直接儲存,存的是 RSI 預設而非現價', (tester) async {
      await openDialog(tester);

      await tester.tap(find.text('alert.alertType.rsiOverbought'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(alerts.created.single.type, AlertType.rsiOverbought);
      expect(alerts.created.single.target, 70);
    });

    testWidgets('🚨 編輯模式不可切換類型——editAlert 只存數值,切了也不會生效', (tester) async {
      await openDialog(
        tester,
        close: null,
        existingAlert: PriceAlertEntry(
          id: 7,
          symbol: '2330',
          alertType: AlertParams.typeAbove,
          targetValue: 900,
          isActive: true,
          createdAt: DateTime(2026, 9, 1),
        ),
      );

      final other = tester.widget<ChoiceChip>(
        find.ancestor(
          of: find.text('alert.alertType.rsiOverbought'),
          matching: find.byType(ChoiceChip),
        ),
      );
      expect(other.onSelected, isNull, reason: '非目前類型的 chip 要停用');
    });

    testWidgets('🚨 編輯舊版存了現價的質押提醒,儲存時洗回 0', (tester) async {
      await openDialog(
        tester,
        close: null,
        existingAlert: PriceAlertEntry(
          id: 7,
          symbol: '2330',
          alertType: AlertParams.typeHighPledgeRatio,
          targetValue: 850,
          isActive: true,
          createdAt: DateTime(2026, 9, 1),
        ),
      );

      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(alerts.edited, [0]);
    });
  });

  group('價格參考：跟提醒頁同一個規則，盤中用即時價', () {
    final morning = DateTime(2026, 10, 6, 10, 15);
    LiveQuoteEntry quote(double price) => LiveQuoteEntry(
      symbol: '2330',
      date: DateTime(2026, 10, 6),
      price: price,
      displaySource: LiveDisplaySource.trade,
      previousClose: 850,
      quoteTime: '10:14:50',
      isClosingQuote: false,
    );

    Future<_LiveCenter> open(
      WidgetTester tester, {
      required DailyPriceEntry? latest,
      LiveQuoteEntry? live,
      String? market = 'TWSE',
    }) async {
      widenViewport(tester);
      final center = _LiveCenter(LiveQuoteState(entries: {'2330': ?live}));
      await tester.pumpWidget(
        buildProviderTestApp(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showCreatePriceAlertDialog(
                context: context,
                symbol: '2330',
                latestPrice: latest,
                market: market,
              ),
              child: const Text('open'),
            ),
          ),
          overrides: [appClockProvider.overrideWithValue(_Clock(morning))],
          liveQuoteCenter: () => center,
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return center;
    }

    testWidgets('盤後價是昨天、沒有即時：寫「最近收盤」，不寫「目前價格」', (tester) async {
      await open(tester, latest: closeOf(850));
      expect(find.text('alert.lastClosePrice'), findsOneWidget);
      expect(find.text('alert.currentPrice'), findsNothing);
    });

    testWidgets('盤後價就是今天：寫「目前價格」', (tester) async {
      await open(tester, latest: closeOf(850, date: DateTime(2026, 10, 6)));
      expect(find.text('alert.currentPrice'), findsOneWidget);
      expect(find.text('alert.lastClosePrice'), findsNothing);
    });

    testWidgets('🚨 已有即時價：目前價格與預填都用即時價', (tester) async {
      await open(tester, latest: closeOf(850), live: quote(880));
      expect(find.text('alert.currentPrice'), findsOneWidget);
      expect(valueFieldText(tester), '880.00');
    });

    testWidgets('即時價晚到、欄位還是預填值：預填跟著換', (tester) async {
      final center = await open(tester, latest: closeOf(850));
      expect(valueFieldText(tester), '850.00');

      center.push(quote(880));
      await tester.pumpAndSettle();
      expect(valueFieldText(tester), '880.00');
      expect(find.text('alert.currentPrice'), findsOneWidget);
    });

    testWidgets('沒填就按、即時價才到：欄位填上，「請輸入數值」收起來', (tester) async {
      final center = await open(tester, latest: null);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(find.text('alert.emptyValue'), findsOneWidget);

      center.push(quote(880));
      await tester.pumpAndSettle();
      expect(valueFieldText(tester), '880.00');
      expect(find.text('alert.emptyValue'), findsNothing);
    });

    testWidgets('切換類型再切回價位：用即時價', (tester) async {
      await open(tester, latest: closeOf(850), live: quote(880));
      await tester.tap(find.text('alert.alertType.rsiOverbought'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('alert.alertType.below'));
      await tester.pumpAndSettle();
      expect(valueFieldText(tester), '880.00');
    });

    testWidgets('🚨 報價每輪都換新、價格沒變：不動欄位（游標留在原處）', (tester) async {
      final center = await open(tester, latest: closeOf(850), live: quote(880));
      final controller = tester
          .widget<TextField>(find.byType(TextField).first)
          .controller!;
      expect(controller.text, '880.00');
      controller.selection = const TextSelection.collapsed(offset: 3);

      center.push(quote(880));
      await tester.pumpAndSettle();
      expect(controller.text, '880.00');
      expect(controller.selection, const TextSelection.collapsed(offset: 3));
    });

    testWidgets('即時價晚到、欄位已經改過：不動使用者填的', (tester) async {
      final center = await open(tester, latest: closeOf(850));
      await tester.enterText(find.byType(TextField).first, '900');

      center.push(quote(880));
      await tester.pumpAndSettle();
      expect(valueFieldText(tester), '900');
    });

    testWidgets('🚨 開著時登記這一檔；盤後價不是今天 → 沒有今天正式資料', (tester) async {
      final center = await open(tester, latest: closeOf(850));
      final entries = center.registered.values.expand((e) => e).toList();
      expect(entries.map((r) => (r.symbol, r.market, r.hasOfficialToday)), [
        ('2330', 'TWSE', false),
      ]);

      await tester.tap(find.text('common.cancel'));
      await tester.pumpAndSettle();
      expect(center.registered, isEmpty);
    });

    testWidgets('盤後價就是今天：登記時標明已有今天正式資料', (tester) async {
      final center = await open(
        tester,
        latest: closeOf(850, date: DateTime(2026, 10, 6)),
      );
      final entries = center.registered.values.expand((e) => e).toList();
      expect(entries.map((r) => r.hasOfficialToday), [true]);
    });

    testWidgets('不知道市場別：不登記', (tester) async {
      final center = await open(tester, latest: closeOf(850), market: null);
      expect(center.registered, isEmpty);
    });
  });
}

class _Clock implements AppClock {
  _Clock(this.value);
  final DateTime value;
  @override
  DateTime now() => value;
}

/// 記錄登記、不發請求的報價中心；[push] 模擬下一輪報價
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

  void push(LiveQuoteEntry entry) =>
      state = LiveQuoteState(entries: {...state.entries, entry.symbol: entry});
}

class _RecordingAlertNotifier extends PriceAlertNotifier {
  final created = <({AlertType type, double target})>[];

  /// 存檔的結果；測試要停在「存檔中」時換成還沒完成的
  Future<bool> result = Future.value(true);

  @override
  PriceAlertState build() => const PriceAlertState();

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

  final edited = <double>[];

  @override
  Future<bool> editAlert({
    required int id,
    required double targetValue,
    String? note,
  }) {
    edited.add(targetValue);
    return result;
  }
}

class _GrantedNotificationNotifier extends NotificationNotifier {
  @override
  NotificationState build() => const NotificationState(hasPermission: true);
}
