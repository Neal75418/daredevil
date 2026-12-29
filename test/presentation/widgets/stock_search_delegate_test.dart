import 'dart:async';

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

  group('按 Enter', () {
    late _MockStockRepository repo;
    late List<String?> opened;

    setUp(() {
      repo = _MockStockRepository();
      opened = [];
    });

    StockMasterEntry stock(String symbol, String name) => StockMasterEntry(
      symbol: symbol,
      name: name,
      market: 'TWSE',
      isActive: true,
      updatedAt: DateTime(2026, 9, 18),
    );

    /// 首頁 → 清單頁 → 搜尋頁：多退一頁時看得出來
    Future<void> openSearch(WidgetTester tester) async {
      await tester.pumpWidget(
        buildProviderTestApp(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    body: Consumer(
                      builder: (context, ref, _) => TextButton(
                        onPressed: () async => opened.add(
                          await showSearch<String?>(
                            context: context,
                            delegate: StockSearchDelegate(ref),
                          ),
                        ),
                        child: const Text('open search'),
                      ),
                    ),
                  ),
                ),
              ),
              child: const Text('open list'),
            ),
          ),
          overrides: [stockRepositoryProvider.overrideWithValue(repo)],
        ),
      );
      await tester.tap(find.text('open list'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('open search'));
      await tester.pumpAndSettle();
    }

    Future<void> typeAndSubmit(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
    }

    testWidgets('🚨 直接打開第一筆，不用等清單出來再點', (tester) async {
      when(
        () => repo.searchStocks('富邦'),
      ).thenAnswer((_) async => [stock('2881', '富邦金'), stock('8454', '富邦媒')]);
      await openSearch(tester);

      await typeAndSubmit(tester, '富邦');
      await tester.pumpAndSettle();

      expect(opened, ['2881']);
      expect(find.text('open search'), findsOneWidget, reason: '回到清單頁');
    });

    testWidgets('沒有符合的：留在搜尋頁說明找不到', (tester) async {
      when(() => repo.searchStocks(any())).thenAnswer((_) async => []);
      await openSearch(tester);

      await typeAndSubmit(tester, '沒有這檔');
      await tester.pumpAndSettle();

      expect(opened, isEmpty);
      expect(find.text('stockSearch.noMatch'), findsOneWidget);
    });

    testWidgets('查詢失敗：留在搜尋頁說明', (tester) async {
      when(
        () => repo.searchStocks(any()),
      ).thenAnswer((_) async => throw StateError('db'));
      await openSearch(tester);

      await typeAndSubmit(tester, '2330');
      await tester.pumpAndSettle();

      expect(opened, isEmpty);
      expect(find.text('stockSearch.error'), findsOneWidget);
    });

    testWidgets('沒打字：留在搜尋頁', (tester) async {
      when(() => repo.searchStocks(any())).thenAnswer((_) async => []);
      await openSearch(tester);

      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(opened, isEmpty);
      expect(find.text('stockSearch.emptyHint'), findsOneWidget);
    });

    testWidgets('🚨 查到之前改了字：不打開舊的那一筆', (tester) async {
      final slow = Completer<List<StockMasterEntry>>();
      when(() => repo.searchStocks('23')).thenAnswer((_) => slow.future);
      when(
        () => repo.searchStocks('2317'),
      ).thenAnswer((_) async => [stock('2317', '鴻海')]);
      await openSearch(tester);

      await typeAndSubmit(tester, '23');
      await tester.enterText(find.byType(TextField), '2317');
      slow.complete([stock('2330', '台積電')]);
      await tester.pumpAndSettle(const Duration(milliseconds: 400));

      expect(opened, isEmpty);
      expect(find.text('2317  鴻海'), findsOneWidget);
    });

    testWidgets('🚨 連按兩次：只打開一次，底下的頁面還在', (tester) async {
      when(
        () => repo.searchStocks('2330'),
      ).thenAnswer((_) async => [stock('2330', '台積電')]);
      await openSearch(tester);

      await tester.enterText(find.byType(TextField), '2330');
      final onSubmitted = tester
          .widget<TextField>(find.byType(TextField))
          .onSubmitted!;
      onSubmitted('2330');
      onSubmitted('2330');
      await tester.pumpAndSettle();

      expect(opened, ['2330']);
      expect(find.text('open search'), findsOneWidget, reason: '清單頁沒被退掉');
    });

    for (final (when_, wait) in [
      ('退場動畫中', const Duration(milliseconds: 50)),
      ('搜尋頁已經不在', const Duration(seconds: 2)),
    ]) {
      testWidgets('🚨 查到之前按了返回（$when_才查到）：不打開，底下的頁面還在', (tester) async {
        final slow = Completer<List<StockMasterEntry>>();
        when(() => repo.searchStocks('2330')).thenAnswer((_) => slow.future);
        await openSearch(tester);

        await typeAndSubmit(tester, '2330');
        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pump();
        await tester.pump(wait);
        slow.complete([stock('2330', '台積電')]);
        await tester.pumpAndSettle();

        expect(opened, [null]);
        expect(find.text('open search'), findsOneWidget, reason: '清單頁沒被退掉');
      });
    }
  });
}
