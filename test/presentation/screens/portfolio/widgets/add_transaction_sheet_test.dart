import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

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
  final List<Map<String, Object?>> updateCalls = [];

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
    });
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

  testWidgets('編輯模式送出：帶原交易的 id 與股票', (tester) async {
    widenViewport(tester);
    final tx = createTestPortfolioTransaction(
      id: 7,
      symbol: '2330',
      txType: 'SELL',
      date: DateTime(2026, 12, 5),
      quantity: 50,
      price: 520,
    );
    // 送出成功會 pop，所以把表單推在另一頁之上
    await tester.pumpWidget(
      buildProviderTestApp(
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      Scaffold(body: AddTransactionSheet(existingTx: tx)),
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

    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(notifier.updateCalls, hasLength(1));
    expect(notifier.updateCalls.single['txId'], 7);
    expect(notifier.updateCalls.single['symbol'], '2330');
    expect(find.byType(AddTransactionSheet), findsNothing);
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
}
