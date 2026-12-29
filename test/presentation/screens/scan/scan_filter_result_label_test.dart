import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/providers/scan_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/screens/scan/scan_screen.dart';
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
      if (observationCount > 0)
        ScanStockItem(symbol: '1101', score: 9, market: 'TWSE'),
    ],
    observationCount: observationCount,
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
