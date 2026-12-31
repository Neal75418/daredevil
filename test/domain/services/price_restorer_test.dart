// 還原（PriceRestorer）：把歷史價格換算到最後一個收盤價的價位，跨過分割、
// 減資、除權息的漲跌才能直接比。標了代號的案例是 daily_price 裡真的列（收盤、漲跌
// 價差），其他是造的。
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/price_restorer.dart';

DailyPriceEntry _row(DateTime date, double? close, double? change) =>
    DailyPriceEntry(
      symbol: 'T',
      date: date,
      open: close,
      high: close,
      low: close,
      close: close,
      volume: 1000,
      priceChange: change,
    );

DividendDistributionEntry _dividend(
  DateTime exDate, {
  double? closeBefore,
  double? referencePrice,
}) => DividendDistributionEntry(
  symbol: 'T',
  exDate: exDate,
  cashDividend: 1,
  stockSharesPerThousand: 0,
  closeBefore: closeBefore,
  referencePrice: referencePrice,
);

void main() {
  List<double?> closesOf(List<DailyPriceEntry> prices) => [
    for (final p in prices) p.close,
  ];

  group('停牌後恢復買賣（分割、減資）', () {
    test('0053 一拆八：停牌前的價格換算成分割後的', () {
      final restored = PriceRestorer.restore([
        _row(DateTime(2026, 11, 30), 211.55, 10.05),
        _row(DateTime(2026, 12, 1), 214.75, 3.2),
        _row(DateTime(2026, 12, 8), 24.96, -1.88),
        _row(DateTime(2026, 12, 9), 24.7, -0.26),
      ]);

      expect(restored[0].close, closeTo(211.55 * 26.84 / 214.75, 1e-9));
      expect(restored[1].close, closeTo(26.84, 1e-9), reason: '恢復買賣的參考價');
      expect(restored[2].close, 24.96);
      expect(restored[3].close, 24.7);
    });

    test('3714 減資：停牌前的價格往上換算', () {
      final restored = PriceRestorer.restore([
        _row(DateTime(2026, 11, 3), 57.3, -1.8),
        _row(DateTime(2026, 11, 4), 56.7, -0.6),
        _row(DateTime(2026, 11, 16), 87.4, -8.8),
      ]);

      expect(restored[1].close, closeTo(96.2, 1e-9));
      expect(restored[2].close, 87.4);
    });

    test('4806 恢復買賣那天沒成交：照樣換算', () {
      final restored = PriceRestorer.restore([
        _row(DateTime(2025, 9, 24), 7.54, -0.01),
        _row(DateTime(2025, 10, 3), null, null),
        _row(DateTime(2025, 10, 7), 15.5, -0.45),
      ]);

      expect(closesOf(restored), [closeTo(15.95, 1e-9), null, 15.5]);
    });

    test('停牌前一天沒成交：照樣換算', () {
      final restored = PriceRestorer.restore([
        _row(DateTime(2026, 11, 3), 56.7, -0.6),
        _row(DateTime(2026, 11, 4), null, null),
        _row(DateTime(2026, 11, 16), 87.4, -8.8),
      ]);

      expect(closesOf(restored), [closeTo(96.2, 1e-9), null, 87.4]);
    });

    test('兩次：更早的價格兩次都要換算', () {
      final restored = PriceRestorer.restore([
        _row(DateTime(2026, 11, 2), 100, 0),
        _row(DateTime(2026, 11, 9), 50, 0),
        _row(DateTime(2026, 11, 16), 10, 0),
      ]);

      expect(closesOf(restored), [closeTo(10, 1e-9), closeTo(10, 1e-9), 10]);
    });

    test('停牌但價位沒換：原樣回傳', () {
      final prices = [
        _row(DateTime(2026, 11, 3), 35.2, 0.1),
        // 收盤 − 漲跌有浮點誤差：35.3 − 0.1 ≠ 35.2
        _row(DateTime(2026, 11, 10), 35.3, 0.1),
      ];
      expect(35.3 - 0.1, isNot(35.2));

      expect(PriceRestorer.restore(prices), same(prices));
    });
  });

  group('平盤價跟前一個收盤不同，但不是換價位', () {
    test('6236 中間幾天沒成交：平盤價來自買賣報價，漲跌是真的', () {
      final prices = [
        _row(DateTime(2026, 11, 12), 13.55, -0.25),
        _row(DateTime(2026, 11, 13), null, null),
        _row(DateTime(2026, 11, 16), null, null),
        _row(DateTime(2026, 11, 17), null, null),
        _row(DateTime(2026, 11, 18), null, null),
        _row(DateTime(2026, 11, 19), 14.9, 0.45),
      ];

      expect(PriceRestorer.restore(prices), same(prices));
    });

    test('2867 資料庫漏了 10/7 一天：平盤價是那天的收盤，漲跌是真的', () {
      final prices = [
        // 10/6 補假
        _row(DateTime(2025, 10, 3), 6.42, 0.37),
        _row(DateTime(2025, 10, 8), 6.08, -0.04),
      ];

      expect(PriceRestorer.restore(prices), same(prices));
    });

    test('連續缺 3 個交易日才算停牌；分開缺的不加起來', () {
      final before = _row(DateTime(2026, 11, 2), 50, 0);
      final two = [before, _row(DateTime(2026, 11, 5), 100, 0)];
      expect(PriceRestorer.restore(two), same(two));

      final apart = [
        before,
        _row(DateTime(2026, 11, 5), null, null),
        _row(DateTime(2026, 11, 10), 100, 0),
      ];
      expect(PriceRestorer.restore(apart), same(apart));

      final three = [before, _row(DateTime(2026, 11, 6), 100, 0)];
      expect(closesOf(PriceRestorer.restore(three)), [closeTo(100, 1e-9), 100]);
    });

    test('連假與颱風假不算停牌', () {
      final prices = [
        // 10/23 颱風、10/26 補假；10/27 的平盤價 16.35 是除息後的
        _row(DateTime(2026, 10, 22), 16.55, 0.1),
        _row(DateTime(2026, 10, 27), 16.35, 0),
      ];

      expect(PriceRestorer.restore(prices), same(prices));
    });

    test('興櫃轉上櫃：平盤價是承銷價，前後價格不換算', () {
      for (final prices in [
        // 7872 前一天還在興櫃交易
        [
          _row(DateTime(2026, 12, 17), 34.1, null),
          _row(DateTime(2026, 12, 18), 27, 8.1),
        ],
        // 掛牌前幾天在興櫃沒成交：興櫃沒成交的日子整列都沒有，看起來像停牌
        [
          _row(DateTime(2026, 12, 11), 34.1, null),
          _row(DateTime(2026, 12, 18), 27, 8.1),
        ],
      ]) {
        expect(PriceRestorer.restore(prices), same(prices));
      }
    });

    test('恢復買賣那天沒有漲跌價差：不知道參考價，不換算', () {
      final prices = [
        _row(DateTime(2026, 11, 4), 56.7, -0.6),
        _row(DateTime(2026, 11, 16), 87.4, null),
      ];

      expect(PriceRestorer.restore(prices), same(prices));
    });

    test('漲跌價差不小於收盤（壞資料）：參考價不是正數，不換算', () {
      final prices = [
        _row(DateTime(2026, 11, 4), 56.7, -0.6),
        _row(DateTime(2026, 11, 16), 87.4, 87.4),
      ];

      expect(PriceRestorer.restore(prices), same(prices));
    });
  });

  group('除權息', () {
    final prices = [
      _row(DateTime(2026, 10, 22), 16.55, 0.1),
      _row(DateTime(2026, 10, 27), 16.35, 0),
    ];

    test('沒有給配發資料：不換算', () {
      expect(PriceRestorer.restore(prices), same(prices));
    });

    test('2028 除息日 10/23 遇颱風假：休市前的價格換算成除息後的', () {
      final restored = PriceRestorer.restore(
        prices,
        dividends: [
          _dividend(
            DateTime(2026, 10, 23),
            closeBefore: 16.55,
            referencePrice: 16.35,
          ),
        ],
      );

      expect(closesOf(restored), [closeTo(16.35, 1e-9), 16.35]);
    });

    test('除息日比最後一筆價格晚（當天的價格還沒到）：先不換算', () {
      final restored = PriceRestorer.restore(
        prices,
        dividends: [
          _dividend(
            DateTime(2026, 10, 28),
            closeBefore: 16.35,
            referencePrice: 16,
          ),
        ],
      );

      expect(restored, same(prices));
    });

    test('2614 配息配股又現金增資：照平盤價換算，不算現金增資那一段', () {
      final restored = PriceRestorer.restore(
        [
          _row(DateTime(2026, 10, 5), 19.1, -0.15),
          _row(DateTime(2026, 10, 6), 15.95, -1.35),
        ],
        dividends: [
          _dividend(
            DateTime(2026, 10, 6),
            closeBefore: 19.1,
            // 含現金增資的除權息參考價；交易所那天的平盤價是 17.3
            referencePrice: 16.13,
          ),
        ],
      );

      expect(closesOf(restored), [closeTo(17.3, 1e-9), 15.95]);
    });

    test('2388 配息 0.05、不到一檔：平盤價跟前收一樣，不換算', () {
      final prices = [
        _row(DateTime(2026, 6, 18), 81.4, 6.2),
        _row(DateTime(2026, 6, 22), 84.4, 3),
      ];
      expect(
        PriceRestorer.restore(
          prices,
          dividends: [
            _dividend(
              DateTime(2026, 6, 22),
              closeBefore: 81.4,
              referencePrice: 81.35,
            ),
          ],
        ),
        same(prices),
      );
    });

    group('平盤價不能用時，照配發資料的參考價換算', () {
      final dividend = _dividend(
        DateTime(2026, 11, 5),
        closeBefore: 100,
        referencePrice: 95,
      );
      for (final (name, prices) in [
        (
          '除權息當天沒成交：之後的平盤價來自買賣報價',
          [
            _row(DateTime(2026, 11, 4), 100, 0),
            _row(DateTime(2026, 11, 5), null, null),
            _row(DateTime(2026, 11, 6), 98, 1),
          ],
        ),
        (
          '資料庫漏了除權息前一天：平盤價含那一天的漲跌',
          [
            _row(DateTime(2026, 11, 3), 100, 0),
            _row(DateTime(2026, 11, 5), 98, 1),
          ],
        ),
        (
          '除權息當天沒有漲跌價差',
          [
            _row(DateTime(2026, 11, 4), 100, 0),
            _row(DateTime(2026, 11, 5), 98, null),
          ],
        ),
      ]) {
        test(name, () {
          final restored = PriceRestorer.restore(prices, dividends: [dividend]);
          expect(restored.first.close, closeTo(95, 1e-9));
          expect(restored.last.close, 98);
        });
      }

      test('中間沒成交、有兩次除權息：各照自己的前收與參考價換算', () {
        final restored = PriceRestorer.restore(
          [
            _row(DateTime(2026, 11, 3), 100, 0),
            _row(DateTime(2026, 11, 4), null, null),
            _row(DateTime(2026, 11, 5), null, null),
            _row(DateTime(2026, 11, 6), 88, 1),
          ],
          dividends: [
            _dividend(
              DateTime(2026, 11, 4),
              closeBefore: 100,
              referencePrice: 95,
            ),
            _dividend(
              DateTime(2026, 11, 5),
              closeBefore: 80,
              referencePrice: 72,
            ),
          ],
        );
        expect(restored.first.close, closeTo(100 * 0.95 * 0.9, 1e-9));
      });

      test('隔天沒有漲跌價差：前一天的除權息不重複換算', () {
        final restored = PriceRestorer.restore(
          [
            _row(DateTime(2026, 11, 4), 100, 0),
            _row(DateTime(2026, 11, 5), 95, 0),
            _row(DateTime(2026, 11, 6), 98, null),
          ],
          dividends: [dividend],
        );
        expect(closesOf(restored), [closeTo(95, 1e-9), 95, 98]);
      });

      test('配發資料也缺前收或參考價：那一次不換算', () {
        final prices = [
          _row(DateTime(2026, 11, 4), 100, 0),
          _row(DateTime(2026, 11, 5), 98, null),
        ];
        for (final (closeBefore, referencePrice) in [
          (100.0, null),
          (null, 95.0),
          (0.0, 95.0),
          (100.0, 0.0),
        ]) {
          expect(
            PriceRestorer.restore(
              prices,
              dividends: [
                _dividend(
                  DateTime(2026, 11, 5),
                  closeBefore: closeBefore,
                  referencePrice: referencePrice,
                ),
              ],
            ),
            same(prices),
            reason: '$closeBefore $referencePrice',
          );
        }
      });
    });

    test('除權息落在停牌期間：恢復買賣的參考價已經含了，不重複換算', () {
      final halted = [
        _row(DateTime(2026, 11, 3), 57.3, -1.8),
        _row(DateTime(2026, 11, 4), 56.7, -0.6),
        _row(DateTime(2026, 11, 16), 87.4, -8.8),
      ];
      for (final exDate in [DateTime(2026, 11, 5), DateTime(2026, 11, 16)]) {
        final restored = PriceRestorer.restore(
          halted,
          dividends: [_dividend(exDate, closeBefore: 56.7, referencePrice: 50)],
        );
        expect(restored[1].close, closeTo(96.2, 1e-9), reason: '$exDate');
      }
    });

    test('停牌前後各自的除權息照樣換算', () {
      final restored = PriceRestorer.restore(
        [
          _row(DateTime(2026, 11, 3), 60, 0),
          _row(DateTime(2026, 11, 4), 50, 0),
          _row(DateTime(2026, 11, 16), 100, 0),
          _row(DateTime(2026, 11, 17), 90, 0),
        ],
        dividends: [
          _dividend(DateTime(2026, 11, 4), closeBefore: 60, referencePrice: 50),
          _dividend(
            DateTime(2026, 11, 17),
            closeBefore: 100,
            referencePrice: 90,
          ),
        ],
      );

      expect(closesOf(restored), [
        closeTo(90, 1e-9),
        closeTo(90, 1e-9),
        closeTo(90, 1e-9),
        90,
      ]);
    });
  });

  test('沒有資料', () {
    expect(PriceRestorer.restore(const []), isEmpty);
    final suspended = [_row(DateTime(2026, 11, 3), null, null)];
    expect(PriceRestorer.restore(suspended), same(suspended));
  });
}
