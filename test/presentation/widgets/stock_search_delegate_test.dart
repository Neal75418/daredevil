import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/stock_repository.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/widgets/stock_search_delegate.dart';

import '../../helpers/contrast_helpers.dart';
import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

class _MockStockRepository extends Mock implements StockRepository {}

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  for (final brightness in Brightness.values) {
    testWidgets('搜尋頁的按鈕、提示與結果看得清楚（${brightness.name}）', (tester) async {
      final repo = _MockStockRepository();
      when(() => repo.searchStocks('2330')).thenAnswer(
        (_) async => [
          StockMasterEntry(
            symbol: '2330',
            name: '台積電',
            market: 'TWSE',
            industry: '半導體業',
            isActive: true,
            updatedAt: DateTime(2026, 9, 18),
          ),
        ],
      );
      await tester.pumpWidget(
        buildProviderTestApp(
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
          overrides: [stockRepositoryProvider.overrideWithValue(repo)],
          brightness: brightness,
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.arrow_back), findsOneWidget);
      expect(find.text('stockSearch.hint'), findsOneWidget);
      expect(find.text('stockSearch.emptyHint'), findsOneWidget);
      expect(lowContrastNeutrals(), isEmpty);

      await tester.enterText(find.byType(TextField), '2330');
      await tester.pumpAndSettle(const Duration(milliseconds: 400));

      expect(find.byIcon(Icons.clear), findsOneWidget);
      expect(find.text('2330  台積電'), findsOneWidget);
      expect(lowContrastNeutrals(), isEmpty);
    });
  }
}
