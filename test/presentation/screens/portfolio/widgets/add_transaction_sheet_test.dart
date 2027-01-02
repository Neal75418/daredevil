import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/data/repositories/stock_repository.dart';
import 'package:daredevil/presentation/providers/portfolio_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/screens/portfolio/widgets/add_transaction_sheet.dart';
import 'package:daredevil/presentation/widgets/app_bottom_sheet.dart';

import '../../../../helpers/portfolio_data_builders.dart';
import '../../../../helpers/provider_test_helpers.dart';
import '../../../../helpers/widget_test_helpers.dart';

class MockStockRepository extends Mock implements StockRepository {}

/// 記錄表單送出的呼叫，不碰 repository
class FakePortfolioNotifier extends PortfolioNotifier {
  final List<Map<String, Object?>> updateCalls = [];
  final List<Map<String, Object?>> addCalls = [];

  /// 設了就讓 [addBuy] 等它完成
  Completer<void>? addBuyGate;

  /// 設了就在 [addBuy] 拋出
  Object? addBuyError;

  /// 設了就讓 [updateTransaction] 等它完成
  Completer<void>? updateGate;

  /// 只有股數調整會比對收盤日期；這裡固定回很舊的日期，買賣、股利不能被它擋下
  @override
  Future<DateTime?> latestCloseDate(String symbol) async => DateTime(2020);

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
    await addBuyGate?.future;
    if (addBuyError case final error?) throw error;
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
      'amount': amount,
      'note': note,
    });
  }

  @override
  PortfolioState build() => const PortfolioState();

  @override
  Future<void> loadPositions() async {}

  @override
  Future<void> updateTransaction({
    required int txId,
    required String symbol,
    required DateTime date,
    required double quantity,
    required double price,
    double? fee,
    double? tax,
    String? note,
  }) async {
    updateCalls.add({
      'txId': txId,
      'symbol': symbol,
      'date': date,
      'quantity': quantity,
      'price': price,
      'fee': fee,
      'tax': tax,
      'note': note,
    });
    await updateGate?.future;
  }
}

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  late MockStockRepository stockRepo;
  late FakePortfolioNotifier notifier;

  setUp(() {
    stockRepo = MockStockRepository();
    when(() => stockRepo.getStock(any())).thenAnswer((_) async => null);
    notifier = FakePortfolioNotifier();
  });

  void widenViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(5000, 4000);
    addTearDown(() => tester.view.resetPhysicalSize());
  }

  Widget buildSheet(AddTransactionSheet sheet) => buildProviderTestApp(
    Scaffold(body: sheet),
    overrides: [
      stockRepositoryProvider.overrideWithValue(stockRepo),
      portfolioProvider.overrideWith(() => notifier),
    ],
  );

  /// 送出成功會 pop，所以把表單推在另一頁之上
  Future<void> pushSheet(WidgetTester tester, AddTransactionSheet sheet) async {
    widenViewport(tester);
    await tester.pumpWidget(
      buildProviderTestApp(
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => Scaffold(body: sheet)),
              ),
              child: const Text('open'),
            ),
          ),
        ),
        overrides: [
          stockRepositoryProvider.overrideWithValue(stockRepo),
          portfolioProvider.overrideWith(() => notifier),
        ],
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  SegmentedButton<TransactionType> typeSelector(WidgetTester tester) =>
      tester.widget<SegmentedButton<TransactionType>>(
        find.byType(SegmentedButton<TransactionType>),
      );

  testWidgets('編輯模式：股票不能清除、類型不能切換', (tester) async {
    widenViewport(tester);
    final tx = createTestPortfolioTransaction(
      id: 7,
      symbol: '2330',
      txType: 'BUY',
      date: DateTime(2026, 12, 1),
    );
    await tester.pumpWidget(buildSheet(AddTransactionSheet(existingTx: tx)));
    await tester.pump();

    // 只剩標題列的關閉鈕
    expect(find.byIcon(Icons.close), findsOneWidget);
    expect(typeSelector(tester).onSelectionChanged, isNull);
  });

  testWidgets('編輯模式不改就送出：每個欄位都跟原交易相同，提示已更新', (tester) async {
    final tx = createTestPortfolioTransaction(
      id: 7,
      symbol: '2330',
      txType: 'SELL',
      date: DateTime(2026, 12, 5),
      quantity: 50,
      price: 520,
      fee: 20,
      tax: 78,
      note: '備註',
    );
    await pushSheet(tester, AddTransactionSheet(existingTx: tx));

    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(notifier.updateCalls, [
      {
        'txId': 7,
        'symbol': '2330',
        'date': DateTime(2026, 12, 5),
        'quantity': 50.0,
        'price': 520.0,
        'fee': 20.0,
        'tax': 78.0,
        'note': '備註',
      },
    ]);
    expect(find.byType(AddTransactionSheet), findsNothing);
    expect(find.text('portfolio.transactionUpdated'), findsOneWidget);
  });

  group('編輯模式的「刪除這筆交易」', () {
    /// 把表單推上去，回傳關掉時交回來的結果
    Future<List<TransactionSheetResult?>> pushForResult(
      WidgetTester tester,
      AddTransactionSheet sheet,
    ) async {
      widenViewport(tester);
      final results = <TransactionSheetResult?>[];
      await tester.pumpWidget(
        buildProviderTestApp(
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => results.add(
                  await Navigator.of(context).push(
                    MaterialPageRoute<TransactionSheetResult>(
                      builder: (_) => Scaffold(body: sheet),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
          overrides: [
            stockRepositoryProvider.overrideWithValue(stockRepo),
            portfolioProvider.overrideWith(() => notifier),
          ],
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return results;
    }

    final tx = createTestPortfolioTransaction(
      id: 7,
      symbol: '2330',
      date: DateTime(2026, 12, 1),
    );

    testWidgets('按了就關掉表單、交回「要刪除」，表單自己不刪也不存', (tester) async {
      final results = await pushForResult(
        tester,
        AddTransactionSheet(existingTx: tx),
      );

      await tester.tap(find.text('portfolio.deleteThisTransaction'));
      await tester.pumpAndSettle();

      expect(find.byType(AddTransactionSheet), findsNothing);
      expect(results, [TransactionSheetResult.delete]);
      expect(notifier.updateCalls, isEmpty);
    });

    testWidgets('按取消：交回的不是「要刪除」', (tester) async {
      final results = await pushForResult(
        tester,
        AddTransactionSheet(existingTx: tx),
      );

      await tester.tap(find.byType(OutlinedButton));
      await tester.pumpAndSettle();

      expect(results, [null]);
    });

    testWidgets('儲存還沒做完時按不動：表單留著，等存好自己關', (tester) async {
      notifier.updateGate = Completer<void>();
      final results = await pushForResult(
        tester,
        AddTransactionSheet(existingTx: tx),
      );

      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      await tester.tap(find.text('portfolio.deleteThisTransaction'));
      await tester.pump();

      expect(find.byType(AddTransactionSheet), findsOneWidget);
      expect(results, isEmpty);

      notifier.updateGate!.complete();
      await tester.pumpAndSettle();

      expect(results, [null]);
      expect(notifier.updateCalls, hasLength(1));
    });

    testWidgets('編輯股數調整也有', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildSheet(
          AddTransactionSheet(
            existingTx: createTestPortfolioTransaction(
              id: 9,
              symbol: '2330',
              txType: 'ADJUST',
              date: DateTime(2026, 12, 1),
              quantity: 4000,
              price: 0,
              fee: 0,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('portfolio.deleteThisTransaction'), findsOneWidget);
    });

    testWidgets('新增交易、新增股數調整時沒有', (tester) async {
      widenViewport(tester);
      for (final sheet in const [
        AddTransactionSheet(initialSymbol: '2330'),
        AddTransactionSheet(initialSymbol: '2330', adjustMode: true),
      ]) {
        await tester.pumpWidget(buildSheet(sheet));
        await tester.pump();

        expect(find.text('portfolio.deleteThisTransaction'), findsNothing);
      }
    });
  });

  group('編輯模式預填的數字', () {
    List<String> fields(WidgetTester tester) => [
      for (final field in tester.widgetList<EditableText>(
        find.byType(EditableText),
      ))
        field.controller.text,
    ];

    testWidgets('整數不帶「.0」；沒有的手續費、交易稅留空', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildSheet(
          AddTransactionSheet(
            existingTx: createTestPortfolioTransaction(
              id: 7,
              symbol: '2330',
              txType: 'SELL',
              date: DateTime(2026, 12, 1),
              quantity: 1000,
              price: 707,
              fee: 44,
              tax: 0,
            ),
          ),
        ),
      );
      await tester.pump();

      // 數量、價格、手續費、交易稅、備註
      expect(fields(tester), ['1000', '707', '44', '', '']);
    });

    testWidgets('手續費、交易稅是整數時也不帶「.0」', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildSheet(
          AddTransactionSheet(
            existingTx: createTestPortfolioTransaction(
              id: 7,
              symbol: '2330',
              txType: 'SELL',
              date: DateTime(2026, 12, 1),
              quantity: 1000,
              price: 707,
              fee: 1007,
              tax: 2121,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(fields(tester), ['1000', '707', '1007', '2121', '']);
    });

    testWidgets('有小數的照原樣', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildSheet(
          AddTransactionSheet(
            existingTx: createTestPortfolioTransaction(
              id: 7,
              symbol: '2330',
              txType: 'SELL',
              date: DateTime(2026, 12, 1),
              quantity: 0.5,
              price: 171.5,
              fee: 20.25,
              tax: 257.25,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(fields(tester), ['0.5', '171.5', '20.25', '257.25', '']);
    });
  });

  testWidgets('新增模式：股票可以清除、類型可以切換', (tester) async {
    widenViewport(tester);
    await tester.pumpWidget(
      buildSheet(const AddTransactionSheet(initialSymbol: '2330')),
    );
    await tester.pump();

    // 標題列的關閉鈕＋已選股票的清除鈕
    expect(find.byIcon(Icons.close), findsNWidgets(2));
    expect(typeSelector(tester).onSelectionChanged, isNotNull);
  });

  testWidgets('新增模式：類型選擇沒有股數調整', (tester) async {
    widenViewport(tester);
    await tester.pumpWidget(
      buildSheet(const AddTransactionSheet(initialSymbol: '2330')),
    );
    await tester.pump();

    expect(typeSelector(tester).segments.map((s) => s.value), [
      TransactionType.buy,
      TransactionType.sell,
      TransactionType.dividendCash,
      TransactionType.dividendStock,
    ]);
  });

  testWidgets('搜尋股票失敗：錯誤顯示在搜尋欄，重新搜尋或清空就拿掉', (tester) async {
    widenViewport(tester);
    when(
      () => stockRepo.searchStocks('23'),
    ).thenAnswer((_) async => throw const DatabaseException('Failed'));
    when(() => stockRepo.searchStocks('233')).thenAnswer((_) async => []);
    await tester.pumpWidget(buildSheet(const AddTransactionSheet()));

    Future<void> search(String text) async {
      await tester.enterText(find.byType(TextField).first, text);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    }

    String? searchError() => tester
        .widget<TextField>(find.byType(TextField).first)
        .decoration!
        .errorText;

    await search('23');
    expect(searchError(), 'error.unknown');
    await search('233');
    expect(searchError(), isNull);

    await search('23');
    expect(searchError(), 'error.unknown');
    await search('');
    expect(searchError(), isNull);
  });

  testWidgets('欄位沒填就送出：訊息顯示在面板裡，沒有被蓋住', (tester) async {
    widenViewport(tester);
    await tester.pumpWidget(
      buildProviderTestApp(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => const AddTransactionSheet(initialSymbol: '2330'),
            ),
            child: const Text('open'),
          ),
        ),
        overrides: [
          stockRepositoryProvider.overrideWithValue(stockRepo),
          portfolioProvider.overrideWith(() => notifier),
        ],
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(find.text('portfolio.invalidInput').hitTestable(), findsOneWidget);
  });

  group('新增買賣與股利', () {
    const quantityLabel = 'portfolio.txQuantity';
    const priceLabel = 'portfolio.txPrice';
    // 現金股利填金額，股票股利填股數
    const dividendLabels = {
      TransactionType.dividendCash: 'portfolio.dividendIncome',
      TransactionType.dividendStock: quantityLabel,
    };

    /// 對話框開在本月、最晚選到今天，只有 1 號每天都選得到
    DateTime firstOfMonth() {
      final now = DeviceTime.now();
      return DateTime(now.year, now.month);
    }

    Future<void> pickFirstOfMonth(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.calendar_today));
      await tester.pumpAndSettle();
      for (final text in ['1', 'OK']) {
        await tester.tap(
          find.descendant(
            of: find.byType(DatePickerDialog),
            matching: find.text(text),
          ),
        );
        await tester.pumpAndSettle();
      }
    }

    Future<void> submit(
      WidgetTester tester,
      TransactionType type,
      Map<String, String> fields,
    ) async {
      await pushSheet(tester, const AddTransactionSheet(initialSymbol: '2330'));
      await tester.tap(
        find.descendant(
          of: find.byType(SegmentedButton<TransactionType>),
          matching: find.text(type.i18nKey),
        ),
      );
      await tester.pumpAndSettle();
      await pickFirstOfMonth(tester);
      for (final MapEntry(key: label, value: text) in fields.entries) {
        await tester.enterText(find.widgetWithText(TextField, label), text);
      }
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
    }

    const feeAndNote = {'portfolio.txFee': '20', 'portfolio.txNote': '備註'};
    final saved =
        <(TransactionType, Map<String, String>, Map<String, Object?>)>[
          (
            TransactionType.buy,
            {quantityLabel: '1000', priceLabel: '500.5', ...feeAndNote},
            {
              'type': 'BUY',
              'symbol': '2330',
              'quantity': 1000.0,
              'price': 500.5,
              'fee': 20.0,
              'note': '備註',
            },
          ),
          (
            TransactionType.sell,
            {
              quantityLabel: '1000',
              priceLabel: '500.5',
              ...feeAndNote,
              'portfolio.txTax': '30',
            },
            {
              'type': 'SELL',
              'symbol': '2330',
              'quantity': 1000.0,
              'price': 500.5,
              'fee': 20.0,
              'tax': 30.0,
              'note': '備註',
            },
          ),
          for (final MapEntry(key: type, value: label)
              in dividendLabels.entries)
            (
              type,
              {label: '12.5'},
              {
                'type': type.value,
                'symbol': '2330',
                'amount': 12.5,
                'note': null,
              },
            ),
        ];
    for (final (type, fields, expected) in saved) {
      testWidgets('${type.value}：照填的內容寫入後關閉，提示已新增', (tester) async {
        await submit(tester, type, fields);

        expect(notifier.addCalls, [
          {...expected, 'date': firstOfMonth()},
        ]);
        expect(find.byType(AddTransactionSheet), findsNothing);
        expect(find.text('portfolio.transactionAdded'), findsOneWidget);
      });
    }

    final invalid = <(TransactionType, Map<String, String>)>[
      for (final type in [TransactionType.buy, TransactionType.sell]) ...[
        (type, {priceLabel: '500'}),
        (type, {quantityLabel: '0', priceLabel: '500'}),
        (type, {quantityLabel: '1000'}),
        (type, {quantityLabel: '1000', priceLabel: '0'}),
      ],
      for (final MapEntry(key: type, value: label)
          in dividendLabels.entries) ...[
        (type, {}),
        (type, {label: '0'}),
      ],
    ];
    for (final (type, fields) in invalid) {
      testWidgets('${type.value} 只填 $fields：擋下，不寫入', (tester) async {
        await submit(tester, type, fields);

        expect(find.text('portfolio.invalidInput'), findsOneWidget);
        expect(notifier.addCalls, isEmpty);
      });
    }

    testWidgets('沒選股票：提示選股票，不寫入', (tester) async {
      await pushSheet(tester, const AddTransactionSheet());
      await tester.enterText(
        find.widgetWithText(TextField, quantityLabel),
        '1000',
      );
      await tester.enterText(find.widgetWithText(TextField, priceLabel), '500');
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      // 搜尋欄的標籤也是這句，錯誤訊息是第二個
      expect(find.text('portfolio.selectStock'), findsNWidgets(2));
      expect(notifier.addCalls, isEmpty);
    });

    Future<void> fillBuy(WidgetTester tester) async {
      await pushSheet(tester, const AddTransactionSheet(initialSymbol: '2330'));
      await tester.enterText(
        find.widgetWithText(TextField, quantityLabel),
        '1000',
      );
      await tester.enterText(find.widgetWithText(TextField, priceLabel), '500');
    }

    testWidgets('寫入途中再按送出：只寫入一筆', (tester) async {
      notifier.addBuyGate = Completer<void>();
      await fillBuy(tester);
      // 第二下在按鈕重畫成停用之前，第三下在之後
      await tester.tap(find.byType(FilledButton));
      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      await tester.tap(find.byType(FilledButton));
      notifier.addBuyGate!.complete();
      await tester.pumpAndSettle();

      expect(notifier.addCalls, hasLength(1));
    });

    testWidgets('已存好、持股沒更新成功：關掉表單並說明，不留著讓人再按', (tester) async {
      notifier.addBuyError = const SavedButStaleException(
        'portfolio.savedButStale',
      );
      await fillBuy(tester);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(find.byType(AddTransactionSheet), findsNothing);
      expect(find.text('portfolio.savedButStale'), findsOneWidget);
      expect(find.text('portfolio.transactionAdded'), findsNothing);
    });

    testWidgets('寫入完成時表單正在關閉：只關表單，不多關一頁', (tester) async {
      notifier.addBuyGate = Completer<void>();
      await fillBuy(tester);
      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      notifier.addBuyGate!.complete();
      await tester.pumpAndSettle();

      expect(find.byType(AddTransactionSheet), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });
  });
}
