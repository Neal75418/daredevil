import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/providers/scan_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/screens/scan/scan_screen.dart';
import 'package:daredevil/presentation/widgets/shimmer_loading.dart';
import 'package:daredevil/presentation/widgets/stock_card.dart';

import '../../../helpers/provider_test_helpers.dart';

class _FakeScanNotifier extends ScanNotifier {
  _FakeScanNotifier(this.initialState);
  final ScanState initialState;

  @override
  ScanState build() => initialState;

  @override
  Future<void> loadData() async {}

  @override
  Future<void> loadMore() async {}

  void emit(ScanState next) => state = next;
}

class _FakeSettings extends SettingsNotifier {
  @override
  SettingsState build() => const SettingsState();
}

void main() {
  /// 643 檔可交易、480 檔有訊號；清單上是 [stocks]
  ScanState scanned({
    ScanFilter filter = ScanFilter.all,
    String? industryFilter,
    List<String> stocks = const ['2330', '2317'],
    int? totalCount,
    bool hasMore = false,
    bool isFiltering = false,
    int observationCount = 0,
  }) => ScanState(
    dataDate: DateTime(2026, 12, 25),
    stocks: [
      for (final s in stocks)
        ScanStockItem(symbol: s, score: 85, market: 'TWSE'),
    ],
    filter: filter,
    industryFilter: industryFilter,
    industries: const ['半導體業'],
    hasMore: hasMore,
    isFiltering: isFiltering,
    totalCount: totalCount ?? stocks.length,
    totalAnalyzedCount: 480,
    tradeableUniverseCount: 643,
    observations: [
      for (var i = 0; i < observationCount; i++)
        ScanStockItem(symbol: '${9100 + i}', score: 9, market: 'TWSE'),
    ],
  );

  Future<void> pumpScan(
    WidgetTester tester,
    ScanState state, {
    Size size = const Size(420, 900),
    bool english = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      buildProviderTestApp(
        const ScanScreen(),
        zhTranslations: !english,
        enTranslations: english,
        overrides: [
          scanProvider.overrideWith(() => _FakeScanNotifier(state)),
          settingsProvider.overrideWith(_FakeSettings.new),
        ],
      ),
    );
    // 翻譯載入完才有畫面；卡片的進場動畫再推進到結束
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  group('漏斗文字：篩選後寫出篩出幾檔', () {
    testWidgets('沒有篩選 → 只有可交易與有訊號', (tester) async {
      await pumpScan(tester, scanned(totalCount: 480));

      expect(find.text('643 可交易 → 480 有訊號'), findsOneWidget);
    });

    testWidgets('有訊號篩選 → 多一段篩出幾檔', (tester) async {
      await pumpScan(
        tester,
        scanned(filter: ScanFilter.reversalW2S, totalCount: 2),
      );

      expect(find.text('643 可交易 → 480 有訊號 → 篩出 2'), findsOneWidget);
    });

    testWidgets('只有產業篩選 → 也寫篩出幾檔', (tester) async {
      await pumpScan(tester, scanned(industryFilter: '半導體業', totalCount: 2));

      expect(find.text('643 可交易 → 480 有訊號 → 篩出 2'), findsOneWidget);
    });

    testWidgets('篩出的還沒全部載入 → 再加已載入幾檔', (tester) async {
      await pumpScan(
        tester,
        scanned(filter: ScanFilter.reversalW2S, totalCount: 57, hasMore: true),
      );

      expect(find.text('643 可交易 → 480 有訊號 → 篩出 57 · 已載入 2'), findsOneWidget);
    });

    testWidgets('篩選切換中（清單還是空的、總數還是上一個篩選的）→ 不寫篩出幾檔', (tester) async {
      await pumpScan(
        tester,
        scanned(
          filter: ScanFilter.reversalW2S,
          stocks: const [],
          totalCount: 480,
          isFiltering: true,
        ),
      );

      expect(find.text('643 可交易 → 480 有訊號'), findsOneWidget);
      expect(find.textContaining('篩出'), findsNothing);
    });

    testWidgets('英文', (tester) async {
      await pumpScan(
        tester,
        scanned(filter: ScanFilter.reversalW2S, totalCount: 57, hasMore: true),
        english: true,
      );

      expect(
        find.text('643 tradeable → 480 with signals → 57 match · 2 loaded'),
        findsOneWidget,
      );
    });
  });

  group('選了訊號時，觀察區的說明不寫「訊號未成立」', () {
    const plain = '接近觸發、訊號未成立';
    const bySignal = '有這個訊號、總分未到門檻';
    for (final (what, state, shown, notShown) in [
      ('沒有篩選', scanned(observationCount: 2), plain, bySignal),
      (
        '只選產業',
        scanned(industryFilter: '半導體業', observationCount: 2),
        plain,
        bySignal,
      ),
      (
        '選了訊號',
        scanned(filter: ScanFilter.reversalW2S, observationCount: 2),
        bySignal,
        plain,
      ),
    ]) {
      testWidgets('$what → 「$shown」', (tester) async {
        await pumpScan(tester, state);

        expect(find.text(shown), findsOneWidget);
        expect(find.text(notShown), findsNothing);
      });
    }

    testWidgets('英文', (tester) async {
      await pumpScan(
        tester,
        scanned(filter: ScanFilter.reversalW2S, observationCount: 2),
        english: true,
      );

      expect(
        find.text('has this signal, score below the threshold'),
        findsOneWidget,
      );
    });
  });

  group('只有觀察區有符合的（主清單 0 檔）', () {
    for (final (what, layout, size, filter, industry, title) in [
      (
        '選了訊號',
        '單欄',
        const Size(420, 900),
        ScanFilter.reversalW2S,
        null,
        '「弱轉強」無符合條件的股票',
      ),
      (
        '選了訊號',
        '格狀',
        const Size(1400, 900),
        ScanFilter.reversalW2S,
        null,
        '「弱轉強」無符合條件的股票',
      ),
      ('只選產業', '單欄', const Size(420, 900), ScanFilter.all, '半導體業', '無符合條件的股票'),
    ]) {
      testWidgets('$what、$layout：觀察區照樣在、可以展開；下面才是沒有符合的', (tester) async {
        await pumpScan(
          tester,
          scanned(
            filter: filter,
            industryFilter: industry,
            stocks: const [],
            observationCount: 2,
          ),
          size: size,
        );

        final zone = find.text('觀察區 (2)');
        final empty = find.text(title);
        expect(find.text('有訊號 (0)'), findsOneWidget);
        expect(
          tester.getTopLeft(empty).dy,
          greaterThan(tester.getBottomLeft(find.text('有訊號 (0)')).dy),
        );
        expect(find.byType(StockCard), findsNothing);

        await tester.tap(zone);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));

        expect(find.byType(StockCard), findsNWidgets(2));
        final cards = [
          for (final s in ['9100', '9101']) tester.getTopLeft(find.text(s)),
        ];
        expect(cards[0].dy == cards[1].dy, layout == '格狀');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('觀察區也沒有 → 只有空狀態，沒有觀察區與清單標題', (tester) async {
      await pumpScan(
        tester,
        scanned(filter: ScanFilter.reversalW2S, stocks: const []),
      );

      expect(find.text('「弱轉強」無符合條件的股票'), findsOneWidget);
      expect(find.textContaining('觀察區'), findsNothing);
      expect(find.textContaining('有訊號 ('), findsNothing);
    });
  });

  group('重新載入中、重新載入失敗：畫面上有的卡片留著，不是換成整頁骨架或錯誤', () {
    for (final (which, stocks, observationCount) in [
      ('只有觀察區有', const <String>[], 2),
      ('只有主清單有', const ['2330', '2317'], 0),
    ]) {
      for (final (what, change, inBanner) in [
        ('重新載入中', (ScanState s) => s.copyWith(isLoading: true), findsNothing),
        ('重新載入失敗', (ScanState s) => s.copyWith(error: '讀取失敗'), findsOneWidget),
      ]) {
        testWidgets('$which、$what', (tester) async {
          final before = scanned(
            filter: ScanFilter.reversalW2S,
            stocks: stocks,
            observationCount: observationCount,
          );
          await pumpScan(tester, before);
          if (observationCount > 0) {
            await tester.tap(find.text('觀察區 ($observationCount)'));
            await tester.pump();
          }
          expect(find.byType(StockCard), findsNWidgets(2), reason: '前提');

          final container = ProviderScope.containerOf(
            tester.element(find.byType(ScanScreen)),
          );
          (container.read(scanProvider.notifier) as _FakeScanNotifier).emit(
            change(before),
          );
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));

          expect(find.byType(StockCard), findsNWidgets(2));
          expect(find.byType(StockListShimmer), findsNothing);
          expect(
            find.descendant(
              of: find.byType(MaterialBanner),
              matching: find.text('讀取失敗'),
            ),
            inBanner,
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('清單自己的標題（跟觀察區分開）', () {
    for (final (layout, size) in [
      ('單欄', const Size(420, 900)),
      ('格狀', const Size(1400, 900)),
    ]) {
      testWidgets('$layout：有觀察區 → 清單上方寫「有訊號」與檔數，在觀察區標題下面、第一張卡片上面', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await pumpScan(
          tester,
          scanned(
            filter: ScanFilter.reversalW2S,
            totalCount: 57,
            hasMore: true,
            observationCount: 27,
          ),
          size: size,
        );

        final title = find.text('有訊號 (57)');
        expect(title, findsOneWidget);
        // 報讀時是獨立的一個標題：不跟觀察區那一列併成同一個、沒有點擊動作
        expect(
          tester.getSemantics(title),
          matchesSemantics(label: '有訊號 (57)', isHeader: true),
        );
        expect(
          tester.getTopLeft(title).dy,
          greaterThan(tester.getBottomLeft(find.text('觀察區 (27)')).dy),
        );
        expect(
          tester.getBottomLeft(title).dy,
          lessThanOrEqualTo(tester.getTopLeft(find.byType(StockCard).first).dy),
        );
        semantics.dispose();
      });

      testWidgets('$layout：沒有觀察區 → 不加標題', (tester) async {
        await pumpScan(tester, scanned(totalCount: 480), size: size);

        expect(find.textContaining('觀察區'), findsNothing);
        expect(find.textContaining('有訊號 ('), findsNothing);
      });
    }

    testWidgets('英文', (tester) async {
      await pumpScan(
        tester,
        scanned(totalCount: 480, observationCount: 27),
        english: true,
      );

      expect(find.text('With signals (480)'), findsOneWidget);
    });
  });
}
