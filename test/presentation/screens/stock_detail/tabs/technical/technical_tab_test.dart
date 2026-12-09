import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/providers/live_price_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/stock_detail_provider.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/technical/ohlcv_card.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/technical/technical_tab.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';
import 'package:daredevil/presentation/widgets/section_header.dart';

import '../../../../../helpers/provider_test_helpers.dart';
import '../../../../../helpers/widget_test_helpers.dart';

class _FakeStockDetail extends StockDetailNotifier {
  _FakeStockDetail(super.symbol, this.initial);
  final StockDetailState initial;

  @override
  StockDetailState build() => initial;

  @override
  Future<void> loadData() async {}
}

class _FakeSettings extends SettingsNotifier {
  _FakeSettings(this.showRocYear);
  final bool showRocYear;

  @override
  SettingsState build() => SettingsState(showROCYear: showRocYear);
}

/// 技術分頁：指標數值標資料日期、開高低收卡拿到的「現在」與民國年設定
void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  // 撥時間（DeviceTime）時日期跟著走
  final now = DeviceTime.now();
  final lastDay = DateTime(now.year, now.month, now.day);

  List<DailyPriceEntry> history(DateTime end) => [
    for (var i = 59; i >= 0; i--)
      DailyPriceEntry(
        symbol: '2330',
        date: end.subtract(Duration(days: i)),
        open: 100.0 + i % 5,
        high: 103.0 + i % 5,
        low: 98.0 + i % 5,
        close: 101.0 + i % 5,
        volume: 1000,
      ),
  ];

  Future<void> pumpTab(
    WidgetTester tester, {
    required DateTime? basis,
    DateTime? historyEnd,
    bool showRocYear = true,
  }) async {
    tester.view.physicalSize = const Size(2400, 6000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final h = history(historyEnd ?? lastDay);
    await tester.pumpWidget(
      buildProviderTestApp(
        const TechnicalTab(symbol: '2330'),
        overrides: [
          stockDetailProvider.overrideWith2(
            (symbol) => _FakeStockDetail(
              symbol,
              StockDetailState(
                price: StockPriceState(priceHistory: h, latestPrice: h.last),
              ),
            ),
          ),
          settingsProvider.overrideWith(() => _FakeSettings(showRocYear)),
          stockDetailAsOfBasisProvider.overrideWith((ref, symbol) => basis),
        ],
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    // 選一個副圖指標，「指標數值」才會出現
    await tester.tap(find.text('RSI').first);
    // 新出現的區塊標題有進場動畫：先建好畫面，再讓動畫跑完
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Finder indicatorHeader() => find.ancestor(
    of: find.text('stockDetail.indicatorValues'),
    matching: find.byType(SectionHeader),
  );

  testWidgets('價格歷史最後一天與基準日不同 → 指標數值標日期', (tester) async {
    await pumpTab(tester, basis: lastDay.subtract(const Duration(days: 1)));
    expect(
      find.descendant(
        of: indicatorHeader(),
        matching: find.byWidgetPredicate(
          (w) =>
              w is DataAsOfLabel &&
              w.asOf ==
                  DataAsOf(
                    DataAsOfKind.daily,
                    '${lastDay.month}/${lastDay.day}',
                  ),
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('與基準日同一天 → 不標', (tester) async {
    await pumpTab(tester, basis: lastDay);
    expect(indicatorHeader(), findsOneWidget);
    expect(find.byType(DataAsOfLabel), findsNothing);
  });

  Finder indicatorLabel(String dateText) => find.descendant(
    of: indicatorHeader(),
    matching: find.byWidgetPredicate(
      (w) =>
          w is DataAsOfLabel &&
          w.asOf == DataAsOf(DataAsOfKind.daily, dateText),
    ),
  );

  testWidgets('開高低收卡判斷「今天」用裝置的今天，不是基準日', (tester) async {
    // 週末假日，或當天還沒有即時報價時：基準日＝資料日期＝卡片那筆價格的日期，
    // 但不是今天
    final basis = lastDay.subtract(const Duration(days: 3));
    await pumpTab(tester, basis: basis, historyEnd: basis);
    final card = tester.widget<OhlcvCard>(find.byType(OhlcvCard));
    expect(DateContext.isSameDay(card.asOf.now, DeviceTime.now()), isTrue);
    expect(find.text('stockDetail.tradingOn'), findsOneWidget);
    expect(find.text('stockDetail.todayTrading'), findsNothing);
  });

  for (final showRocYear in [true, false]) {
    testWidgets('民國年設定 $showRocYear 接到分頁：跨年的日期照設定寫年份', (tester) async {
      final lastYearEnd = DateTime(lastDay.year - 1, 12, 31);
      await pumpTab(
        tester,
        basis: lastDay,
        historyEnd: lastYearEnd,
        showRocYear: showRocYear,
      );
      final year = showRocYear ? lastYearEnd.year - 1911 : lastYearEnd.year;
      expect(indicatorLabel('$year/12/31'), findsOneWidget);
      final card = tester.widget<OhlcvCard>(find.byType(OhlcvCard));
      expect(card.asOf.showRocYear, showRocYear);
    });
  }
}
