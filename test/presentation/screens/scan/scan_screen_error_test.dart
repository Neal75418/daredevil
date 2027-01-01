import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/providers/scan_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';
import 'package:daredevil/presentation/screens/scan/scan_screen.dart';
import 'package:daredevil/presentation/widgets/empty_state.dart';
import 'package:daredevil/presentation/widgets/shimmer_loading.dart';
import 'package:daredevil/presentation/widgets/stock_card.dart';

import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

/// 讀取換成假的；按星號走真的 [ScanNotifier.toggleWatchlist]
class _FakeScanNotifier extends ScanNotifier {
  _FakeScanNotifier(this._initial);
  final ScanState _initial;
  int loadMoreCalls = 0;

  @override
  ScanState build() => _initial;

  @override
  Future<void> loadData() async {}

  /// 一律失敗，跟真的一樣先轉圈、過一會兒才失敗
  @override
  Future<void> loadMore() async {
    if (state.isLoadingMore) return;
    loadMoreCalls++;
    state = state.copyWith(isLoadingMore: true);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    state = state.copyWith(isLoadingMore: false, error: '載入失敗');
  }

  void emit(ScanState next) => state = next;
}

/// 初始狀態是真的，只是還沒開始載入
class _NotLoadedYet extends ScanNotifier {
  @override
  Future<void> loadData() async {}
}

class _FakeWatchlist extends WatchlistNotifier {
  Completer<void>? held;
  Exception? throws;

  @override
  WatchlistState build() => WatchlistState();

  @override
  Future<void> loadData() async {}

  @override
  Future<bool> addStock(String symbol) async {
    await held?.future;
    if (throws case final e?) throw e;
    return false;
  }
}

class _FakeSettings extends SettingsNotifier {
  @override
  SettingsState build() => const SettingsState();
}

const _addFailed = 'watchlist.addFailed';
const _layouts = [('單欄', Size(420, 900)), ('格狀', Size(1200, 700))];

void main() {
  setUpAll(setupTestLocalization);

  late _FakeScanNotifier scan;
  late _FakeWatchlist watchlist;

  ScanState listOf(int count) => ScanState(
    stocks: [
      for (var i = 0; i < count; i++)
        ScanStockItem(symbol: '${1000 + i}', score: 50),
    ],
    dataDate: DateTime(2026, 12, 25),
    totalCount: 200,
  );

  Future<void> pumpScan(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    watchlist = _FakeWatchlist();
    await tester.pumpWidget(
      buildProviderTestApp(
        const ScanScreen(),
        overrides: [
          scanProvider.overrideWith(() => scan = _FakeScanNotifier(listOf(50))),
          settingsProvider.overrideWith(_FakeSettings.new),
          watchlistProvider.overrideWith(() => watchlist),
        ],
      ),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  ScrollableState list(WidgetTester tester) => tester.state<ScrollableState>(
    find
        .ancestor(
          of: find.byType(StockCard).first,
          matching: find.byType(Scrollable),
        )
        .last,
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('第一格就是骨架，不是「尚未有資料」', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      buildProviderTestApp(
        const ScanScreen(),
        overrides: [
          scanProvider.overrideWith(_NotLoadedYet.new),
          settingsProvider.overrideWith(_FakeSettings.new),
          watchlistProvider.overrideWith(_FakeWatchlist.new),
        ],
      ),
    );

    expect(find.byType(EmptyState), findsNothing);
    expect(find.byType(StockListShimmer), findsOneWidget);
  });

  for (final (layout, size) in _layouts) {
    group(layout, () {
      testWidgets('捲到一半時錯誤列出現、關掉 → 清單都留在原位', (tester) async {
        await pumpScan(tester, size);
        final before = list(tester);
        before.position.jumpTo(700);
        await settle(tester);

        scan.emit(scan.state.copyWith(error: '載入失敗'));
        await settle(tester);
        expect(find.text('載入失敗'), findsOneWidget);
        expect(list(tester), same(before));
        expect(list(tester).position.pixels, 700);

        await tester.tap(find.text('common.dismiss'));
        await settle(tester);
        expect(find.text('載入失敗'), findsNothing);
        expect(list(tester), same(before));
        expect(list(tester).position.pixels, 700);
      });

      testWidgets('快到底時載入更多失敗 → 留在原位；停著或關掉錯誤列都不會自己再讀', (tester) async {
        await pumpScan(tester, size);
        final before = list(tester);
        // 不貼著底：單欄的高度是估算的，貼著底會彈回一點、又算一次捲動
        final pixels = before.position.maxScrollExtent - 100;
        before.position.jumpTo(pixels);
        await settle(tester);
        expect(find.text('載入失敗'), findsOneWidget);
        expect(scan.loadMoreCalls, 1);
        expect(list(tester), same(before));
        expect(before.position.pixels, pixels);

        await settle(tester);
        await tester.tap(find.text('common.dismiss'));
        await settle(tester);

        expect(find.text('載入失敗'), findsNothing);
        expect(scan.loadMoreCalls, 1);
        expect(before.position.pixels, pixels);
      });
    });
  }

  group('按星號失敗', () {
    final star = find.descendant(
      of: find.byType(StockCard).first,
      matching: find.byIcon(Icons.star_outline_rounded),
    );

    Future<void> fromPreview(WidgetTester tester) async {
      await tester.longPress(find.byType(StockCard).first);
      await settle(tester);
      await tester.tap(find.text('stock.addToWatchlist'));
    }

    for (final (entry, size, press) in [
      ('單欄卡片的星號', _layouts[0].$2, (WidgetTester tester) => tester.tap(star)),
      ('格狀卡片的星號', _layouts[1].$2, (WidgetTester tester) => tester.tap(star)),
      // 按鈕的字是 key、比中文長，420 寬放不下
      ('單欄長按的預覽', const Size(740, 900), fromPreview),
      ('格狀長按的預覽', _layouts[1].$2, fromPreview),
      (
        '單欄左滑',
        _layouts[0].$2,
        (WidgetTester tester) async {
          await tester.drag(find.byType(Slidable).first, const Offset(-250, 0));
          await settle(tester);
          await tester.tap(find.text('scan.favorite'));
        },
      ),
    ]) {
      testWidgets('$entry → 跳訊息說明，不出現錯誤列', (tester) async {
        await pumpScan(tester, size);

        await press(tester);
        await settle(tester);

        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text(_addFailed),
          ),
          findsOneWidget,
        );
        expect(find.byType(MaterialBanner), findsNothing);
        expect(find.byType(StockCard), findsWidgets);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('寫入丟出別的例外 → 一樣跳訊息', (tester) async {
      await pumpScan(tester, _layouts[1].$2);
      watchlist.throws = Exception('寫不進去');

      await tester.tap(star);
      await settle(tester);

      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text('error.unknown'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('連按兩次都失敗 → 後一則換掉前一則，不排隊', (tester) async {
      await pumpScan(tester, _layouts[1].$2);
      await tester.tap(star);
      await settle(tester);
      await tester.tap(star);
      await settle(tester);
      expect(find.text(_addFailed), findsOneWidget, reason: '前提');

      // 一則預設顯示 4 秒：排隊的話這時還有第二則
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);

      expect(find.text(_addFailed), findsNothing);
    });

    testWidgets('失敗之前頁面已經關掉 → 不出錯', (tester) async {
      await pumpScan(tester, _layouts[1].$2);
      final held = watchlist.held = Completer<void>();
      await tester.tap(star);
      unawaited(
        tester
            .state<NavigatorState>(find.byType(Navigator).last)
            .pushReplacement(
              PageRouteBuilder<void>(
                pageBuilder: (_, _, _) => const Scaffold(),
                transitionDuration: Duration.zero,
              ),
            ),
      );
      await settle(tester);
      expect(find.byType(ScanScreen), findsNothing, reason: '前提');

      held.complete();
      await settle(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(SnackBar), findsNothing);
    });
  });
}
