import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/price_calculator.dart';

import '../../helpers/price_data_generators.dart';

void main() {
  group('PriceCalculator.ret20d', () {
    test('21 筆 → (尾-首)/首', () {
      final history = List.generate(
        21,
        (i) => createTestPrice(
          date: DateTime(2026, 6, 1).add(Duration(days: i)),
          close: i == 20 ? 110.0 : 100.0,
        ),
      );
      expect(PriceCalculator.ret20d(history), closeTo(10.0, 1e-9));
    });

    test('不足 21 筆 / null / 起點 0 → null', () {
      final short = List.generate(
        20,
        (i) => createTestPrice(
          date: DateTime(2026, 6, 1).add(Duration(days: i)),
          close: 100.0,
        ),
      );
      expect(PriceCalculator.ret20d(short), isNull);
      expect(PriceCalculator.ret20d(null), isNull);

      final zeroStart = List.generate(
        21,
        (i) => createTestPrice(
          date: DateTime(2026, 6, 1).add(Duration(days: i)),
          close: i == 0 ? 0.0 : 100.0,
        ),
      );
      expect(PriceCalculator.ret20d(zeroStart), isNull);
    });
  });

  group('PriceCalculator.ret5d', () {
    test('6 筆 → (尾-首)/首', () {
      final history = List.generate(
        6,
        (i) => createTestPrice(
          date: DateTime(2026, 6, 1).add(Duration(days: i)),
          close: i == 5 ? 105.0 : 100.0,
        ),
      );
      expect(PriceCalculator.ret5d(history), closeTo(5.0, 1e-9));
    });

    test('不足 6 筆 / null → null', () {
      final short = List.generate(
        5,
        (i) => createTestPrice(
          date: DateTime(2026, 6, 1).add(Duration(days: i)),
          close: 100.0,
        ),
      );
      expect(PriceCalculator.ret5d(short), isNull);
      expect(PriceCalculator.ret5d(null), isNull);
    });
  });

  /// [before] 到前一天為止都收 100，停牌一週後一拆四：參考價 25、收 [resumed]，
  /// 之後 [after] 天都收 [resumed]
  List<DailyPriceEntry> splitHistory({
    required int before,
    required double resumed,
    int after = 0,
  }) {
    final start = DateTime(2026, 8, 3);
    return [
      for (var i = 0; i < before; i++)
        createTestPrice(
          date: TaiwanCalendar.addTradingDays(start, i),
          close: 100,
          priceChange: 0,
        ),
      for (var i = 0; i <= after; i++)
        createTestPrice(
          date: TaiwanCalendar.addTradingDays(start, before + 5 + i),
          close: resumed,
          priceChange: i == 0 ? resumed - 25 : 0,
        ),
    ];
  }

  group('期間裡停牌分割過', () {
    for (final (name, days, returnOf) in [
      ('ret1d', 1, PriceCalculator.ret1d),
      ('ret5d', 5, PriceCalculator.ret5d),
      ('ret20d', 20, PriceCalculator.ret20d),
      ('ret60d', 60, PriceCalculator.ret60d),
    ]) {
      test('$name：跟恢復買賣的參考價比，不跟分割前的收盤比', () {
        final history = splitHistory(before: days, resumed: 26);
        expect(history, hasLength(days + 1));

        expect(returnOf(history), closeTo(4, 1e-9));
      });
    }

    test('除權息不還原：照原始收盤價比', () {
      final start = DateTime(2026, 8, 3);
      final history = [
        for (var i = 0; i < 5; i++)
          createTestPrice(
            date: TaiwanCalendar.addTradingDays(start, i),
            close: 100,
            priceChange: 0,
          ),
        // 除息 5 元，參考價 95、收平盤
        createTestPrice(
          date: TaiwanCalendar.addTradingDays(start, 5),
          close: 95,
          priceChange: 0,
        ),
      ];

      expect(PriceCalculator.ret5d(history), closeTo(-5, 1e-9));
    });

    test('走勢小圖：分割前的價格換算過，沒有斷崖', () {
      final history = splitHistory(before: 5, resumed: 26, after: 2);

      final prices = PriceCalculator.extractSparklinePrices(history, count: 5);

      expect(prices, [
        for (final p in [25, 25, 26, 26, 26]) closeTo(p, 1e-9),
      ]);
    });
  });
}
