// 持倉明細頁的兩個動作：從編輯視窗刪除交易、到個股頁。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/app_routes.dart';
import 'package:daredevil/data/repositories/stock_repository.dart';
import 'package:daredevil/presentation/providers/portfolio_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/stock_browsing_context_provider.dart';
import 'package:daredevil/presentation/screens/portfolio/position_detail_screen.dart';
import 'package:daredevil/presentation/screens/portfolio/widgets/add_transaction_sheet.dart';

import '../../../helpers/portfolio_data_builders.dart';
import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

class _MockStockRepository extends Mock implements StockRepository {}

PortfolioPositionData _position(String symbol) => PortfolioPositionData(
  symbol: symbol,
  quantity: 1000,
  avgCost: 100,
  realizedPnl: 0,
  totalDividendReceived: 0,
  currentPrice: 100,
);

class _FakePortfolio extends PortfolioNotifier {
  final deleted = <(int, String)>[];

  @override
  PortfolioState build() => PortfolioState(
    positions: [_position('2317'), _position('2330'), _position('2454')],
  );

  @override
  Future<void> loadPositions() async {}

  @override
  Future<void> deleteTransaction(int txId, String symbol) async =>
      deleted.add((txId, symbol));
}

void main() {
  setUpAll(setupTestLocalization);

  late _FakePortfolio notifier;
  late GoRouter router;

  final buy = createTestPortfolioTransaction(
    id: 7,
    symbol: '2330',
    date: DateTime(2026, 11, 2),
  );

  /// 明細頁放在可以開個股頁的 router 裡，回傳讀瀏覽脈絡用的 container
  Future<ProviderContainer> openPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    notifier = _FakePortfolio();
    final stockRepo = _MockStockRepository();
    when(() => stockRepo.getStock(any())).thenAnswer((_) async => null);
    router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const PositionDetailScreen(symbol: '2330'),
        ),
        GoRoute(
          path: AppRoutes.stockDetailTemplate,
          builder: (_, state) =>
              Text('detail ${state.pathParameters['symbol']}'),
        ),
      ],
    );
    await tester.pumpWidget(
      buildProviderTestApp(
        const SizedBox(),
        router: router,
        overrides: [
          stockRepositoryProvider.overrideWithValue(stockRepo),
          portfolioProvider.overrideWith(() => notifier),
          positionTransactionsProvider.overrideWith(
            (ref, symbol) async => [buy],
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(
      tester.element(find.byType(PositionDetailScreen)),
    );
  }

  group('從編輯視窗刪除交易', () {
    Future<void> openEditSheet(WidgetTester tester) async {
      await openPage(tester);
      await tester.tap(find.text('portfolio.txBuy'));
      await tester.pumpAndSettle();
      expect(find.byType(AddTransactionSheet), findsOneWidget);
    }

    testWidgets('按「刪除這筆交易」：視窗關掉、先問一次，確定後才刪', (tester) async {
      await openEditSheet(tester);

      await tester.tap(find.text('portfolio.deleteThisTransaction'));
      await tester.pumpAndSettle();

      expect(find.byType(AddTransactionSheet), findsNothing);
      expect(find.text('portfolio.deleteConfirm'), findsOneWidget);
      expect(notifier.deleted, isEmpty, reason: '還沒按確定');

      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await tester.pumpAndSettle();

      expect(notifier.deleted, [(7, '2330')]);
      expect(find.text('portfolio.transactionDeleted'), findsOneWidget);
    });

    testWidgets('問的時候按取消：不刪', (tester) async {
      await openEditSheet(tester);
      await tester.tap(find.text('portfolio.deleteThisTransaction'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(notifier.deleted, isEmpty);
      expect(find.text('portfolio.transactionDeleted'), findsNothing);
    });

    testWidgets('按右上的關閉離開編輯視窗：不會跳出刪除確認', (tester) async {
      await openEditSheet(tester);

      await tester.tap(
        find.descendant(
          of: find.byType(AddTransactionSheet),
          matching: find.byIcon(Icons.close),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AddTransactionSheet), findsNothing);
      expect(find.text('portfolio.deleteConfirm'), findsNothing);
    });
  });

  group('到個股頁', () {
    testWidgets('右上的「個股頁」：開這一檔的個股頁，上一檔、下一檔照持股清單的順序', (tester) async {
      final container = await openPage(tester);

      await tester.tap(find.byTooltip('portfolio.viewStockPage'));
      await tester.pumpAndSettle();

      expect(router.state.matchedLocation, '/stock/2330');
      expect(container.read(stockBrowsingContextProvider), [
        '2317',
        '2330',
        '2454',
      ]);
    });
  });
}
