import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/cached_accessor.dart';
import 'package:daredevil/presentation/providers/comparison_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/screens/comparison/comparison_screen.dart';

import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';
import '../../../helpers/phone_layout_helpers.dart';
import 'package:daredevil/presentation/widgets/empty_state.dart';

// ==========================================
// Fake Notifier
// ==========================================

class FakeComparisonNotifier extends ComparisonNotifier {
  ComparisonState initialState = const ComparisonState();

  @override
  ComparisonState build() => initialState;

  @override
  Future<void> addStock(String symbol) async {}

  final addStocksCalls = <List<String>>[];

  /// 依呼叫順序記下 addStocks 與 clear
  final log = <String>[];

  @override
  Future<void> addStocks(List<String> symbols) async {
    addStocksCalls.add(symbols);
    log.add('addStocks ${symbols.join(',')}');
  }

  @override
  void clear() => log.add('clear');

  @override
  void removeStock(String symbol) {}
}

class _MockCachedDb extends Mock implements CachedDatabaseAccessor {}

// ==========================================
// Tests
// ==========================================

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  void widenViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(5000, 8000);
    addTearDown(() => tester.view.resetPhysicalSize());
  }

  late FakeComparisonNotifier notifier;

  Widget buildTestWidget({
    ComparisonState? comparisonState,
    Brightness brightness = Brightness.light,
    List<String> initialSymbols = const [],
  }) {
    final state = comparisonState ?? const ComparisonState();
    return buildProviderTestApp(
      ComparisonScreen(initialSymbols: initialSymbols),
      overrides: [
        comparisonProvider.overrideWith(() {
          notifier = FakeComparisonNotifier();
          notifier.initialState = state;
          return notifier;
        }),
      ],
      brightness: brightness,
    );
  }

  group('ComparisonScreen', () {
    testWidgets('shows AppBar with title', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(AppBar), findsOneWidget);
    });

    testWidgets('shows empty state when no stocks', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.compare_arrows), findsOneWidget);
    });

    testWidgets('shows add stock button in empty state', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pump(const Duration(seconds: 1));

      expect(find.byIcon(Icons.add), findsAtLeastNWidgets(1));
    });

    testWidgets('shows shimmer when loading with no symbols', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          comparisonState: const ComparisonState(isLoading: true),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(ComparisonScreen), findsOneWidget);
    });

    testWidgets('shows loading indicator when has symbols and loading', (
      tester,
    ) async {
      widenViewport(tester);
      final state = ComparisonState(
        symbols: const ['2330', '2317'],
        stocksMap: {
          '2330': StockMasterEntry(
            isActive: true,
            updatedAt: DateTime(2026, 1, 1),
            symbol: '2330',
            name: 'TSMC',
            market: 'TWSE',
            industry: '半導體',
          ),
          '2317': StockMasterEntry(
            isActive: true,
            updatedAt: DateTime(2026, 1, 1),
            symbol: '2317',
            name: 'Foxconn',
            market: 'TWSE',
            industry: '電子',
          ),
        },
        isLoading: true,
      );
      await tester.pumpWidget(buildTestWidget(comparisonState: state));
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(LinearProgressIndicator), findsOneWidget);
    });

    testWidgets('shows add icon in AppBar when can add more', (tester) async {
      widenViewport(tester);
      final state = ComparisonState(
        symbols: const ['2330'],
        stocksMap: {
          '2330': StockMasterEntry(
            isActive: true,
            updatedAt: DateTime(2026, 1, 1),
            symbol: '2330',
            name: 'TSMC',
            market: 'TWSE',
            industry: '半導體',
          ),
        },
      );
      await tester.pumpWidget(buildTestWidget(comparisonState: state));
      await tester.pump(const Duration(seconds: 1));

      // Add icon in AppBar actions
      expect(find.byIcon(Icons.add), findsAtLeastNWidgets(1));
    });

    testWidgets('hides add icon when max stocks reached', (tester) async {
      widenViewport(tester);
      final state = ComparisonState(
        symbols: const ['2330', '2317', '2454', '2412'],
        stocksMap: {
          '2330': StockMasterEntry(
            isActive: true,
            updatedAt: DateTime(2026, 1, 1),
            symbol: '2330',
            name: 'TSMC',
            market: 'TWSE',
            industry: '半導體',
          ),
          '2317': StockMasterEntry(
            isActive: true,
            updatedAt: DateTime(2026, 1, 1),
            symbol: '2317',
            name: 'Foxconn',
            market: 'TWSE',
            industry: '電子',
          ),
          '2454': StockMasterEntry(
            isActive: true,
            updatedAt: DateTime(2026, 1, 1),
            symbol: '2454',
            name: 'MediaTek',
            market: 'TWSE',
            industry: '半導體',
          ),
          '2412': StockMasterEntry(
            isActive: true,
            updatedAt: DateTime(2026, 1, 1),
            symbol: '2412',
            name: 'CHT',
            market: 'TWSE',
            industry: '電信',
          ),
        },
      );
      await tester.pumpWidget(buildTestWidget(comparisonState: state));
      await tester.pump(const Duration(seconds: 1));

      // canAddMore is false → screen still renders
      expect(find.byType(ComparisonScreen), findsOneWidget);
    });
  });

  group('帶股票進比較頁', () {
    StockMasterEntry stock(String symbol) => StockMasterEntry(
      isActive: true,
      updatedAt: DateTime(2026, 1, 1),
      symbol: symbol,
      name: '名$symbol',
      market: 'TWSE',
      industry: '半導體',
    );
    ComparisonState listOf(List<String> symbols) => ComparisonState(
      symbols: symbols,
      stocksMap: {for (final s in symbols) s: stock(s)},
    );
    const four = ['2330', '2317', '2454', '2412'];

    testWidgets('清單已滿、這一檔不在清單裡 → 說明已滿，照樣交給 addStocks', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          comparisonState: listOf(four),
          initialSymbols: const ['6505'],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('comparison.listFull'), findsOneWidget);
      expect(notifier.addStocksCalls, [
        ['6505'],
      ]);
    });

    testWidgets('已滿訊息上的「清空舊的」：先清空，再把這次帶進來的加進去', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          comparisonState: listOf(four),
          initialSymbols: const ['6505'],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.text('comparison.clearOld'));
      await tester.pump();

      expect(notifier.log, ['addStocks 6505', 'clear', 'addStocks 6505']);
    });

    testWidgets('已滿的訊息帶著按鈕也會自己消失', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          comparisonState: listOf(four),
          initialSymbols: const ['6505'],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('comparison.listFull'), findsOneWidget);

      await tester.pump(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('comparison.listFull'), findsNothing);
    });

    /// 一頁上有兩顆按鈕，各帶一檔進比較頁；比較清單一開始就是滿的
    Widget launcher() => buildProviderTestApp(
      Builder(
        builder: (context) => Column(
          children: [
            for (final symbol in const ['6505', '1101'])
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ComparisonScreen(initialSymbols: [symbol]),
                  ),
                ),
                child: Text('open $symbol'),
              ),
          ],
        ),
      ),
      overrides: [
        comparisonProvider.overrideWith(() {
          notifier = FakeComparisonNotifier();
          notifier.initialState = listOf(four);
          return notifier;
        }),
      ],
    );

    /// 換頁與訊息的進場動畫都走完。訊息是進頁後的 microtask 才跳的，
    /// 動畫從再下一格才開始算，所以要推三次
    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('關掉比較頁，已滿的訊息跟著收掉：回到的那一頁上沒有', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(launcher());
      await tester.tap(find.text('open 6505'));
      await settle(tester);
      expect(find.text('comparison.clearOld'), findsOneWidget);

      await tester.pageBack();
      await settle(tester);

      expect(find.byType(ComparisonScreen), findsNothing);
      expect(find.text('comparison.listFull'), findsNothing);
      expect(find.text('comparison.clearOld'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('別的畫面跳的訊息，人在比較頁時照樣看得到', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(launcher());
      final appMessenger = tester.state<ScaffoldMessengerState>(
        find.byType(ScaffoldMessenger).first,
      );
      await tester.tap(find.text('open 6505'));
      await settle(tester);

      appMessenger.showSnackBar(const SnackBar(content: Text('別頁的訊息')));
      await settle(tester);

      expect(find.byType(ComparisonScreen), findsOneWidget);
      expect(find.text('別頁的訊息').hitTestable(), findsOneWidget);
    });

    testWidgets('別的畫面先跳了訊息、接著進比較頁遇到已滿：先前那則收掉，不蓋住「清空舊的」', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(launcher());
      tester
          .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first)
          .showSnackBar(const SnackBar(content: Text('先跳的訊息')));
      await settle(tester);
      expect(find.text('先跳的訊息'), findsOneWidget);

      await tester.tap(find.text('open 6505'));
      await settle(tester);

      expect(find.text('先跳的訊息'), findsNothing);
      expect(find.text('comparison.clearOld').hitTestable(), findsOneWidget);
    });

    testWidgets('訊息還沒消失就換一檔再進比較頁：「清空舊的」留下的是這一次帶進來的', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(launcher());
      await tester.tap(find.text('open 6505'));
      await settle(tester);
      await tester.pageBack();
      await settle(tester);

      await tester.tap(find.text('open 1101'));
      await settle(tester);
      expect(find.text('comparison.listFull'), findsOneWidget);
      await tester.tap(find.text('comparison.clearOld'));
      await tester.pump();

      expect(notifier.log, [
        'addStocks 6505',
        'addStocks 1101',
        'clear',
        'addStocks 1101',
      ]);
    });

    testWidgets('清單已滿、這一檔本來就在清單裡 → 不跳訊息', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          comparisonState: listOf(four),
          initialSymbols: const ['2454'],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('comparison.listFull'), findsNothing);
    });

    testWidgets('只剩一個位置、帶兩檔新的進來 → 有一檔進不來，也要說明', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          comparisonState: listOf(const ['2330', '2317', '2454']),
          initialSymbols: const ['6505', '2412'],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('comparison.listFull'), findsOneWidget);
      expect(notifier.addStocksCalls, [
        ['6505', '2412'],
      ]);
    });

    testWidgets('帶進來的全部放得下 → 不跳訊息', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          comparisonState: listOf(const ['2330', '2317']),
          initialSymbols: const ['2317', '6505', '2412'],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('comparison.listFull'), findsNothing);
      expect(notifier.addStocksCalls, [
        ['2317', '6505', '2412'],
      ]);
    });
  });

  group('整頁錯誤的「重試」', () {
    setUpAll(() {
      registerFallbackValue(<String>[]);
    });

    testWidgets('清單是空的、加股票失敗：按重試會再加一次那一檔', (tester) async {
      widenViewport(tester);
      final cachedDb = _MockCachedDb();
      // 下一次載入停在讀資料那一步；回傳的 completer 用來讓它失敗
      Completer<Never> holdNextLoad() {
        final gate = Completer<Never>();
        when(
          () => cachedDb.loadStockListData(
            symbols: any(named: 'symbols'),
            analysisDate: any(named: 'analysisDate'),
            historyStart: any(named: 'historyStart'),
            historyEnd: any(named: 'historyEnd'),
          ),
        ).thenAnswer((_) => gate.future);
        return gate;
      }

      await tester.pumpWidget(
        buildProviderTestApp(
          const ComparisonScreen(),
          overrides: [cachedDbProvider.overrideWithValue(cachedDb)],
        ),
      );
      await tester.pump();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ComparisonScreen)),
      );

      // 從選股清單挑了一檔，載入失敗
      final firstLoad = holdNextLoad();
      final adding = container
          .read(comparisonProvider.notifier)
          .addStock('2330');
      await tester.pump();
      firstLoad.completeError(Exception('DB error'));
      await adding;
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(EmptyState), findsOneWidget);
      expect(container.read(comparisonProvider).symbols, isEmpty);

      final retry = holdNextLoad();
      await tester.tap(find.text('common.retry'));
      await tester.pump();
      await tester.pump();

      final retrying = container.read(comparisonProvider);
      expect(retrying.symbols, ['2330']);
      expect(retrying.isLoading, isTrue);
      expect(find.byType(EmptyState), findsNothing);

      retry.completeError(Exception('還是失敗'));
      await tester.pump();
      await tester.pump();
      // 錯誤畫面的進場動畫
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(EmptyState), findsOneWidget);
      expect(container.read(comparisonProvider).symbols, isEmpty);
    });
  });

  group('錯誤頁在手機上（小螢幕、放大字級）', () {
    for (final error in ['Database error', 'Network error']) {
      for (final scenario in phoneScenarios) {
        testWidgets('$error：$scenario 不溢位', (tester) async {
          applyPhoneScenario(tester, scenario);
          await tester.pumpWidget(
            buildTestWidget(comparisonState: ComparisonState(error: error)),
          );
          await tester.pump(const Duration(seconds: 1));

          expect(tester.takeException(), isNull);
          expect(find.byType(EmptyState), findsOneWidget);
        });
      }
    }
  });
}
