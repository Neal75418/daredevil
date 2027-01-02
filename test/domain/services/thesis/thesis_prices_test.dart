// 釘選價與之後的收盤價換算成同一個價位（ThesisPrices）
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/thesis/thesis_prices.dart';

void main() {
  DailyPriceEntry row(DateTime date, double? close, double? change) =>
      DailyPriceEntry(
        symbol: '5904',
        date: date,
        close: close,
        priceChange: change,
      );

  // 720 停牌一拆十，平盤價 72
  final split = [
    row(DateTime(2026, 7, 29), 720, 41),
    row(DateTime(2026, 8, 10), 79.2, 7.2),
  ];

  test('釘選價與之前的收盤都換算，之後的不變', () {
    final (:reference, :closes) = ThesisPrices.restore(720, split);

    expect(reference, closeTo(72, 1e-9));
    expect(closes, [closeTo(72, 1e-9), 79.2]);
  });

  test('沒換過價位：數字原樣，沒成交的列留著', () {
    final (:reference, :closes) = ThesisPrices.restore(100, [
      row(DateTime(2026, 8, 3), 100, 1),
      row(DateTime(2026, 8, 4), null, null),
      row(DateTime(2026, 8, 5), 101, 1),
    ]);

    expect(reference, 100);
    expect(closes, [100, null, 101]);
  });

  test('換價位之後又收到釘選價：照釘選那天的價位換算', () {
    // 減資的平盤價 32.1，換算後是 36.96
    final rows = [
      row(DateTime(2026, 11, 3), 29.3, 0.35),
      row(DateTime(2026, 11, 4), 25.45, -3.85),
      row(DateTime(2026, 11, 16), 28.9, -3.2),
      row(DateTime(2026, 11, 17), 29.3, 0.4),
    ];

    expect(ThesisPrices.restore(29.3, rows).reference, closeTo(36.9560, 1e-4));
  });

  test('釘選那天的收盤事後更正過，跟釘選價不同：照樣用那天的價位換算', () {
    expect(ThesisPrices.restore(721, split).reference, closeTo(72.1, 1e-9));
  });

  test('釘選那天更正成沒有收盤價：照之後第一個有收盤價的列換算', () {
    final (:reference, :closes) = ThesisPrices.restore(721, [
      row(DateTime(2026, 7, 28), null, null),
      ...split,
    ]);

    expect(reference, closeTo(72.1, 1e-9));
    expect(closes.first, isNull);
  });

  test('沒有任何價格：釘選價原樣', () {
    final (:reference, :closes) = ThesisPrices.restore(720, const []);

    expect(reference, 720);
    expect(closes, isEmpty);
  });
}
