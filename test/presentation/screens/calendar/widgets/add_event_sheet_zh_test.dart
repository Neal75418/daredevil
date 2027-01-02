// 行事曆「新增事件」面板的錯誤要看得到。用 hitTestable 判斷：寫在頁面底部的
// 提示條會被面板蓋住，find.text 照樣找得到。真實 zh-TW 翻譯會寫入全域、污染
// 同檔其他測試，故獨立成檔
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/stock_repository.dart';
import 'package:daredevil/presentation/providers/event_calendar_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/screens/calendar/widgets/add_event_sheet.dart';
import 'package:daredevil/presentation/widgets/app_bottom_sheet.dart';

import '../../../../helpers/provider_test_helpers.dart';
import '../../../../helpers/widget_test_helpers.dart';

class _MockStockRepository extends Mock implements StockRepository {}

class _Calendar extends EventCalendarNotifier {
  final saved = <String>[];

  /// 每次存進去的關聯股票
  final symbols = <String?>[];

  /// 存檔時要等的事；拋錯的話就是存檔失敗
  Future<void> Function() onSave = () async {};

  @override
  EventCalendarState build() => EventCalendarState();

  @override
  Future<void> addEvent({
    String? symbol,
    required DateTime eventDate,
    required String title,
    String? description,
  }) async {
    await onSave();
    saved.add('新增 $title');
    symbols.add(symbol);
  }

  @override
  Future<void> updateEvent({
    required int id,
    String? symbol,
    required DateTime eventDate,
    required String title,
    String? description,
  }) async {
    await onSave();
    saved.add('更新 $title');
    symbols.add(symbol);
  }
}

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  /// 資料庫錯誤在畫面上寫的那句
  const saveFailed = '發生未預期的錯誤，請稍後再試';
  late _Calendar calendar;
  late _MockStockRepository stocks;

  final sheet = find.byType(BottomSheet);
  final titleField = find.widgetWithText(TextField, '事件標題');
  final stockField = find.widgetWithText(TextField, '關聯股票（選填）');
  final okButton = find.descendant(
    of: sheet,
    matching: find.byType(FilledButton),
  );
  Finder visible(String text) => find.text(text).hitTestable();

  Future<void> openSheet(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    StockEventEntry? existing,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    calendar = _Calendar();
    stocks = _MockStockRepository();
    when(() => stocks.searchStocks(any())).thenAnswer(
      (inv) async => [
        for (final (symbol, name) in [('2330', '台積電'), ('2317', '鴻海')])
          if (symbol.contains(inv.positionalArguments[0] as String))
            StockMasterEntry(
              symbol: symbol,
              name: name,
              market: 'TWSE',
              isActive: true,
              updatedAt: DateTime(2027),
            ),
      ],
    );
    await tester.pumpWidget(
      buildProviderTestApp(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppBottomSheet(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              builder: (_) => AddEventSheet(
                initialDate: DateTime(2027, 1, 4),
                existingEvent: existing,
              ),
            ),
            child: const Text('開面板'),
          ),
        ),
        overrides: [
          eventCalendarProvider.overrideWith(() => calendar),
          stockRepositoryProvider.overrideWithValue(stocks),
        ],
        zhTranslations: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('開面板'));
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
  }

  Future<void> submit(WidgetTester tester, String title) async {
    await tester.enterText(titleField, title);
    // 打字會把畫面捲回這一欄，先等它捲完再找按鈕
    await tester.pumpAndSettle();
    await tester.ensureVisible(okButton);
    await tester.pumpAndSettle();
    await tester.tap(okButton);
    await tester.pumpAndSettle();
  }

  /// 在「關聯股票」打字，等到搜尋跑完
  Future<void> typeStock(WidgetTester tester, String text) async {
    await tester.enterText(stockField, text);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester, String stock) async {
    await tester.tap(find.widgetWithText(ListTile, stock));
    await tester.pumpAndSettle();
  }

  for (final title in ['', '  ']) {
    testWidgets('標題填「$title」：欄位下方寫「請輸入事件標題」，改了就收起來', (tester) async {
      await openSheet(tester);
      await submit(tester, title);
      expect(visible('請輸入事件標題'), findsOneWidget);
      expect(
        find.descendant(of: titleField, matching: find.text('請輸入事件標題')),
        findsOneWidget,
      );
      expect(calendar.saved, isEmpty);

      await tester.enterText(titleField, '法說會');
      await tester.pumpAndSettle();
      expect(find.text('請輸入事件標題'), findsNothing);
      await tester.tap(okButton);
      await tester.pumpAndSettle();
      expect(calendar.saved, ['新增 法說會']);
      expect(sheet, findsNothing);
      expect(visible('事件已新增'), findsOneWidget);
    });
  }

  testWidgets('矮的手機開著鍵盤：按鈕在最下面，按下去捲回標題欄的錯誤', (tester) async {
    await openSheet(tester, size: const Size(375, 560));
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pumpAndSettle();
    await submit(tester, '');
    expect(visible('請輸入事件標題'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  final existing = StockEventEntry(
    id: 7,
    symbol: '2330',
    eventDate: DateTime(2027, 1, 4),
    eventType: 'CUSTOM',
    title: '法說會',
    isAutoGenerated: false,
    createdAt: DateTime(2027),
  );
  for (final (name, event, done) in [
    ('新增', null, '事件已新增'),
    ('更新', existing, '事件已更新'),
  ]) {
    testWidgets('$name失敗寫在面板裡，再按一次就收起來', (tester) async {
      await openSheet(tester, existing: event);
      calendar.onSave = () async => throw const DatabaseException('寫不進去');
      await submit(tester, '法說會');
      final error = find.descendant(of: sheet, matching: find.text(saveFailed));
      expect(error.hitTestable(), findsOneWidget);
      expect(calendar.saved, isEmpty);

      final saving = Completer<void>();
      calendar.onSave = () => saving.future;
      await tester.tap(okButton);
      await tester.pump();
      expect(find.text(saveFailed), findsNothing);
      saving.complete();
      await tester.pumpAndSettle();
      expect(calendar.saved, ['$name 法說會']);
      expect(sheet, findsNothing);
      expect(visible(done), findsOneWidget);
    });
  }

  testWidgets('存檔途中關掉面板，後來存不進去也不出錯', (tester) async {
    await openSheet(tester);
    final saving = Completer<void>();
    calendar.onSave = () => saving.future;
    await submit(tester, '法說會');
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    saving.completeError(const DatabaseException('寫不進去'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('存檔途中再按一次：只存一筆', (tester) async {
    await openSheet(tester);
    final saving = Completer<void>();
    calendar.onSave = () => saving.future;
    await submit(tester, '法說會');
    await tester.tap(okButton);
    await tester.pump();
    saving.complete();
    await tester.pumpAndSettle();
    expect(calendar.saved, ['新增 法說會']);
    expect(sheet, findsNothing);
  });

  testWidgets('存檔途中點日期：不開日期選擇器，存完照樣關掉面板', (tester) async {
    await openSheet(tester);
    await tester.tap(find.text('2027/01/04'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget, reason: '平常點得開');
    await tester.tap(
      find.descendant(
        of: find.byType(DatePickerDialog),
        matching: find.text('取消'),
      ),
    );
    await tester.pumpAndSettle();

    final saving = Completer<void>();
    calendar.onSave = () => saving.future;
    await submit(tester, '法說會');
    await tester.ensureVisible(find.text('2027/01/04'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2027/01/04'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsNothing);
    saving.complete();
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(calendar.saved, ['新增 法說會']);
  });

  testWidgets('存檔失敗之後清掉標題再按：只剩「請輸入事件標題」', (tester) async {
    await openSheet(tester);
    calendar.onSave = () async => throw const DatabaseException('寫不進去');
    await submit(tester, '法說會');
    await submit(tester, '');
    expect(visible('請輸入事件標題'), findsOneWidget);
    expect(find.text(saveFailed), findsNothing);
  });

  for (final (name, event) in [('新增', null), ('更新', existing)]) {
    testWidgets('$name存好了、行事曆沒重讀成功：關掉面板並說明，不留著讓人再按', (tester) async {
      await openSheet(tester, existing: event);
      calendar.onSave = () async =>
          throw const SavedButStaleException('calendar.savedButStale');
      await submit(tester, '法說會');
      expect(sheet, findsNothing);
      expect(visible('事件已儲存，但畫面沒有更新，請到行事曆按「重試」'), findsOneWidget);
      expect(find.textContaining('事件已新增'), findsNothing);
      expect(find.textContaining('事件已更新'), findsNothing);
    });
  }

  testWidgets('存完時面板正在關閉：只關面板，不多關底下那一頁', (tester) async {
    await openSheet(tester);
    final saving = Completer<void>();
    calendar.onSave = () => saving.future;
    await submit(tester, '法說會');
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(sheet, findsOneWidget, reason: '關閉動畫還沒跑完');
    saving.complete();
    await tester.pumpAndSettle();
    expect(calendar.saved, ['新增 法說會']);
    expect(sheet, findsNothing);
    expect(find.text('開面板'), findsOneWidget);
  });

  group('關聯股票', () {
    const notPicked = '還沒選股票：請從清單點選，或把這欄清空';

    Finder inStockField(String text) =>
        find.descendant(of: stockField, matching: find.text(text));

    testWidgets('打了代號、沒從清單點選：欄位下方寫原因、不存，點了才存', (tester) async {
      await openSheet(tester);
      await typeStock(tester, '2330');
      await submit(tester, '法說會');
      expect(inStockField(notPicked).hitTestable(), findsOneWidget);
      expect(calendar.saved, isEmpty);
      expect(sheet, findsOneWidget);

      await pick(tester, '2330 台積電');
      expect(find.text(notPicked), findsNothing);
      await submit(tester, '法說會');
      expect(calendar.symbols, ['2330']);
      expect(sheet, findsNothing);
    });

    testWidgets('擋下之後點選、又按叉：輸入欄是乾淨的，不留著上次的錯誤', (tester) async {
      await openSheet(tester);
      await typeStock(tester, '2330');
      await submit(tester, '法說會');
      await pick(tester, '2330 台積電');
      await tester.tap(find.byIcon(Icons.clear));
      await tester.pumpAndSettle();
      expect(stockField, findsOneWidget);
      expect(find.text(notPicked), findsNothing);
    });

    testWidgets('擋下之後改字就收起來；清空就存成沒有股票', (tester) async {
      await openSheet(tester);
      await typeStock(tester, '2330');
      await submit(tester, '法說會');
      expect(visible(notPicked), findsOneWidget);

      await tester.enterText(stockField, '233');
      await tester.pump();
      expect(find.text(notPicked), findsNothing);

      await tester.enterText(stockField, '');
      await submit(tester, '法說會');
      expect(calendar.symbols, [null]);
      expect(sheet, findsNothing);
    });

    testWidgets('只打了空白：當成沒填，照存', (tester) async {
      await openSheet(tester);
      await typeStock(tester, '  ');
      await submit(tester, '法說會');
      expect(calendar.symbols, [null]);
    });

    testWidgets('選好之後字不能改；按叉才能換一檔，存的是後來選的', (tester) async {
      await openSheet(tester);
      await typeStock(tester, '2330');
      await pick(tester, '2330 台積電');
      expect(visible('2330 台積電'), findsOneWidget);
      expect(stockField, findsNothing);

      await tester.tap(find.byIcon(Icons.clear));
      await tester.pumpAndSettle();
      expect(find.text('2330 台積電'), findsNothing);
      await typeStock(tester, '2317');
      await pick(tester, '2317 鴻海');
      await submit(tester, '法說會');
      expect(calendar.symbols, ['2317']);
    });

    testWidgets('編輯：原本的股票留著；按叉再存就是沒有股票', (tester) async {
      await openSheet(tester, existing: existing);
      expect(visible('2330'), findsOneWidget);
      await submit(tester, '法說會');
      expect(calendar.symbols, ['2330']);

      await tester.tap(find.text('開面板'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.clear));
      await tester.pumpAndSettle();
      await submit(tester, '法說會');
      expect(calendar.symbols, ['2330', null]);
    });

    testWidgets('搜尋失敗：欄位下方寫原因、上次的清單收掉，改字重搜就好', (tester) async {
      await openSheet(tester);
      await typeStock(tester, '23');
      expect(find.byType(ListTile), findsNWidgets(2));

      when(
        () => stocks.searchStocks('233'),
      ).thenAnswer((_) async => throw const DatabaseException('讀不到'));
      await typeStock(tester, '233');
      expect(inStockField(saveFailed).hitTestable(), findsOneWidget);
      expect(find.byType(ListTile), findsNothing);

      await tester.enterText(stockField, '2330');
      await tester.pump();
      expect(find.text(saveFailed), findsNothing);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, '2330 台積電'), findsOneWidget);
    });

    testWidgets('改字之後，前一次的搜尋才失敗：不寫', (tester) async {
      await openSheet(tester);
      final slow = Completer<List<StockMasterEntry>>();
      when(() => stocks.searchStocks('23')).thenAnswer((_) => slow.future);
      await typeStock(tester, '23');
      await typeStock(tester, '2330');
      expect(find.byType(ListTile), findsOneWidget);

      slow.completeError(const DatabaseException('讀不到'));
      await tester.pumpAndSettle();
      expect(find.text(saveFailed), findsNothing);
      expect(find.byType(ListTile), findsOneWidget);
    });

    testWidgets('標題與股票都有問題：兩個都寫，先捲到標題', (tester) async {
      await openSheet(tester, size: const Size(375, 560));
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pumpAndSettle();
      await typeStock(tester, '2330');
      await submit(tester, '');
      expect(visible('請輸入事件標題'), findsOneWidget);
      expect(find.text(notPicked), findsOneWidget);
      expect(calendar.saved, isEmpty);
    });

    testWidgets('手機橫放開著鍵盤：按下去捲回股票欄的錯誤', (tester) async {
      // 夠矮，標題與股票兩欄不會同時看得到
      await openSheet(tester, size: const Size(568, 320));
      tester.view.viewInsets = const FakeViewPadding(bottom: 162);
      await tester.pumpAndSettle();
      await typeStock(tester, '2330');
      await submit(tester, '法說會');
      expect(visible(notPicked), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
