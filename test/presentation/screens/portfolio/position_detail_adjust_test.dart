// 股數調整列與入口要比對實際文字，載入真實英文翻譯；翻譯會留在全域，所以放在
// 獨立檔案（見 buildProviderTestApp 的說明）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/portfolio_transaction_order.dart';
import 'package:daredevil/data/repositories/stock_repository.dart';
import 'package:daredevil/presentation/providers/portfolio_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/screens/portfolio/position_detail_screen.dart';
import 'package:daredevil/presentation/screens/portfolio/widgets/add_transaction_sheet.dart';

import '../../../helpers/portfolio_data_builders.dart';
import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

class MockStockRepository extends Mock implements StockRepository {}

class FakePortfolioNotifier extends PortfolioNotifier {
  final addCalls = <Map<String, Object?>>[];

  /// 設了就在 [addAdjust] 拋出
  Object? addAdjustError;

  @override
  PortfolioState build() => const PortfolioState(
    positions: [
      PortfolioPositionData(
        symbol: '2330',
        quantity: 4000,
        avgCost: 100,
        realizedPnl: 0,
        totalDividendReceived: 0,
        currentPrice: 100,
      ),
    ],
  );

  @override
  Future<void> loadPositions() async {}

  /// 設了就在 [deleteTransaction] 拋出
  Object? deleteError;

  @override
  Future<void> deleteTransaction(int txId, String symbol) async {
    if (deleteError case final error?) throw error;
  }

  @override
  Future<void> addBuy({
    required String symbol,
    required DateTime date,
    required double quantity,
    required double price,
    double? fee,
    String? note,
  }) async {
    addCalls.add({
      'type': 'BUY',
      'symbol': symbol,
      'date': date,
      'quantity': quantity,
      'price': price,
      'fee': fee,
      'note': note,
    });
  }

  @override
  Future<void> addSell({
    required String symbol,
    required DateTime date,
    required double quantity,
    required double price,
    double? fee,
    double? tax,
    String? note,
  }) async {
    addCalls.add({
      'type': 'SELL',
      'symbol': symbol,
      'date': date,
      'quantity': quantity,
      'price': price,
      'fee': fee,
      'tax': tax,
      'note': note,
    });
  }

  @override
  Future<void> addDividend({
    required String symbol,
    required DateTime date,
    required double amount,
    required bool isCash,
    String? note,
  }) async {
    addCalls.add({
      'type': isCash ? 'DIVIDEND_CASH' : 'DIVIDEND_STOCK',
      'symbol': symbol,
      'date': date,
      'quantity': amount,
      'note': note,
    });
  }

  @override
  Future<void> addAdjust({
    required String symbol,
    required DateTime date,
    required int sharesAfter,
    required double refund,
    String? note,
  }) async {
    if (addAdjustError case final error?) throw error;
    addCalls.add({
      'type': 'ADJUST',
      'symbol': symbol,
      'date': date,
      'quantity': sharesAfter,
      'price': refund,
      'note': note,
    });
  }
}

void main() {
  setUpAll(setupTestLocalization);

  late FakePortfolioNotifier notifier;

  setUp(() => notifier = FakePortfolioNotifier());

  PortfolioTransactionEntry adjust({double refund = 0}) =>
      createTestPortfolioTransaction(
        id: 2,
        symbol: '2330',
        txType: 'ADJUST',
        date: DateTime(2026, 11, 2),
        quantity: 4000,
        price: refund,
        fee: 0,
        note: '一拆四',
        createdAt: DateTime(2026, 11, 5),
      );

  final buySameDay = createTestPortfolioTransaction(
    id: 1,
    symbol: '2330',
    date: DateTime(2026, 11, 2, 9, 30),
    createdAt: DateTime(2026, 11, 2),
  );

  /// 明細頁推在持股列表的位置之上，離開頁面後還有一頁可以顯示提示列
  Future<void> openPage(
    WidgetTester tester,
    List<PortfolioTransactionEntry> transactions, {
    Size size = const Size(1200, 1600),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final stockRepo = MockStockRepository();
    when(() => stockRepo.getStock(any())).thenAnswer((_) async => null);
    await tester.pumpWidget(
      buildProviderTestApp(
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PositionDetailScreen(symbol: '2330'),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
        enTranslations: true,
        overrides: [
          stockRepositoryProvider.overrideWithValue(stockRepo),
          portfolioProvider.overrideWith(() => notifier),
          positionTransactionsProvider.overrideWith(
            (ref, symbol) async => sortPortfolioTransactions(transactions),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('「記錄分割／減資」按鈕開出股數調整的表單', (tester) async {
    await openPage(tester, []);
    await tester.tap(find.byKey(const Key('recordAdjustmentButton')));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(AddTransactionSheet),
        matching: find.text('Record Split / Capital Reduction'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('右下角的 + 開出一般的新增表單，帶這一檔', (tester) async {
    await openPage(tester, []);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();

    final sheet = tester.widget<AddTransactionSheet>(
      find.byType(AddTransactionSheet),
    );
    expect(sheet.initialSymbol, '2330');
    expect(sheet.adjustMode, isFalse);
  });

  for (final (type, text) in [
    ('BUY', '1000 @ NT\$500.5'),
    ('SELL', '1000 @ NT\$500.5'),
    ('DIVIDEND_CASH', '+NT\$1,000'),
  ]) {
    testWidgets('$type 列的內容是「$text」', (tester) async {
      await openPage(tester, [
        createTestPortfolioTransaction(
          symbol: '2330',
          txType: type,
          quantity: 1000,
          price: 500.5,
        ),
      ]);

      expect(find.text(text), findsOneWidget);
    });
  }

  testWidgets('股數調整列：類型、調整後股數；沒有退款就不寫', (tester) async {
    await openPage(tester, [adjust()]);

    expect(find.text('Share Adjustment'), findsOneWidget);
    expect(find.text('→ 4000 sh'), findsOneWidget);
  });

  testWidgets('股數調整列：有退款時接在後面', (tester) async {
    await openPage(tester, [adjust(refund: 1000)]);

    expect(find.text('→ 4000 sh · refund NT\$1,000'), findsOneWidget);
  });

  testWidgets('股數調整列用主色，買進列不用', (tester) async {
    await openPage(tester, [buySameDay, adjust()]);

    Color? colorOf(String text) =>
        tester.widget<Text>(find.textContaining(text)).style?.color;
    final primary = Theme.of(
      tester.element(find.byType(PositionDetailScreen)),
    ).colorScheme.primary;
    expect(colorOf('→ 4000 sh'), primary);
    expect(colorOf(' @ '), isNot(primary));
  });

  testWidgets('手機寬度、金額很大：不溢位', (tester) async {
    await openPage(tester, [
      adjust(refund: 1234567890),
    ], size: const Size(360, 900));

    expect(tester.takeException(), isNull);
    expect(find.textContaining('NT\$1,234,567,890'), findsOneWidget);
  });

  testWidgets('點股數調整列：開出同一個模式、帶原本的內容', (tester) async {
    await openPage(tester, [adjust(refund: 1000)]);
    await tester.tap(find.text('Share Adjustment'));
    await tester.pumpAndSettle();

    expect(find.byType(SegmentedButton<TransactionType>), findsNothing);
    expect(find.widgetWithText(TextField, '4000'), findsOneWidget);
    expect(find.widgetWithText(TextField, '1000'), findsOneWidget);
  });

  testWidgets('同一天的股數調整排在買進下方（列表是新到舊）', (tester) async {
    await openPage(tester, [buySameDay, adjust()]);

    expect(
      tester.getTopLeft(find.text('Share Adjustment')).dy,
      greaterThan(tester.getTopLeft(find.text('Buy')).dy),
    );
  });

  group('刪除後復原', () {
    /// 滑掉列表裡唯一的一筆並確認
    Future<void> deleteRow(WidgetTester tester) async {
      // 提示列自己也是 Dismissible，只找列表裡的
      await tester.drag(
        find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Dismissible),
        ),
        const Offset(-800, 0),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await tester.pumpAndSettle();
    }

    Future<void> undo(WidgetTester tester) async {
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
    }

    final date = DateTime(2026, 11, 2);
    final rebuilt = <String, Map<String, Object?>>{
      'BUY': {'quantity': 1000.0, 'price': 500.0, 'fee': 20.0},
      'SELL': {'quantity': 1000.0, 'price': 500.0, 'fee': 20.0, 'tax': 30.0},
      'DIVIDEND_CASH': {'quantity': 1000.0},
      'DIVIDEND_STOCK': {'quantity': 1000.0},
      'ADJUST': {'quantity': 1000, 'price': 500.0},
    };
    for (final MapEntry(key: type, value: fields) in rebuilt.entries) {
      testWidgets('$type：用原本的內容重建', (tester) async {
        await openPage(tester, [
          createTestPortfolioTransaction(
            symbol: '2330',
            txType: type,
            date: date,
            quantity: 1000,
            price: 500,
            fee: 20,
            tax: 30,
            note: '備註',
          ),
        ]);
        await deleteRow(tester);
        await undo(tester);

        expect(notifier.addCalls, [
          {
            'type': type,
            'symbol': '2330',
            'date': date,
            ...fields,
            'note': '備註',
          },
        ]);
      });
    }

    testWidgets('復原的提示列過幾秒自己消失', (tester) async {
      await openPage(tester, [adjust()]);
      await deleteRow(tester);
      expect(find.text('Undo'), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('剛刪掉一筆、下一筆刪除失敗：馬上看到原因，不是還寫著已刪除', (tester) async {
      await openPage(tester, [adjust()]);
      await deleteRow(tester);
      expect(find.text('Transaction deleted'), findsOneWidget);

      notifier.deleteError = const ValidationException(
        'portfolio.adjustWithoutHolding',
      );
      await deleteRow(tester);
      expect(find.text('Transaction deleted'), findsNothing);
      expect(
        find.text('No shares were held before the adjustment date'),
        findsOneWidget,
      );
    });

    testWidgets('離開明細頁才按復原：照樣重建', (tester) async {
      await openPage(tester, [adjust(refund: 1000)]);
      await deleteRow(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(PositionDetailScreen), findsNothing);
      await undo(tester);

      expect(notifier.addCalls, hasLength(1));
    });

    testWidgets('離開明細頁才按復原、重建失敗：顯示原因', (tester) async {
      notifier.addAdjustError = const ValidationException(
        'portfolio.adjustDuplicateDay',
      );
      await openPage(tester, [adjust()]);
      await deleteRow(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await undo(tester);

      expect(
        find.text('This stock already has a share adjustment on this day'),
        findsOneWidget,
      );
    });
  });
}
