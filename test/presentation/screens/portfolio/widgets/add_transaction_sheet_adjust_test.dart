// 股數調整模式要比對提示裡的股數與訊息，載入真實英文翻譯；翻譯會留在全域，
// 所以放在獨立檔案（見 buildProviderTestApp 的說明）。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/stock_repository.dart';
import 'package:daredevil/presentation/providers/portfolio_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/screens/portfolio/widgets/add_transaction_sheet.dart';

import '../../../../helpers/portfolio_data_builders.dart';
import '../../../../helpers/provider_test_helpers.dart';
import '../../../../helpers/widget_test_helpers.dart';

class MockStockRepository extends Mock implements StockRepository {}

/// 記錄表單送出的呼叫，不碰 repository
class FakePortfolioNotifier extends PortfolioNotifier {
  final addAdjustCalls = <Map<String, Object?>>[];
  final updateCalls = <Map<String, Object?>>[];

  /// [latestCloseDate] 的回傳值
  DateTime? latestClose;

  /// 設了就讓 [latestCloseDate] 等它完成
  Completer<void>? latestCloseGate;

  /// 設了就在 [addAdjust] 拋出
  Object? addAdjustError;

  @override
  PortfolioState build() => const PortfolioState();

  @override
  Future<void> loadPositions() async {}

  @override
  Future<DateTime?> latestCloseDate(String symbol) async {
    await latestCloseGate?.future;
    return latestClose;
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
    addAdjustCalls.add({
      'symbol': symbol,
      'date': date,
      'sharesAfter': sharesAfter,
      'refund': refund,
      'note': note,
    });
  }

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
    });
  }
}

void main() {
  setUpAll(setupTestLocalization);

  late MockStockRepository stockRepo;
  late FakePortfolioNotifier notifier;

  setUp(() {
    stockRepo = MockStockRepository();
    when(() => stockRepo.getStock(any())).thenAnswer((_) async => null);
    notifier = FakePortfolioNotifier();
  });

  final buyOct1 = createTestPortfolioTransaction(
    id: 1,
    symbol: '2330',
    date: DateTime(2026, 10, 1),
  );

  PortfolioTransactionEntry adjust({
    double quantity = 4000,
    double refund = 1000,
  }) => createTestPortfolioTransaction(
    id: 2,
    symbol: '2330',
    txType: 'ADJUST',
    date: DateTime(2026, 11, 2),
    quantity: quantity,
    price: refund,
    fee: 0,
  );

  /// 送出成功會 pop，所以把表單推在另一頁之上
  Future<void> openSheet(
    WidgetTester tester, {
    PortfolioTransactionEntry? existingTx,
    List<PortfolioTransactionEntry>? transactions,
    Size size = const Size(800, 1200),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      buildProviderTestApp(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  body: AddTransactionSheet(
                    initialSymbol: '2330',
                    existingTx: existingTx,
                    adjustMode: existingTx == null,
                  ),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
        enTranslations: true,
        overrides: [
          stockRepositoryProvider.overrideWithValue(stockRepo),
          portfolioProvider.overrideWith(() => notifier),
          positionTransactionsProvider.overrideWith(
            (ref, symbol) async => transactions ?? [buyOct1],
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextField, label);

  String textOf(WidgetTester tester, String label) =>
      tester.widget<TextField>(field(label)).controller!.text;

  /// 點日期欄，在目前那個月選 [day] 號
  Future<void> pickDay(WidgetTester tester, int day) async {
    await tester.tap(find.byIcon(Icons.calendar_today));
    await tester.pumpAndSettle();
    Finder inDialog(String text) => find.descendant(
      of: find.byType(DatePickerDialog),
      matching: find.text(text),
    );
    await tester.tap(inDialog('$day'));
    await tester.pumpAndSettle();
    await tester.tap(inDialog('OK'));
    await tester.pumpAndSettle();
  }

  Future<void> submit(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'OK'));
    await tester.pumpAndSettle();
  }

  /// 對話框開在本月、最晚選到今天，只有 1 號每天都選得到
  DateTime firstOfMonth() {
    final now = DeviceTime.now();
    return DateTime(now.year, now.month);
  }

  const sharesLabel = 'Shares after adjustment';
  const refundLabel = 'Capital returned (optional)';

  testWidgets('標題與欄位：沒有類型選擇、股票不能清除、日期不預設今天', (tester) async {
    await openSheet(tester);

    expect(find.text('Record Split / Capital Reduction'), findsOneWidget);
    expect(find.byType(SegmentedButton<TransactionType>), findsNothing);
    // 只剩標題列的關閉鈕
    expect(find.byIcon(Icons.close), findsOneWidget);
    expect(
      find.widgetWithText(
        InputDecorator,
        'Effective date (resumption or new listing)',
      ),
      findsOneWidget,
    );
    expect(find.text('Select a date'), findsOneWidget);
    expect(field(sharesLabel), findsOneWidget);
    expect(field(refundLabel), findsOneWidget);
    expect(field('Note'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(3));
  });

  testWidgets('手機寬度：標題換行，不溢位', (tester) async {
    await openSheet(tester, size: const Size(320, 1200));

    expect(tester.takeException(), isNull);
    expect(find.text('Record Split / Capital Reduction'), findsOneWidget);
  });

  testWidgets('打開日期對話框直接按 OK：沒有選到日期', (tester) async {
    await openSheet(tester);
    await tester.tap(find.byIcon(Icons.calendar_today));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(DatePickerDialog),
        matching: find.text('OK'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Select a date'), findsOneWidget);
  });

  testWidgets('選了日期才提示那天交易前的股數', (tester) async {
    await openSheet(tester);
    expect(find.textContaining('Held'), findsNothing);

    await pickDay(tester, 1);
    expect(
      find.text("Held 1,000 shares before this day's trades"),
      findsOneWidget,
    );
  });

  testWidgets('沒選日期就送出：提示選生效日，不寫入', (tester) async {
    await openSheet(tester);
    await tester.enterText(field(sharesLabel), '4000');
    await submit(tester);

    expect(find.text('Select the effective date'), findsOneWidget);
    expect(notifier.addAdjustCalls, isEmpty);
  });

  for (final shares in ['', '0']) {
    testWidgets('調整後股數是「$shares」：擋下，不寫入', (tester) async {
      await openSheet(tester);
      await pickDay(tester, 1);
      await tester.enterText(field(sharesLabel), shares);
      await submit(tester);

      expect(
        find.text('Shares after adjustment must be a positive whole number'),
        findsOneWidget,
      );
      expect(notifier.addAdjustCalls, isEmpty);
    });
  }

  testWidgets('退還股款填了但不是數字：擋下，不寫入', (tester) async {
    await openSheet(tester);
    await pickDay(tester, 1);
    await tester.enterText(field(sharesLabel), '4000');
    await tester.enterText(field(refundLabel), '.');
    await submit(tester);

    expect(find.text('Please enter a valid number'), findsOneWidget);
    expect(notifier.addAdjustCalls, isEmpty);
  });

  testWidgets('股數欄只能填整數', (tester) async {
    await openSheet(tester);
    await tester.enterText(field(sharesLabel), '12.5');

    expect(textOf(tester, sharesLabel), '125');
  });

  testWidgets('送出：選的日期、調整後股數、退款留空是 0，完成後關閉', (tester) async {
    await openSheet(tester);
    await pickDay(tester, 1);
    await tester.enterText(field(sharesLabel), '4000');
    await submit(tester);

    expect(notifier.addAdjustCalls, [
      {
        'symbol': '2330',
        'date': firstOfMonth(),
        'sharesAfter': 4000,
        'refund': 0.0,
        'note': null,
      },
    ]);
    expect(find.byType(AddTransactionSheet), findsNothing);
  });

  testWidgets('送出：帶退還股款與備註', (tester) async {
    await openSheet(tester);
    await pickDay(tester, 1);
    await tester.enterText(field(sharesLabel), '900');
    await tester.enterText(field(refundLabel), '1000.5');
    await tester.enterText(field('Note'), '減資');
    await submit(tester);

    expect(notifier.addAdjustCalls.single['refund'], 1000.5);
    expect(notifier.addAdjustCalls.single['note'], '減資');
  });

  group('選的日期還沒有收盤', () {
    const message =
        'No closing price for this date yet. Record it after trading '
        'resumes and prices update';

    testWidgets('最新收盤早於選的日期：擋下，訊息沒有被表單蓋住，改完可以再送', (tester) async {
      notifier.latestClose = firstOfMonth().subtract(const Duration(days: 1));
      await openSheet(tester);
      await pickDay(tester, 1);
      await tester.enterText(field(sharesLabel), '4000');
      await submit(tester);

      expect(find.text(message).hitTestable(), findsOneWidget);
      expect(notifier.addAdjustCalls, isEmpty);

      notifier.latestClose = firstOfMonth();
      await submit(tester);
      expect(notifier.addAdjustCalls, hasLength(1));
    });

    testWidgets('最新收盤就是選的日期：放行', (tester) async {
      notifier.latestClose = firstOfMonth();
      await openSheet(tester);
      await pickDay(tester, 1);
      await tester.enterText(field(sharesLabel), '4000');
      await submit(tester);

      expect(notifier.addAdjustCalls, hasLength(1));
    });

    testWidgets('原本的日期帶時刻：同一天有收盤就放行', (tester) async {
      notifier.latestClose = DateTime(2026, 11, 2);
      await openSheet(
        tester,
        existingTx: createTestPortfolioTransaction(
          id: 2,
          symbol: '2330',
          txType: 'ADJUST',
          date: DateTime(2026, 11, 2, 9, 30),
          quantity: 4000,
          price: 0,
          fee: 0,
        ),
      );
      await submit(tester);

      expect(notifier.updateCalls, hasLength(1));
    });

    testWidgets('擋下後再送出：檢查途中不留著上一次的訊息', (tester) async {
      notifier.latestClose = firstOfMonth().subtract(const Duration(days: 1));
      await openSheet(tester);
      await pickDay(tester, 1);
      await tester.enterText(field(sharesLabel), '4000');
      await submit(tester);
      expect(find.text(message), findsOneWidget);

      notifier.latestCloseGate = Completer<void>();
      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await tester.pump();
      expect(find.text(message), findsNothing);

      notifier.latestCloseGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
    });

    testWidgets('還在讀收盤日期就關掉表單：不寫入，也不記成新增失敗', (tester) async {
      final warnings = <String>[];
      AppLogger.setSentryDelegates(
        breadcrumb: (message, _, _, _) => warnings.add(message),
      );
      addTearDown(AppLogger.setSentryDelegates);
      notifier.latestCloseGate = Completer<void>();
      await openSheet(tester);
      await pickDay(tester, 1);
      await tester.enterText(field(sharesLabel), '4000');
      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.close));
      // 送出中的轉圈一直在動，等不到 pumpAndSettle
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(AddTransactionSheet), findsNothing);

      notifier.latestCloseGate!.complete();
      await tester.pumpAndSettle();
      expect(notifier.addAdjustCalls, isEmpty);
      expect(warnings, isEmpty);
    });

    testWidgets('檢查途中不能改日期', (tester) async {
      notifier.latestCloseGate = Completer<void>();
      await openSheet(tester);
      await pickDay(tester, 1);
      await tester.enterText(field(sharesLabel), '4000');
      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.calendar_today));
      await tester.pump();
      expect(find.byType(DatePickerDialog), findsNothing);

      notifier.latestCloseGate!.complete();
      await tester.pumpAndSettle();
      expect(notifier.addAdjustCalls, hasLength(1));
    });

    testWidgets('讀到收盤日期時表單正在關閉：不寫入，也不多關一頁', (tester) async {
      notifier.latestCloseGate = Completer<void>();
      await openSheet(tester);
      await pickDay(tester, 1);
      await tester.enterText(field(sharesLabel), '4000');
      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      notifier.latestCloseGate!.complete();
      await tester.pumpAndSettle();

      expect(notifier.addAdjustCalls, isEmpty);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('編輯既有的調整也擋', (tester) async {
      notifier.latestClose = DateTime(2026, 10, 30);
      await openSheet(tester, existingTx: adjust());
      await submit(tester);

      expect(find.text(message), findsOneWidget);
      expect(notifier.updateCalls, isEmpty);
    });
  });

  testWidgets('寫入失敗：訊息顯示在表單裡，表單還開著、可以再送', (tester) async {
    notifier.addAdjustError = const ValidationException(
      'portfolio.adjustDuplicateDay',
    );
    await openSheet(tester);
    await pickDay(tester, 1);
    await tester.enterText(field(sharesLabel), '4000');
    await submit(tester);

    const message = 'This stock already has a share adjustment on this day';
    expect(find.text(message).hitTestable(), findsOneWidget);

    notifier.addAdjustError = null;
    await submit(tester);
    expect(notifier.addAdjustCalls, hasLength(1));
    expect(find.byType(AddTransactionSheet), findsNothing);
  });

  group('編輯既有的股數調整', () {
    PortfolioTransactionEntry tx(int id, String type, double quantity) =>
        createTestPortfolioTransaction(
          id: id,
          symbol: '2330',
          txType: type,
          date: DateTime(2026, 10, id),
          quantity: quantity,
        );

    testWidgets('預填整數、不改就送出：股數與退款跟原本相同', (tester) async {
      await openSheet(
        tester,
        existingTx: adjust(),
        transactions: [buyOct1, adjust()],
      );

      expect(find.byType(SegmentedButton<TransactionType>), findsNothing);
      expect(find.text('2026-11-02'), findsOneWidget);
      expect(textOf(tester, sharesLabel), '4000');
      expect(textOf(tester, refundLabel), '1000');

      await submit(tester);
      expect(notifier.updateCalls, [
        {
          'txId': 2,
          'symbol': '2330',
          'date': DateTime(2026, 11, 2),
          'quantity': 4000.0,
          'price': 1000.0,
        },
      ]);
      expect(notifier.addAdjustCalls, isEmpty);
    });

    testWidgets('退款是 0：退款欄留空，送出還是 0', (tester) async {
      await openSheet(tester, existingTx: adjust(refund: 0));
      expect(textOf(tester, refundLabel), isEmpty);

      await submit(tester);
      expect(notifier.updateCalls.single['price'], 0.0);
    });

    testWidgets('改成較晚的日期：提示的股數不含正在編輯的這筆', (tester) async {
      await openSheet(
        tester,
        existingTx: adjust(),
        transactions: [buyOct1, adjust()],
      );
      await pickDay(tester, 16);

      expect(find.text('2026-11-16'), findsOneWidget);
      expect(
        find.text("Held 1,000 shares before this day's trades"),
        findsOneWidget,
      );
    });

    testWidgets('有不足一股的小數：提示到小數第 2 位，浮點殘量不露出來', (tester) async {
      // 10.1 + 10.2 是 20.299999999999997
      await openSheet(
        tester,
        existingTx: adjust(),
        transactions: [tx(3, 'BUY', 10.1), tx(4, 'BUY', 10.2)],
      );
      expect(
        find.text("Held 20.3 shares before this day's trades"),
        findsOneWidget,
      );
    });

    testWidgets('有小數又上千：千分位與小數都在', (tester) async {
      await openSheet(
        tester,
        existingTx: adjust(),
        transactions: [tx(3, 'BUY', 1010.1), tx(4, 'BUY', 10.2)],
      );
      expect(
        find.text("Held 1,020.3 shares before this day's trades"),
        findsOneWidget,
      );
    });

    testWidgets('賣光後的浮點殘量：提示 0 股，不是 -0', (tester) async {
      await openSheet(
        tester,
        existingTx: adjust(),
        transactions: [
          tx(3, 'BUY', 10.1),
          tx(4, 'BUY', 10.2),
          tx(5, 'SELL', 20.3),
        ],
      );
      expect(
        find.text("Held 0 shares before this day's trades"),
        findsOneWidget,
      );
    });
  });
}
