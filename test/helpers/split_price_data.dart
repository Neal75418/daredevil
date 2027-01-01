import 'package:drift/drift.dart' show Value;

import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/data/database/app_database.dart';

DailyPriceEntry _row(
  DateTime date,
  double high,
  double low,
  double close,
  double change,
) => DailyPriceEntry(
  symbol: '0053',
  date: date,
  open: close,
  high: high,
  low: low,
  close: close,
  volume: 1000,
  priceChange: change,
);

/// 0053 到 2026-12-31 為止的 21 根：12/8 一拆八，12/2～12/7 停牌、沒有列
final split0053 = [
  _row(DateTime(2026, 11, 26), 202.3, 196.8, 200.7, 5.7),
  _row(DateTime(2026, 11, 27), 202.3, 199, 201.5, 0.8),
  _row(DateTime(2026, 11, 30), 212.5, 205.8, 211.55, 10.05),
  _row(DateTime(2026, 12), 218.3, 211.9, 214.75, 3.2),
  _row(DateTime(2026, 12, 8), 26.41, 24.58, 24.96, -1.88),
  _row(DateTime(2026, 12, 9), 24.96, 24.53, 24.7, -0.26),
  _row(DateTime(2026, 12, 10), 25.37, 24.75, 24.88, 0.18),
  _row(DateTime(2026, 12, 11), 24.3, 23.29, 23.4, -1.48),
  _row(DateTime(2026, 12, 14), 24.15, 23.57, 23.6, 0.2),
  _row(DateTime(2026, 12, 15), 23.49, 22.97, 23.04, -0.56),
  _row(DateTime(2026, 12, 16), 23.67, 22.33, 23.63, 0.59),
  _row(DateTime(2026, 12, 17), 24.7, 24.17, 24.69, 1.06),
  _row(DateTime(2026, 12, 18), 25.45, 24.58, 24.68, -0.01),
  _row(DateTime(2026, 12, 21), 25.63, 25.06, 25.6, 0.92),
  _row(DateTime(2026, 12, 22), 25.54, 24.78, 24.88, -0.72),
  _row(DateTime(2026, 12, 23), 24.8, 23.79, 23.81, -1.07),
  _row(DateTime(2026, 12, 24), 24.57, 24.1, 24.42, 0.61),
  _row(DateTime(2026, 12, 28), 24.57, 23.83, 24.4, -0.02),
  _row(DateTime(2026, 12, 29), 25.1, 24.61, 24.98, 0.58),
  _row(DateTime(2026, 12, 30), 25.11, 24.66, 25.08, 0.1),
  _row(DateTime(2026, 12, 31), 25.08, 24.68, 24.96, -0.12),
];

/// 收盤在 21.5～24.5 之間來回的行情（最低 21.1、最高 24.9），到 [last] 為止共 [before]＋[after] 根，中間停牌
/// 四個交易日。
///
/// [ratio] 是停牌前的價位 ÷ 恢復買賣後的價位：一拆八是 8，減資小於 1。給 1 就是
/// 同一段行情沒有換過價位，拿來當還原後該有的結果。
List<DailyPriceEntry> swingPrices({
  required double ratio,
  required DateTime last,
  int before = 50,
  int after = 20,
}) {
  final dates = <DateTime>[];
  var day = last;
  for (var i = 0; i < before + after; i++) {
    dates.add(day);
    day = TaiwanCalendar.subtractTradingDays(day, i == after - 1 ? 5 : 1);
  }
  double closeAt(int i) {
    // 起點往後挪，倒數第二根才會落在中間的 23
    final phase = (i + 22) % 24;
    return 21.5 + 0.25 * (phase <= 12 ? phase : 24 - phase);
  }

  return [
    for (final (i, date) in dates.reversed.indexed)
      () {
        final scale = i < before ? ratio : 1.0;
        final close = closeAt(i);
        final previous = i == 0 ? close : closeAt(i - 1);
        return DailyPriceEntry(
          symbol: '0053',
          date: date,
          open: previous * scale,
          high: (close + 0.4) * scale,
          low: (close - 0.4) * scale,
          close: close * scale,
          volume: 1000.0 + i * 10,
          priceChange: (close - previous) * scale,
        );
      }(),
  ];
}

/// [swingPrices] 沒換過價位的那段，中間連續四天沒有成交：有列、沒有價格。
/// 之後第一天的平盤價是買賣報價，跟前一個收盤不同，但不是換價位
List<DailyPriceEntry> swingPricesWithNoTradeDays({required DateTime last}) => [
  for (final (i, p) in swingPrices(ratio: 1, last: last).indexed)
    if (i >= 55 && i < 59)
      DailyPriceEntry(symbol: p.symbol, date: p.date, volume: 0)
    else if (i == 59)
      p.copyWith(priceChange: const Value(-3))
    else
      p,
];
