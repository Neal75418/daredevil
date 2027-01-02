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
  final restored = <PortfolioTransactionEntry>[];

  /// 設了就在 [restoreTransaction] 拋出
  Object? restoreError;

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
  Future<void> restoreTransaction(PortfolioTransactionEntry tx) async {
    if (restoreError case final error?) throw error;
    restored.add(tx);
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
    ('BUY', '1,000 @ NT\$23.45'),
    ('SELL', '1,000 @ NT\$23.45'),
    ('DIVIDEND_CASH', '+NT\$1,000'),
    ('DIVIDEND_STOCK', '+1,000 shares'),
  ]) {
    testWidgets('$type 列的內容是「$text」', (tester) async {
      await openPage(tester, [
        createTestPortfolioTransaction(
          symbol: '2330',
          txType: type,
          quantity: 1000,
          price: 23.45,
        ),
      ]);

      expect(find.text(text), findsOneWidget);
    });
  }

  testWidgets('持股數那格：千分位加單位', (tester) async {
    await openPage(tester, []);

    expect(find.text('4,000 shares'), findsOneWidget);
  });

  testWidgets('股數調整列：類型、調整後股數；沒有退款就不寫', (tester) async {
    await openPage(tester, [adjust()]);

    expect(find.text('Share Adjustment'), findsOneWidget);
    expect(find.text('→ 4,000 sh'), findsOneWidget);
  });

  testWidgets('股數調整列：有退款時接在後面', (tester) async {
    await openPage(tester, [adjust(refund: 1000)]);

    expect(find.text('→ 4,000 sh · refund NT\$1,000'), findsOneWidget);
  });

  testWidgets('股數調整列用主色，買進列不用', (tester) async {
    await openPage(tester, [buySameDay, adjust()]);

    Color? colorOf(String text) =>
        tester.widget<Text>(find.textContaining(text)).style?.color;
    final primary = Theme.of(
      tester.element(find.byType(PositionDetailScreen)),
    ).colorScheme.primary;
    expect(colorOf('→ 4,000 sh'), primary);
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

    testWidgets('把刪掉的那一筆原樣交回去', (tester) async {
      await openPage(tester, [buySameDay]);
      await deleteRow(tester);
      await undo(tester);

      expect(notifier.restored, [buySameDay]);
    });

    testWidgets('已刪除、持股沒更新成功：說明已儲存，仍可復原', (tester) async {
      notifier.deleteError = const SavedButStaleException(
        'portfolio.savedButStale',
      );
      await openPage(tester, [adjust()]);
      await deleteRow(tester);

      expect(find.textContaining('Saved, but'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
    });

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

    testWidgets('離開明細頁才按復原：照樣復原', (tester) async {
      await openPage(tester, [adjust(refund: 1000)]);
      await deleteRow(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(PositionDetailScreen), findsNothing);
      await undo(tester);

      expect(notifier.restored, hasLength(1));
    });

    testWidgets('離開明細頁才按復原、復原失敗：顯示原因', (tester) async {
      notifier.restoreError = const ValidationException(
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
