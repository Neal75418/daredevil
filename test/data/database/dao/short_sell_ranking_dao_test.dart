import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/data/database/app_database.dart';

/// 融券增加排行的查詢：上市、上櫃一起，依融券餘額比前一交易日多幾張排
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.forTesting());
  tearDown(() => db.close());

  const stocks = {
    '8299': ('群聯', MarketCode.tpex),
    '6182': ('合晶', MarketCode.tpex),
    '3260': ('威剛', MarketCode.tpex),
    '8926': ('台汽電', MarketCode.twse),
    '2471': ('資通', MarketCode.twse),
    '1802': ('台玻', MarketCode.twse),
  };

  final wed = DateTime(2026, 12, 30);
  final thu = DateTime(2026, 12, 31);
  final mon = DateTime(2027, 1, 4);

  Future<void> addStock(
    String symbol,
    String name,
    String market, {
    bool isActive = true,
  }) => db.upsertStocks([
    StockMasterCompanion.insert(
      symbol: symbol,
      name: name,
      market: market,
      isActive: Value(isActive),
    ),
  ]);

  Future<void> seedPrices(DateTime day, Iterable<String> symbols) =>
      db.insertPrices([
        for (final s in symbols)
          DailyPriceCompanion.insert(
            symbol: s,
            date: day,
            close: const Value(100),
          ),
      ]);

  /// 一天的行情與融資融券。[short] 是各檔的融券餘額，沒寫到的是 100 張；
  /// [without] 的沒有融資融券列
  Future<void> seedDay(
    DateTime day, {
    Map<String, double> short = const {},
    Set<String> without = const {},
    Map<String, ({double sell, double cover})> flow = const {},
  }) async {
    final symbols = {...stocks.keys, ...short.keys};
    await seedPrices(day, symbols);
    await db.insertMarginTradingData([
      for (final (i, s) in symbols.indexed)
        if (!without.contains(s))
          MarginTradingCompanion.insert(
            symbol: s,
            date: day,
            // 融資每天大增、各檔不同：拿錯欄位時名次與數字都會不一樣
            marginBalance: Value(day.day * 1000.0 * (i + 1)),
            shortBalance: Value(short[s] ?? 100),
            shortSell: Value(flow[s]?.sell ?? 0),
            shortBuy: Value(flow[s]?.cover ?? 0),
          ),
    ]);
  }

  Set<String> of(String market) => {
    for (final MapEntry(:key, :value) in stocks.entries)
      if (value.$2 == market) key,
  };

  setUp(() async {
    for (final MapEntry(key: symbol, value: (name, market)) in stocks.entries) {
      await addStock(symbol, name, market);
    }
  });

  Future<List<(String, String, double, double)>> rows({int limit = 50}) async =>
      [
        for (final r in (await db.getShortSellRanking(limit: limit))!.rows)
          (r.symbol, r.name, r.balance, r.change),
      ];

  test('兩個市場一起排，依融券餘額增加的張數由多到少；沒增加的不列', () async {
    await seedDay(
      wed,
      short: {'8299': 392, '6182': 443, '8926': 1252, '1802': 900},
    );
    await seedDay(
      thu,
      short: {'8299': 1428, '6182': 984, '8926': 1830, '1802': 200},
    );

    expect(await rows(), [
      ('8299', '群聯', 1428.0, 1036.0),
      ('8926', '台汽電', 1830.0, 578.0),
      ('6182', '合晶', 984.0, 541.0),
    ]);
    expect((await db.getShortSellRanking())!.date, thu);
  });

  test('增減看餘額，不是賣出減回補：現券償還也會讓餘額變少', () async {
    await seedDay(wed, short: {'3260': 4675, '8299': 729});
    // 櫃買 12/31：威剛賣出 147、回補 65，另有現券償還 217
    await seedDay(
      thu,
      short: {'3260': 4540, '8299': 928},
      flow: {'3260': (sell: 147, cover: 65), '8299': (sell: 204, cover: 0)},
    );

    expect(await rows(), [('8299', '群聯', 928.0, 199.0)]);
  });

  test('增加一樣多的依代號排，只取前幾名', () async {
    await seedDay(wed);
    await seedDay(
      thu,
      short: {'8926': 150, '6182': 150, '2471': 150, '8299': 101},
    );

    expect((await rows()).map((r) => r.$1), ['2471', '6182', '8926', '8299']);
    expect((await rows(limit: 2)).map((r) => r.$1), ['2471', '6182']);
  });

  test('ETF、停用的股票不列', () async {
    await addStock('00632R', '元大台灣50反1', MarketCode.twse);
    await addStock('4991', '停用', MarketCode.tpex, isActive: false);
    await seedDay(wed, short: {'00632R': 0, '4991': 0});
    await seedDay(thu, short: {'00632R': 9000, '4991': 8000, '8299': 130});

    expect((await rows()).map((r) => r.$1), ['8299']);
  });

  test('前一交易日沒有列的不列：不知道增加多少', () async {
    await seedDay(wed, without: {'6182'});
    await seedDay(thu, short: {'6182': 5000, '8299': 130});

    expect((await rows()).map((r) => r.$1), ['8299']);
  });

  test('隔著週末與元旦也算前一交易日', () async {
    await seedDay(thu);
    await seedDay(mon, short: {'8299': 130});

    expect((await db.getShortSellRanking())!.date, mon);
    expect(await rows(), [('8299', '群聯', 130.0, 30.0)]);
  });

  for (final market in [MarketCode.twse, MarketCode.tpex]) {
    group('$market 缺資料', () {
      test('最新那天還沒到 → 用前一天的排行，日期也是前一天', () async {
        final tue = DateTime(2026, 12, 29);
        // 更早與更晚的日子都有高有低：混進任何一天都會多出列或改變張數
        await seedDay(
          tue,
          short: {for (final s in stocks.keys) s: 1, '6182': 900, '2471': 900},
        );
        await seedDay(wed);
        await seedDay(thu, short: {'8299': 130, '8926': 120});
        await seedDay(
          mon,
          short: {
            '8299': 999,
            '8926': 999,
            for (final s in ['6182', '3260', '2471', '1802']) s: 5,
          },
          without: of(market),
        );

        expect((await db.getShortSellRanking())!.date, thu);
        expect(await rows(), [
          ('8299', '群聯', 130.0, 30.0),
          ('8926', '台汽電', 120.0, 20.0),
        ]);
      });

      test('只有零星一檔（換市場那天）也算還沒到', () async {
        await seedDay(wed);
        await seedDay(thu, short: {'8299': 130});
        await seedDay(
          mon,
          short: {'8299': 999},
          without: of(market).skip(1).toSet(),
        );

        expect((await db.getShortSellRanking())!.date, thu);
      });

      test('最新那天連行情都沒有 → 也算還沒到', () async {
        final arrived = stocks.keys.toSet().difference(of(market));
        await seedDay(wed);
        await seedDay(thu, short: {'8299': 130});
        await seedPrices(mon, arrived);
        await db.insertMarginTradingData([
          for (final s in arrived)
            MarginTradingCompanion.insert(
              symbol: s,
              date: mon,
              shortBalance: const Value(999),
            ),
        ]);

        expect((await db.getShortSellRanking())!.date, thu);
      });

      test('前一交易日缺 → 不把兩天的變化算成一天', () async {
        final tue = DateTime(2026, 12, 29);
        await seedDay(tue);
        await seedDay(wed, short: {'8299': 130});
        await seedDay(thu, short: {'8299': 500}, without: of(market));
        await seedDay(mon, short: {'8299': 999});

        expect((await db.getShortSellRanking())!.date, wed);
        expect(await rows(), [('8299', '群聯', 130.0, 30.0)]);
      });
    });
  }

  test('前一交易日整天沒有融資融券（只有行情）→ 不跳過它去比更早的', () async {
    final tue = DateTime(2026, 12, 29);
    await seedDay(tue);
    await seedDay(wed, short: {'8299': 130});
    await seedPrices(thu, stocks.keys);
    await seedDay(mon, short: {'8299': 999});

    expect((await db.getShortSellRanking())!.date, wed);
  });

  test('行情已經有新的一天、融資融券還沒到 → 用融資融券最新那天', () async {
    await seedDay(wed);
    await seedDay(thu, short: {'8299': 130});
    await seedPrices(mon, stocks.keys);

    expect((await db.getShortSellRanking())!.date, thu);
  });

  test('春節長假後第一天也找得到前一交易日', () async {
    await seedDay(DateTime(2026, 2, 11));
    await seedDay(DateTime(2026, 2, 23), short: {'8299': 130});

    expect((await db.getShortSellRanking())!.date, DateTime(2026, 2, 23));
  });

  test('沒有資料、只有一天 → null', () async {
    expect(await db.getShortSellRanking(), isNull);
    await seedDay(thu);
    expect(await db.getShortSellRanking(), isNull);
  });

  test('兩天都齊但沒有一檔增加 → 有日期、沒有列', () async {
    await seedDay(wed);
    await seedDay(thu);

    final ranking = (await db.getShortSellRanking())!;
    expect(ranking.date, thu);
    expect(ranking.rows, isEmpty);
  });
}
