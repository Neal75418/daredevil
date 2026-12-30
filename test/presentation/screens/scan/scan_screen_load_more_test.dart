import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/providers/scan_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/screens/scan/scan_screen.dart';
import 'package:daredevil/presentation/widgets/stock_card.dart';

import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

class _FakeScanNotifier extends ScanNotifier {
  _FakeScanNotifier(this._initial);
  final ScanState _initial;
  int loadMoreCalls = 0;

  /// 載入更多時做的事；沒給就只計次
  ScanState Function(ScanState)? onLoadMore;

  @override
  ScanState build() => _initial;

  @override
  Future<void> loadData() async {}

  @override
  Future<void> loadMore() async {
    loadMoreCalls++;
    if (onLoadMore case final next?) state = next(state);
  }

  void emit(ScanState next) => state = next;
}

class _FakeSettings extends SettingsNotifier {
  @override
  SettingsState build() => const SettingsState();
}

void main() {
  setUpAll(setupTestLocalization);

  late _FakeScanNotifier scan;

  List<ScanStockItem> stocks(int count, {int from = 1000}) => [
    for (var i = 0; i < count; i++)
      ScanStockItem(symbol: '${from + i}', score: 50),
  ];

  ScanState listOf(int count, {int from = 1000, bool hasMore = true}) =>
      ScanState(
        stocks: stocks(count, from: from),
        dataDate: DateTime(2026, 12, 25),
        hasMore: hasMore,
        totalCount: 200,
      );

  Future<void> pumpScan(
    WidgetTester tester,
    ScanState state, {
    required Size size,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      buildProviderTestApp(
        const ScanScreen(),
        overrides: [
          scanProvider.overrideWith(() => scan = _FakeScanNotifier(state)),
          settingsProvider.overrideWith(_FakeSettings.new),
        ],
      ),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> emit(WidgetTester tester, ScanState state) async {
    scan.emit(state);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  ScrollPosition position(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .ancestor(
              of: find.byType(StockCard).first,
              matching: find.byType(Scrollable),
            )
            .last,
      )
      .position;

  for (final (layout, size) in [
    ('單欄', const Size(420, 900)),
    ('格狀', const Size(1200, 700)),
  ]) {
    group(layout, () {
      testWidgets('停在底部時清單換成新的 → 不用再捲，自己讀下一頁', (tester) async {
        await pumpScan(tester, listOf(50), size: size);
        final p = position(tester);
        p.jumpTo(p.maxScrollExtent);
        await tester.pump(const Duration(seconds: 1));
        final before = scan.loadMoreCalls;

        await emit(tester, listOf(50, from: 2000));

        expect(scan.loadMoreCalls, greaterThan(before));
      });

      testWidgets('停在頂端時清單換成新的 → 不讀下一頁', (tester) async {
        await pumpScan(tester, listOf(50), size: size);

        await emit(tester, listOf(50, from: 2000));

        expect(position(tester).pixels, 0);
        expect(scan.loadMoreCalls, 0);
      });

      testWidgets('一頁塞不滿視窗（捲不動）→ 自己讀到塞滿為止', (tester) async {
        await pumpScan(
          tester,
          const ScanState(isLoading: true),
          size: Size(size.width, 2400),
        );
        scan.onLoadMore = (s) => s.copyWith(
          stocks: [
            ...s.stocks,
            ...stocks(10, from: 1000 + s.stocks.length),
          ],
        );

        await emit(tester, listOf(10));
        // 每讀進一頁要再排版一次才知道滿了沒
        for (var i = 0; i < 30; i++) {
          await tester.pump();
        }
        expect(position(tester).maxScrollExtent, greaterThan(300));

        final calls = scan.loadMoreCalls;
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(scan.loadMoreCalls, calls, reason: '塞滿就停');
      });
    });
  }

  testWidgets('一頁塞不滿視窗、載入更多失敗 → 不會自己一直重試', (tester) async {
    await pumpScan(
      tester,
      const ScanState(isLoading: true),
      size: const Size(420, 2400),
    );
    scan.onLoadMore = (s) => s.copyWith(error: '載入失敗');
    await emit(tester, listOf(10));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(find.text('載入失敗'), findsOneWidget);
    expect(scan.loadMoreCalls, 1);
  });

  testWidgets('被別的頁面蓋住時清單換掉 → 先不讀，回到這一頁才接著讀', (tester) async {
    // 用格狀：單欄的清單換掉時高度會重新估算，本來就會捲動一下、觸發讀取
    await pumpScan(tester, listOf(50), size: const Size(1200, 700));
    final p = position(tester);
    p.jumpTo(p.maxScrollExtent);
    await tester.pump(const Duration(seconds: 1));
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).last);
    navigator.push(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => const Scaffold(),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
      ),
    );
    await tester.pump();
    await tester.pump();
    scan.onLoadMore = (s) => s.copyWith(
      stocks: [
        ...s.stocks,
        ...stocks(50, from: 2000 + s.stocks.length),
      ],
    );
    final before = scan.loadMoreCalls;

    scan.emit(listOf(50, from: 2000));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(scan.loadMoreCalls, before);

    navigator.pop();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    final after = scan.loadMoreCalls;
    expect(after, greaterThan(before));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(scan.loadMoreCalls, after, reason: '離開底部就停');
  });

  testWidgets('切換條件（清單先清空）→ 不出錯、不讀下一頁', (tester) async {
    await pumpScan(tester, listOf(50), size: const Size(420, 900));
    final p = position(tester);
    p.jumpTo(p.maxScrollExtent);
    await tester.pump(const Duration(seconds: 1));
    final before = scan.loadMoreCalls;

    await emit(tester, listOf(0).copyWith(isFiltering: true));

    expect(tester.takeException(), isNull);
    expect(scan.loadMoreCalls, before);
  });

  testWidgets('清單換掉的同時離開頁面 → 不出錯', (tester) async {
    await pumpScan(tester, listOf(50), size: const Size(420, 900));
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).last);
    final p = position(tester);
    p.jumpTo(p.maxScrollExtent);

    scan.emit(listOf(50, from: 2000));
    navigator.pushReplacement(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => const SizedBox(),
        transitionDuration: Duration.zero,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(ScanScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
