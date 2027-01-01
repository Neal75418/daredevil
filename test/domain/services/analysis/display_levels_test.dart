import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/analysis/display_levels.dart';
import 'package:daredevil/domain/services/analysis/support_resistance_service.dart';

import '../../../helpers/split_price_data.dart';

void main() {
  final day = DateTime(2026, 12, 31);

  DailyAnalysisEntry stored({double? support, double? resistance}) =>
      DailyAnalysisEntry(
        symbol: '0053',
        date: day,
        scoreShort: 42,
        scoreLong: 17,
        trendState: 'DOWN',
        reversalState: 'NONE',
        supportLevel: support,
        resistanceLevel: resistance,
        computedAt: day,
      );

  /// 評分的找法：不含分析日那一根
  (double?, double?) levelsOf(List<DailyPriceEntry> history) =>
      SupportResistanceService().findSupportResistance(
        history.sublist(0, history.length - 1),
      );

  final neverSplit = swingPrices(ratio: 1, last: day);

  for (final (name, ratio) in [('一拆八', 8.0), ('減資', 0.8)]) {
    test('🚨 $name過：支撐壓力跟同一段行情沒換過價位時一樣', () {
      final history = swingPrices(ratio: ratio, last: day);
      final (rawSupport, rawResistance) = levelsOf(history);
      final (support, resistance) = levelsOf(neverSplit);
      expect(support, closeTo(21.1, 1e-9));
      expect(resistance, closeTo(24.9, 1e-9));
      expect(
        (rawSupport, rawResistance),
        isNot((support, resistance)),
        reason: '用原始價格找的本來就不同，這條才有在測',
      );

      final analysis = stored(support: rawSupport, resistance: rawResistance);
      final shown = DisplayLevels.of(analysis, history)!;

      expect(shown.supportLevel, closeTo(support!, 1e-9));
      expect(shown.resistanceLevel, closeTo(resistance!, 1e-9));
      // 只換這兩欄
      expect(
        shown.copyWith(
          supportLevel: Value(rawSupport),
          resistanceLevel: Value(rawResistance),
        ),
        analysis,
      );
    });
  }

  test('分析日當天突破：跟評分一樣不含那一根，仍是突破前的壓力', () {
    List<DailyPriceEntry> breakout(double ratio) {
      final history = swingPrices(ratio: ratio, last: day);
      return [
        ...history.take(history.length - 1),
        history.last.copyWith(
          high: const Value(25.9),
          low: const Value(25.1),
          close: const Value(25.5),
          priceChange: const Value(2.5),
        ),
      ];
    }

    final (withDay, _) = SupportResistanceService().findSupportResistance(
      breakout(1),
    );
    expect(withDay, isNot(closeTo(21.1, 1e-9)), reason: '含那一根就不同');

    final shown = DisplayLevels.of(stored(), breakout(8))!;

    expect(shown.supportLevel, closeTo(21.1, 1e-9));
    expect(shown.resistanceLevel, closeTo(24.9, 1e-9));
  });

  test('還原後找不到關卡：顯示沒有，不留存下的舊價位', () {
    // 一路上漲：沒有任何一根是前後十根裡的最高或最低
    final history = [
      for (final (i, p) in swingPrices(
        ratio: 1,
        last: day,
        before: 30,
        after: 20,
      ).indexed)
        p.copyWith(
          high: Value((20.0 + i) * (i < 30 ? 8 : 1)),
          low: Value((19.0 + i) * (i < 30 ? 8 : 1)),
          close: Value((19.5 + i) * (i < 30 ? 8 : 1)),
          priceChange: const Value(1),
        ),
    ];
    final shown = DisplayLevels.of(
      stored(support: 150, resistance: 300),
      history,
    )!;

    expect(shown.supportLevel, isNull);
    expect(shown.resistanceLevel, isNull);
  });

  test('沒換過價位：原樣回傳存下的，不重找', () {
    final analysis = stored(support: 1, resistance: 99);

    expect(DisplayLevels.of(analysis, neverSplit), same(analysis));
  });

  test('連續幾天沒成交不是停牌：不重找', () {
    final analysis = stored(support: 1, resistance: 99);

    expect(
      DisplayLevels.of(analysis, swingPricesWithNoTradeDays(last: day)),
      same(analysis),
    );
  });

  test('沒有分析、沒有行情：原樣回傳', () {
    final analysis = stored(support: 1);

    expect(DisplayLevels.of(null, neverSplit), isNull);
    expect(DisplayLevels.of(analysis, const []), same(analysis));
  });

  group('較早那天的價位 ÷ 分析日的價位', () {
    final history = swingPrices(ratio: 8, last: day);
    final beforeSplit = history[49].date;

    test('🚨 換價位之前：舊價位是新價位的幾倍', () {
      for (final date in [history.first.date, beforeSplit]) {
        expect(DisplayLevels.scaleOn(history, date), closeTo(8, 1e-9));
      }
    });

    test('恢復買賣那天起：1', () {
      for (final date in [history[50].date, day]) {
        expect(DisplayLevels.scaleOn(history, date), 1);
      }
    });

    test('停牌期間的日期：照停牌前最後一天', () {
      expect(
        DisplayLevels.scaleOn(
          history,
          beforeSplit.add(const Duration(days: 1)),
        ),
        closeTo(8, 1e-9),
      );
    });

    test('恢復買賣那天沒有成交：還是停牌前的價位', () {
      final noTrade = [
        for (final (i, p) in history.indexed)
          if (i == 50)
            DailyPriceEntry(symbol: p.symbol, date: p.date, volume: 0)
          else if (i == 51)
            // 平盤價是停牌前的收盤換算過來的
            p.copyWith(priceChange: Value(p.close! - history[49].close! / 8))
          else
            p,
      ];

      expect(
        DisplayLevels.scaleOn(noTrade, history[50].date),
        closeTo(8, 1e-9),
      );
      expect(DisplayLevels.scaleOn(noTrade, history[51].date), 1);
    });

    test('沒換過價位、沒有行情、沒有日期：1', () {
      expect(DisplayLevels.scaleOn(neverSplit, beforeSplit), 1);
      expect(DisplayLevels.scaleOn(const [], beforeSplit), 1);
      expect(DisplayLevels.scaleOn(history, null), 1);
    });
  });
}
