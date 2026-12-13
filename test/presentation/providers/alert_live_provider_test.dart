import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/models/live_quote.dart';
import 'package:daredevil/domain/services/live_quote/live_quote_merge.dart';
import 'package:daredevil/presentation/providers/alert_live_provider.dart';
import 'package:daredevil/presentation/providers/live_price_provider.dart';
import 'package:daredevil/presentation/providers/live_quote_provider.dart';
import 'package:daredevil/presentation/providers/price_alert_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';

class _Clock implements AppClock {
  _Clock(this.value);
  DateTime value;
  @override
  DateTime now() => value;
}

/// 固定報價、不發請求的報價中心
class _Center extends LiveQuoteCenter {
  _Center(this.initial);
  final LiveQuoteState initial;

  @override
  LiveQuoteState build() => initial;

  @override
  void register(Object owner, List<LiveQuoteRegistration> entries) {}

  @override
  void unregister(Object owner) {}

  @override
  void setAppVisible(bool visible) {}
}

PriceAlertEntry _alert(int id, String symbol) => PriceAlertEntry(
  id: id,
  symbol: symbol,
  alertType: 'BELOW',
  targetValue: 100,
  isActive: true,
  createdAt: DateTime(2026, 10, 1),
);

/// 全域提醒頁的登記規則(2026-10-06,路線圖第 2 項)。
void main() {
  final morning = DateTime(2026, 10, 6, 10, 15);

  test('🚨 「已有今天正式資料」看最新一筆的日期(收盤後據此決定要不要抓收盤報價)', () {
    final state = PriceAlertState(
      alerts: [_alert(1, '2330'), _alert(2, '2317')],
      stockMarkets: const {'2330': 'TWSE', '2317': 'TWSE'},
      latestPrices: {
        '2330': DailyPriceEntry(
          symbol: '2330',
          date: DateTime(2026, 10, 6),
          close: 880,
        ),
        '2317': DailyPriceEntry(
          symbol: '2317',
          date: DateTime(2026, 10, 5),
          close: 200,
        ),
      },
    );
    expect(alertRegistrations(state, morning), const [
      LiveQuoteRegistration(
        symbol: '2330',
        market: 'TWSE',
        hasOfficialToday: true,
      ),
      LiveQuoteRegistration(symbol: '2317', market: 'TWSE'),
    ]);
  });

  test('🚨 主檔已停用(下市)的不登記——提醒永遠不會觸發,抓了也沒有報價', () {
    final state = PriceAlertState(
      alerts: [_alert(1, '2330'), _alert(2, '1234')],
      stockMarkets: const {'2330': 'TWSE', '1234': 'TWSE'},
      unmonitorableSymbols: const {'1234'},
    );
    expect(alertWatchedSymbols(state), ['2330']);
  });

  test('新增提醒對話框的價格參考：跨過午夜就不再用昨天的即時報價', () {
    final clock = _Clock(DateTime(2026, 10, 6, 14));
    final container = ProviderContainer(
      overrides: [
        appClockProvider.overrideWithValue(clock),
        liveQuoteCenterProvider.overrideWith(
          () => _Center(
            LiveQuoteState(
              entries: {
                '2330': LiveQuoteEntry(
                  symbol: '2330',
                  date: DateTime(2026, 10, 6),
                  price: 880,
                  displaySource: LiveDisplaySource.trade,
                  previousClose: 850,
                  quoteTime: '13:30:00',
                  isClosingQuote: true,
                ),
              },
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final latest = DailyPriceEntry(
      symbol: '2330',
      date: DateTime(2026, 10, 5),
      close: 850,
    );
    final sub = container.listen(
      alertDialogPriceProvider(('2330', latest)),
      (_, _) {},
    );
    expect(sub.read().price, 880);

    clock.value = DateTime(2026, 10, 7, 0, 1);
    container.invalidate(liveQuoteBoundaryProvider);
    expect(
      (sub.read().kind, sub.read().price),
      (MergedPriceKind.fallback, 850),
    );
  });
}
