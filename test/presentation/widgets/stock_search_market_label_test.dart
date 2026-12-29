import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/stock_repository.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';
import 'package:daredevil/presentation/screens/comparison/widgets/stock_picker_sheet.dart';
import 'package:daredevil/presentation/widgets/stock_search_delegate.dart';

import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

class _MockStockRepository extends Mock implements StockRepository {}

class _EmptyWatchlist extends WatchlistNotifier {
  @override
  WatchlistState build() => WatchlistState();
}

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  StockMasterEntry stock(String symbol, String name, String market) =>
      StockMasterEntry(
        symbol: symbol,
        name: name,
        market: market,
        isActive: true,
        updatedAt: DateTime(2026, 9, 18),
      );

  Future<void> search(WidgetTester tester, Widget screen) async {
    final repo = _MockStockRepository();
    when(() => repo.searchStocks('台')).thenAnswer(
      (_) async => [
        stock('2330', '台積電', MarketCode.twse),
        stock('3402', '漢科', MarketCode.tpex),
      ],
    );
    await tester.pumpWidget(
      buildProviderTestApp(
        screen,
        overrides: [
          stockRepositoryProvider.overrideWithValue(repo),
          watchlistProvider.overrideWith(_EmptyWatchlist.new),
        ],
        zhTranslations: true,
      ),
    );
    await tester.pumpAndSettle();
    if (find.text('open').evaluate().isNotEmpty) {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.byType(TextField), '台');
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
  }

  for (final (name, screen) in [
    (
      '比較頁選股',
      const Scaffold(body: StockPickerSheet(existingSymbols: [])) as Widget,
    ),
    (
      '股票搜尋',
      Scaffold(
        body: Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () => showSearch<String?>(
              context: context,
              delegate: StockSearchDelegate(ref),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ]) {
    testWidgets('$name：結果的市場寫「上市」「上櫃」，不寫代碼', (tester) async {
      await search(tester, screen);

      expect(find.text('上市'), findsOneWidget);
      expect(find.text('上櫃'), findsOneWidget);
    });
  }
}
