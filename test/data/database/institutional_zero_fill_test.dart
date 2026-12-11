// 法人「沒有列＝三方都是 0」的共用補零函式
//
// 規則（畫面讀取端用；評分另外傳自己的交易日與市場日期）：
// - 這檔當天有成交、所屬市場當天有法人列、這檔那天沒列 → 補一列 0
// - 沒有價格列、收盤價空值、市場當天沒資料、窗外的日子 → 不補
// - 窗內一列都沒有、查不到市場 → 不補
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/institutional_zero_fill.dart';

final _d1 = DateTime(2026, 7, 20);
final _d2 = DateTime(2026, 7, 21);
final _d3 = DateTime(2026, 7, 22);
final _d4 = DateTime(2026, 7, 23);
final _d5 = DateTime(2026, 7, 24);

DailyInstitutionalEntry _inst(String symbol, DateTime date, double foreign) =>
    DailyInstitutionalEntry(
      symbol: symbol,
      date: date,
      foreignNet: foreign,
      investmentTrustNet: 100,
      dealerNet: -50,
      dealerSelfNet: -10,
    );

DailyPriceEntry _price(String symbol, DateTime date, {double? close = 50}) =>
    DailyPriceEntry(symbol: symbol, date: date, close: close, volume: 1000);

List<DateTime> _dates(List<DailyInstitutionalEntry> rows) => [
  for (final r in rows) r.date,
];

void main() {
  group('tradedDates', () {
    test('只挑收盤價不是空值的列，日期原樣、照輸入順序', () {
      final noon = DateTime(2026, 7, 22, 9);
      final dates = InstitutionalZeroFill.tradedDates([
        _price('2330', _d1),
        _price('2330', _d2, close: null),
        _price('2330', noon),
      ]);
      expect(dates, [_d1, noon]);
    });
  });

  group('forSymbol', () {
    test('中間一天沒列、市場當天有資料 → 補一列 0', () {
      final rows = [_inst('2330', _d1, 1000), _inst('2330', _d3, 1000)];
      final filled = InstitutionalZeroFill.forSymbol(
        rows,
        tradingDays: [_d1, _d2, _d3],
        coveredDays: {_d1, _d2, _d3},
      );

      expect(_dates(filled), [_d1, _d2, _d3]);
      final gap = filled[1];
      expect(gap.symbol, '2330');
      expect(gap.foreignNet, 0);
      expect(gap.investmentTrustNet, 0);
      expect(gap.dealerNet, 0);
      expect(gap.dealerSelfNet, isNull);
    });

    test('沒有價格列的日子不補', () {
      final rows = [_inst('2330', _d1, 1000), _inst('2330', _d3, 1000)];
      final filled = InstitutionalZeroFill.forSymbol(
        rows,
        tradingDays: [_d1, _d3],
        coveredDays: {_d1, _d2, _d3},
      );
      expect(_dates(filled), [_d1, _d3]);
    });

    test('收盤價空值的日子不補（交易日由 tradedDates 挑）', () {
      final rows = [_inst('2330', _d1, 1000), _inst('2330', _d3, 1000)];
      final filled = InstitutionalZeroFill.forSymbol(
        rows,
        tradingDays: InstitutionalZeroFill.tradedDates([
          _price('2330', _d1),
          _price('2330', _d2, close: null),
          _price('2330', _d3),
        ]),
        coveredDays: {_d1, _d2, _d3},
      );
      expect(_dates(filled), [_d1, _d3]);
    });

    test('市場當天沒資料 → 不補', () {
      final rows = [_inst('2330', _d1, 1000), _inst('2330', _d3, 1000)];
      final filled = InstitutionalZeroFill.forSymbol(
        rows,
        tradingDays: [_d1, _d2, _d3],
        coveredDays: {_d1, _d3},
      );
      expect(_dates(filled), [_d1, _d3]);
    });

    test('窗內一列都沒有 → 回空清單', () {
      final filled = InstitutionalZeroFill.forSymbol(
        const [],
        tradingDays: [_d1, _d2],
        coveredDays: {_d1, _d2},
      );
      expect(filled, isEmpty);
    });

    test('from 之前、to 之後的價格日不補', () {
      final rows = [_inst('2330', _d3, 1000)];
      final filled = InstitutionalZeroFill.forSymbol(
        rows,
        tradingDays: [_d1, _d2, _d3, _d4, _d5],
        coveredDays: {_d1, _d2, _d3, _d4, _d5},
        from: _d2,
        to: _d4,
      );
      expect(_dates(filled), [_d2, _d3, _d4]);
    });

    test('from／to 以正規化後的日期比、兩端都含', () {
      final rows = [_inst('2330', _d3, 1000)];
      final filled = InstitutionalZeroFill.forSymbol(
        rows,
        tradingDays: [DateTime(2026, 7, 21, 9), DateTime(2026, 7, 23, 9)],
        coveredDays: {_d2, _d4},
        from: DateTime(2026, 7, 21, 12),
        to: _d4,
      );
      expect(_dates(filled), [
        DateTime(2026, 7, 21, 9),
        _d3,
        DateTime(2026, 7, 23, 9),
      ]);
    });

    test('同一天兩筆價格列 → 只補一列', () {
      final rows = [_inst('2330', _d1, 1000)];
      final filled = InstitutionalZeroFill.forSymbol(
        rows,
        tradingDays: [_d2, DateTime(2026, 7, 21, 9)],
        coveredDays: {_d1, _d2},
      );
      expect(_dates(filled), [_d1, _d2]);
    });

    test('非本地午夜的價格日期 → 照正規化後的日期補，補出的列用原本的日期', () {
      final rows = [_inst('2330', _d1, 1000)];
      final noon = DateTime(2026, 7, 21, 9);
      final filled = InstitutionalZeroFill.forSymbol(
        rows,
        tradingDays: [noon],
        coveredDays: {_d2},
      );
      expect(_dates(filled), [_d1, noon]);
    });

    test('跟真實列同一天、時間不同的價格列 → 不補', () {
      final rows = [_inst('2330', _d1, 1000), _inst('2330', _d2, 1000)];
      final filled = InstitutionalZeroFill.forSymbol(
        rows,
        tradingDays: [DateTime(2026, 7, 21, 9)],
        coveredDays: {_d1, _d2},
      );
      expect(identical(filled, rows), isTrue);
    });

    test('跨年的同月同日不算同一天', () {
      final rows = [_inst('2330', DateTime(2025, 7, 21), 1000)];
      final filled = InstitutionalZeroFill.forSymbol(
        rows,
        tradingDays: [_d2],
        coveredDays: {_d2},
      );
      expect(_dates(filled), [DateTime(2025, 7, 21), _d2]);
    });

    test('沒補時回傳原清單', () {
      final rows = [_inst('2330', _d1, 1000), _inst('2330', _d2, 1000)];
      final filled = InstitutionalZeroFill.forSymbol(
        rows,
        tradingDays: [_d1, _d2],
        coveredDays: {_d1, _d2},
      );
      expect(identical(filled, rows), isTrue);
    });

    test('有補時依日期升冪', () {
      final rows = [_inst('2330', _d2, 1000), _inst('2330', _d4, 1000)];
      final filled = InstitutionalZeroFill.forSymbol(
        rows,
        tradingDays: [_d5, _d3, _d1],
        coveredDays: {_d1, _d2, _d3, _d4, _d5},
      );
      expect(_dates(filled), [_d1, _d2, _d3, _d4, _d5]);
    });
  });

  group('DayKeyCache', () {
    test('同一瞬間的本地與 UTC 物件各用自己的年月日', () {
      final local = DateTime(2026, 7, 21);
      final utc = local.toUtc();
      final cache = DayKeyCache();
      expect(cache.of(local), 20260721);
      // 本地不是 UTC 的機器上，這個瞬間的 UTC 日期是 7/20
      expect(cache.of(utc), utc.year * 10000 + utc.month * 100 + utc.day);
    });

    test('多檔共用一個快取，結果與各自建快取相同', () {
      final cache = DayKeyCache();
      final a = [_inst('2330', _d1, 1000), _inst('2330', _d3, 1000)];
      final b = [_inst('2331', DateTime(2026, 7, 21, 9), 1000)];
      final tradingDays = [_d1, _d2, _d3, DateTime(2026, 7, 22, 9)];
      final covered = {_d1, _d2, _d3};

      for (final rows in [a, b]) {
        expect(
          _dates(
            InstitutionalZeroFill.forSymbol(
              rows,
              tradingDays: tradingDays,
              coveredDays: covered,
              dayKeys: cache,
            ),
          ),
          _dates(
            InstitutionalZeroFill.forSymbol(
              rows,
              tradingDays: tradingDays,
              coveredDays: covered,
            ),
          ),
        );
      }
    });
  });

  group('byMarket', () {
    test('中間一天沒列、市場當天有資料 → 補一列 0', () {
      final filled = InstitutionalZeroFill.byMarket(
        {
          '2330': [_inst('2330', _d1, 1000), _inst('2330', _d3, 1000)],
        },
        pricesBySymbol: {
          '2330': [
            _price('2330', _d1),
            _price('2330', _d2),
            _price('2330', _d3),
          ],
        },
        marketBySymbol: {'2330': 'TWSE'},
        marketDates: {
          'TWSE': {_d1, _d2, _d3},
        },
      );
      expect(_dates(filled['2330']!), [_d1, _d2, _d3]);
      expect(filled['2330']![1].foreignNet, 0);
    });

    test('沒有價格列的日子不補', () {
      final filled = InstitutionalZeroFill.byMarket(
        {
          '2330': [_inst('2330', _d1, 1000), _inst('2330', _d3, 1000)],
        },
        pricesBySymbol: {
          '2330': [_price('2330', _d1), _price('2330', _d3)],
        },
        marketBySymbol: {'2330': 'TWSE'},
        marketDates: {
          'TWSE': {_d1, _d2, _d3},
        },
      );
      expect(_dates(filled['2330']!), [_d1, _d3]);
    });

    test('收盤價空值的日子不補', () {
      final filled = InstitutionalZeroFill.byMarket(
        {
          '2330': [_inst('2330', _d1, 1000), _inst('2330', _d3, 1000)],
        },
        pricesBySymbol: {
          '2330': [
            _price('2330', _d1),
            _price('2330', _d2, close: null),
            _price('2330', _d3),
          ],
        },
        marketBySymbol: {'2330': 'TWSE'},
        marketDates: {
          'TWSE': {_d1, _d2, _d3},
        },
      );
      expect(_dates(filled['2330']!), [_d1, _d3]);
    });

    test('市場當天沒資料 → 不補', () {
      final filled = InstitutionalZeroFill.byMarket(
        {
          '2330': [_inst('2330', _d1, 1000), _inst('2330', _d3, 1000)],
        },
        pricesBySymbol: {
          '2330': [
            _price('2330', _d1),
            _price('2330', _d2),
            _price('2330', _d3),
          ],
        },
        marketBySymbol: {'2330': 'TWSE'},
        marketDates: {
          'TWSE': {_d1, _d3},
        },
      );
      expect(_dates(filled['2330']!), [_d1, _d3]);
    });

    test('窗內一列都沒有 → 結果沒有這檔', () {
      final filled = InstitutionalZeroFill.byMarket(
        {
          '2331': [_inst('2331', _d1, 1000)],
        },
        pricesBySymbol: {
          '2330': [_price('2330', _d1), _price('2330', _d2)],
          '2331': [_price('2331', _d1)],
        },
        marketBySymbol: {'2330': 'TWSE', '2331': 'TWSE'},
        marketDates: {
          'TWSE': {_d1, _d2},
        },
      );
      expect(filled.containsKey('2330'), isFalse);
    });

    test('只有上櫃到了 → 上市股不補、上櫃股補', () {
      final filled = InstitutionalZeroFill.byMarket(
        {
          '2330': [_inst('2330', _d1, 1000)],
          '2331': [_inst('2331', _d1, 1000)],
        },
        pricesBySymbol: {
          '2330': [_price('2330', _d1), _price('2330', _d3)],
          '2331': [_price('2331', _d1), _price('2331', _d3)],
        },
        marketBySymbol: {'2330': 'TWSE', '2331': 'TPEx'},
        marketDates: {
          'TPEx': {_d3},
        },
      );
      expect(_dates(filled['2330']!), [_d1]);
      expect(_dates(filled['2331']!), [_d1, _d3]);
    });

    test('from 之前、to 之後的價格日不補', () {
      final filled = InstitutionalZeroFill.byMarket(
        {
          '2330': [_inst('2330', _d3, 1000)],
        },
        pricesBySymbol: {
          '2330': [
            for (final d in [_d1, _d2, _d3, _d4, _d5]) _price('2330', d),
          ],
        },
        marketBySymbol: {'2330': 'TWSE'},
        marketDates: {
          'TWSE': {_d1, _d2, _d3, _d4, _d5},
        },
        from: _d2,
        to: _d4,
      );
      expect(_dates(filled['2330']!), [_d2, _d3, _d4]);
    });

    test('查不到市場 → 不補', () {
      final rows = [_inst('2330', _d1, 1000)];
      final filled = InstitutionalZeroFill.byMarket(
        {'2330': rows},
        pricesBySymbol: {
          '2330': [_price('2330', _d1), _price('2330', _d2)],
        },
        marketBySymbol: const {},
        marketDates: {
          'TWSE': {_d1, _d2},
          'TPEx': {_d1, _d2},
        },
      );
      expect(_dates(filled['2330']!), [_d1]);
    });

    test('同一天兩筆價格列 → 只補一列', () {
      final filled = InstitutionalZeroFill.byMarket(
        {
          '2330': [_inst('2330', _d1, 1000)],
        },
        pricesBySymbol: {
          '2330': [
            _price('2330', _d2),
            _price('2330', DateTime(2026, 7, 21, 9)),
          ],
        },
        marketBySymbol: {'2330': 'TWSE'},
        marketDates: {
          'TWSE': {_d1, _d2},
        },
      );
      expect(_dates(filled['2330']!), [_d1, _d2]);
    });

    test('非本地午夜的價格日期 → 補出的列用原本的日期', () {
      final noon = DateTime(2026, 7, 21, 9);
      final filled = InstitutionalZeroFill.byMarket(
        {
          '2330': [_inst('2330', _d1, 1000)],
        },
        pricesBySymbol: {
          '2330': [_price('2330', noon)],
        },
        marketBySymbol: {'2330': 'TWSE'},
        marketDates: {
          'TWSE': {_d2},
        },
      );
      expect(_dates(filled['2330']!), [_d1, noon]);
    });

    test('跟真實列同一天、時間不同的價格列 → 不補', () {
      final filled = InstitutionalZeroFill.byMarket(
        {
          '2330': [_inst('2330', _d1, 1000), _inst('2330', _d2, 1000)],
        },
        pricesBySymbol: {
          '2330': [_price('2330', DateTime(2026, 7, 21, 9))],
        },
        marketBySymbol: {'2330': 'TWSE'},
        marketDates: {
          'TWSE': {_d1, _d2},
        },
      );
      expect(_dates(filled['2330']!), [_d1, _d2]);
    });
  });
}
