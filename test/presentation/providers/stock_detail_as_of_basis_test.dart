import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/models/live_quote.dart';
import 'package:daredevil/presentation/providers/live_price_provider.dart';
import 'package:daredevil/presentation/providers/live_quote_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/stock_detail_provider.dart';

class _Clock implements AppClock {
  _Clock(this.value);
  DateTime value;
  @override
  DateTime now() => value;
}

class _FixedCenter extends LiveQuoteCenter {
  _FixedCenter(this.initial);
  final LiveQuoteState initial;

  @override
  LiveQuoteState build() => initial;

  void emit(LiveQuoteState s) => state = s;
}

class _FakeStockDetail extends StockDetailNotifier {
  _FakeStockDetail(super.symbol, this.initial);
  final StockDetailState initial;

  @override
  StockDetailState build() => initial;
}

/// 個股頁各區塊資料時間的基準日＝頁頭價格的日期
void main() {
  final morning = DateTime(2026, 12, 9, 10, 15);
  final yesterday = DateTime(2026, 12, 8);

  StockDetailState stateWith(DateTime? dataDate) => StockDetailState(
    dataDate: dataDate,
    price: StockPriceState(
      latestPrice: dataDate == null
          ? null
          : DailyPriceEntry(
              symbol: '2330',
              date: dataDate,
              open: 100,
              high: 101,
              low: 99,
              close: 100,
              volume: 1000,
              priceChange: 1,
            ),
    ),
  );

  final todayQuote = LiveQuoteEntry(
    symbol: '2330',
    date: DateTime(2026, 12, 9),
    price: 101,
    displaySource: LiveDisplaySource.trade,
    previousClose: 100,
    quoteTime: '10:14:50',
    isClosingQuote: false,
  );

  ({ProviderContainer c, _FixedCenter center, _Clock clock}) setup(
    StockDetailState state,
    LiveQuoteState live,
  ) {
    final center = _FixedCenter(live);
    final clock = _Clock(morning);
    final c = ProviderContainer(
      overrides: [
        appClockProvider.overrideWithValue(clock),
        liveQuoteCenterProvider.overrideWith(() => center),
        stockDetailProvider.overrideWith2(
          (symbol) => _FakeStockDetail(symbol, state),
        ),
      ],
    );
    addTearDown(c.dispose);
    return (c: c, center: center, clock: clock);
  }

  test('沒有今天的即時報價 → 頁面的資料日期', () {
    final s = setup(
      stateWith(DateTime(2026, 12, 8, 13, 30)),
      const LiveQuoteState(),
    );
    expect(s.c.read(stockDetailAsOfBasisProvider('2330')), yesterday);
  });

  test('頁頭用今天的即時報價 → 今天（資料日期仍是前一天）', () {
    final s = setup(
      stateWith(yesterday),
      LiveQuoteState(entries: {'2330': todayQuote}),
    );
    expect(
      s.c.read(stockDetailAsOfBasisProvider('2330')),
      DateTime(2026, 12, 9),
    );
  });

  test('沒有資料日期也沒有即時報價 → null', () {
    final s = setup(stateWith(null), const LiveQuoteState());
    expect(s.c.read(stockDetailAsOfBasisProvider('2330')), isNull);
  });

  test('頁面開著時即時報價進來 → 基準日跟著變成今天', () {
    final s = setup(stateWith(yesterday), const LiveQuoteState());
    final sub = s.c.listen(stockDetailAsOfBasisProvider('2330'), (_, _) {});
    expect(sub.read(), yesterday);

    s.center.emit(LiveQuoteState(entries: {'2330': todayQuote}));
    expect(sub.read(), DateTime(2026, 12, 9));
  });

  test('頁面開著跨過午夜，前一天的即時報價不再是今天 → 基準日退回頁面的資料日期', () {
    final s = setup(
      stateWith(yesterday),
      LiveQuoteState(entries: {'2330': todayQuote}),
    );
    final sub = s.c.listen(stockDetailAsOfBasisProvider('2330'), (_, _) {});
    expect(sub.read(), DateTime(2026, 12, 9));

    s.clock.value = DateTime(2026, 12, 10, 8);
    s.c.invalidate(liveQuoteBoundaryProvider);
    expect(sub.read(), yesterday);
  });
}
