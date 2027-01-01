import 'package:flutter/material.dart' show Brightness, Color, Locale;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/screens/comparison/utils/comparison_calculator.dart';

void main() {
  final defaultDate = DateTime(2026, 2, 13);

  DailyPriceEntry price(double? close, {int daysAgo = 0}) => DailyPriceEntry(
    symbol: '2330',
    date: defaultDate.subtract(Duration(days: daysAgo)),
    open: close,
    high: close,
    low: close,
    close: close,
    volume: 50000,
  );

  group('calculatePriceReturn（帶正負號漲跌幅）', () {
    ({String display, double? numeric, Color? color}) priceReturn(
      List<DailyPriceEntry> history,
    ) => ComparisonCalculator.calculatePriceReturn(
      {'2330': history},
      '2330',
      2,
      Brightness.light,
    );

    test('上漲帶 +', () {
      final r = priceReturn([price(500, daysAgo: 1), price(550)]);
      expect(r.display, '+10.0%');
    });

    test('平盤（0%）不帶 + 且配色中性（null）', () {
      final r = priceReturn([price(600, daysAgo: 1), price(600)]);
      expect(r.display, '0.0%', reason: '平盤不得帶 +');
      expect(r.color, isNull, reason: '平盤不著漲跌方向色');
    });

    test('微負值捨入歸零 → 0.0%（非 -0.0%）且配色中性', () {
      // (100.02 / 100 - 1) * 100 = 0.02% → 取一位小數捨入為 0.0%
      final r = priceReturn([price(100, daysAgo: 1), price(100.02)]);
      expect(r.display, '0.0%');
      expect(r.color, isNull);
    });
  });

  group('calculatePriceReturn（沒有成交的日子）', () {
    /// 跟每天都有成交的 2330 一起比時，這一檔顯示的報酬。[closes] 最後一筆是今天，
    /// null 是那天沒有成交；[missingRows] 是連那天的資料都沒有的位置（停牌）
    String shown(
      List<double?> closes,
      int tradingDays, {
      Set<int> missingRows = const {},
    }) {
      int daysAgo(int i) => closes.length - 1 - i;
      return ComparisonCalculator.calculatePriceReturn(
        {
          '2330': [
            for (var i = 0; i < closes.length; i++)
              price(600, daysAgo: daysAgo(i)),
          ],
          '1101': [
            for (final (i, close) in closes.indexed)
              if (!missingRows.contains(i)) price(close, daysAgo: daysAgo(i)),
          ],
        },
        '1101',
        tradingDays,
        Brightness.light,
      ).display;
    }

    test('最後一天沒有成交：算到最後一個收盤價', () {
      expect(shown([100, 105, 110, null], 4), '+10.0%');
    });

    test('期間第一天沒有成交：從那天之前最後一個收盤價算起', () {
      expect(shown([50, 100, null, 105, 110], 3), '+10.0%');
    });

    test('期間第一天以前都沒有收盤價：算不出來，不拿比較短的期間來充數', () {
      expect(shown([null, null, 100, 110], 3), '-');
      expect(
        shown([null, null, 100, 110], 3, missingRows: {0, 1}),
        '-',
        reason: '剛上市',
      );
    });

    test('期間第一天剛好是上市第一天：算得出來', () {
      expect(shown([null, 100, 105, 110], 3, missingRows: {0}), '+10.0%');
    });

    test('一起比的都剛上市、湊不滿這麼多個交易日：算不出來', () {
      final listedTwoDays = {
        for (final symbol in ['6599', '7762'])
          symbol: [price(100, daysAgo: 1), price(110)],
      };
      String shownFor(int tradingDays) =>
          ComparisonCalculator.calculatePriceReturn(
            listedTwoDays,
            '6599',
            tradingDays,
            Brightness.light,
          ).display;

      expect(shownFor(3), '-');
      expect(shownFor(2), '+10.0%');
    });

    test('停牌過：期間照大家的交易日算，不拿停牌前更早的日子來湊筆數', () {
      expect(
        shown(
          [50, 100, null, null, null, null, 105, 110],
          4,
          missingRows: {2, 3, 4, 5},
        ),
        '+10.0%',
      );
    });

    test('每一檔都沒有成交、但有開市的那天也算一個交易日', () {
      final r = ComparisonCalculator.calculatePriceReturn(
        {
          for (final symbol in ['2330', '1101'])
            symbol: [
              price(50, daysAgo: 3),
              price(100, daysAgo: 2),
              price(null, daysAgo: 1),
              price(110),
            ],
        },
        '1101',
        3,
        Brightness.light,
      );
      expect(r.display, '+10.0%');
    });

    test('整段期間都沒有成交：算不出來，不顯示成 0%', () {
      expect(shown([90, 100, null, null, null], 3), '-');
      expect(
        shown([90, 100, null, null, null], 3, missingRows: {2, 3, 4}),
        '-',
      );
    });

    test('只有一個或沒有收盤價：算不出來，不顯示成 0%', () {
      expect(shown([null, null, 100], 3), '-');
      expect(shown([null, null, null], 3), '-');
      expect(shown([null], 3, missingRows: {0}), '-');
    });

    test('收盤價是 0：當成沒有成交', () {
      expect(shown([100, 0, 105, 110], 3), '+10.0%');
      expect(shown([100, 110, 0], 3), '+10.0%');
    });

    test('資料不是照日期排的：照日期算', () {
      final r = ComparisonCalculator.calculatePriceReturn(
        {
          '2330': [
            price(110),
            price(100, daysAgo: 1),
            price(90, daysAgo: 2),
            price(80, daysAgo: 3),
          ],
        },
        '2330',
        2,
        Brightness.light,
      );
      expect(r.display, '+10.0%');
    });
  });

  group('aggregateInstitutionalNet（帶正負號張數）', () {
    DailyInstitutionalEntry entry() => DailyInstitutionalEntry(
      symbol: '2330',
      date: defaultDate,
      foreignNet: 0,
      investmentTrustNet: 0,
      dealerNet: 0,
    );

    test('平盤（合計捨入為 0 張）不帶 + 且配色中性（null）', () {
      // total 300 股 → /1000 四捨五入為 0 張
      final r = ComparisonCalculator.aggregateInstitutionalNet(
        [entry()],
        (e) => 300.0,
        Brightness.light,
        const Locale('zh', 'TW'),
      );
      expect(r.display, '0', reason: '0 張不得帶 +');
      expect(r.color, isNull, reason: '0 張不著漲跌方向色');
    });
  });

  group('法人近 5 日取樣（與輸入順序無關）', () {
    // DAO 依日期升冪回傳，查詢窗約 10 個日曆日、通常含 6~8 個交易日；
    // 取「前 5 筆」會拿到最舊的 5 天而不是最近 5 天。
    List<DailyInstitutionalEntry> sevenDaysAscending() => [
      for (var i = 6; i >= 0; i--)
        DailyInstitutionalEntry(
          symbol: '2330',
          date: defaultDate.subtract(Duration(days: i)),
          // 越新的日子金額越大，最近 5 天 = 3000..7000 股
          foreignNet: (7 - i) * 1000.0,
          investmentTrustNet: 0,
          dealerNet: 0,
        ),
    ];

    test('aggregateInstitutionalNet 加總最近 5 天，不是最舊 5 天', () {
      final r = ComparisonCalculator.aggregateInstitutionalNet(
        sevenDaysAscending(),
        (e) => e.foreignNet ?? 0,
        Brightness.light,
        const Locale('zh', 'TW'),
      );
      // 3000+4000+5000+6000+7000 = 25000 股；最舊 5 天會是 15000
      expect(r.numeric, 25000);
    });

    test('輸入順序反過來結果相同', () {
      final r = ComparisonCalculator.aggregateInstitutionalNet(
        sevenDaysAscending().reversed.toList(),
        (e) => e.foreignNet ?? 0,
        Brightness.light,
        const Locale('zh', 'TW'),
      );
      expect(r.numeric, 25000);
    });

    test('foreignNetRadarScore 以最近 5 天外資淨買換算 0~100', () {
      // 25000 股 / 5000 萬股滿分範圍 × 50 + 50
      final score = ComparisonCalculator.foreignNetRadarScore(
        sevenDaysAscending(),
      );
      expect(score, closeTo(25000 / 50000000 * 50 + 50, 1e-9));
    });

    test('foreignNetRadarScore 無資料回中性 50', () {
      expect(ComparisonCalculator.foreignNetRadarScore(null), 50);
      expect(ComparisonCalculator.foreignNetRadarScore(const []), 50);
    });
  });
}
