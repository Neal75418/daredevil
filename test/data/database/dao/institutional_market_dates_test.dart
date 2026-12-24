import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';

/// 各市場有法人列的日期：補零時「市場當天有資料」的依據。
///
/// 市場取自 `stock_master.market`，已下市的股票也算；回傳的日期是本地午夜。
void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting();
  });

  tearDown(() async {
    await db.close();
  });

  final d1 = DateTime(2026, 7, 20);
  final d2 = DateTime(2026, 7, 21);
  final d3 = DateTime(2026, 7, 22);
  final d4 = DateTime(2026, 7, 23);
  final d5 = DateTime(2026, 7, 24);

  Future<void> seedStocks() async {
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '2330', name: '上市股', market: 'TWSE'),
      StockMasterCompanion.insert(symbol: '2331', name: '上櫃股', market: 'TPEx'),
      StockMasterCompanion.insert(
        symbol: '2332',
        name: '已下市',
        market: 'TWSE',
        isActive: const Value(false),
      ),
    ]);
  }

  Future<void> seedInst(String symbol, DateTime date) async {
    await db.insertInstitutionalData([
      DailyInstitutionalCompanion.insert(
        symbol: symbol,
        date: date,
        foreignNet: const Value(1000),
      ),
    ]);
  }

  test('分市場回傳有法人列的日期', () async {
    await seedStocks();
    await seedInst('2330', d1);
    await seedInst('2331', d2);

    final dates = await db.getInstitutionalMarketDates(startDate: d1);

    expect(dates, {
      'TWSE': {d1},
      'TPEx': {d2},
    });
    for (final d in dates.values.expand((s) => s)) {
      expect(d.isUtc, isFalse);
      expect(d.hour, 0);
    }
  });

  group('上櫃轉上市當天：上櫃的表帶進一檔主檔已是上市的股票', () {
    Future<void> seedPrices(DateTime date) => db.insertPrices([
      for (final s in ['2330', '2331', '2333', '2334'])
        DailyPriceCompanion.insert(
          symbol: s,
          date: date,
          close: const Value(100),
        ),
    ]);

    setUp(() async {
      await seedStocks();
      await db.upsertStocks([
        for (final s in ['2333', '2334'])
          StockMasterCompanion.insert(symbol: s, name: s, market: 'TWSE'),
      ]);
      await seedPrices(d1);
      await seedInst('2331', d1);
      await seedInst('2330', d1);
    });

    test('最新那天：上市還沒到，不算有資料', () async {
      final dates = await db.getInstitutionalMarketDates(startDate: d1);

      expect(dates['TPEx'], {d1});
      expect(dates['TWSE'] ?? const <DateTime>{}, isEmpty);
    });

    test('更早的日子照舊只看有沒有列', () async {
      await seedPrices(d2);
      for (final s in ['2330', '2331', '2333', '2334']) {
        await seedInst(s, d2);
      }

      final dates = await db.getInstitutionalMarketDates(startDate: d1);

      expect(dates, {
        'TWSE': {d1, d2},
        'TPEx': {d1, d2},
      });
    });
  });

  test('已下市股票的列算進它的市場', () async {
    await seedStocks();
    await seedInst('2332', d3);

    final dates = await db.getInstitutionalMarketDates(startDate: d1);

    expect(dates['TWSE'], {d3});
  });

  test('兩端都含', () async {
    await seedStocks();
    await seedInst('2330', d1);
    await seedInst('2330', d2);
    await seedInst('2330', d5);
    // 終點當天、非午夜、那個市場那天唯一的一列
    await seedInst('2331', DateTime(2026, 7, 23, 9));

    final dates = await db.getInstitutionalMarketDates(
      startDate: d2,
      endDate: d4,
    );

    expect(dates, {
      'TWSE': {d2},
      'TPEx': {d4},
    });
  });

  test('日期照存的前 10 碼算，不先換成 UTC', () async {
    await seedStocks();
    // 直接寫台北機器存的文字：CI 跑在 UTC，用 DateTime 寫入的是 +00:00，
    // 測不到「先換成 UTC 再取日期」（date()／strftime）的回歸
    await db.customStatement(
      'INSERT INTO daily_institutional (symbol, date, foreign_net) '
      "VALUES ('2330', '2026-07-21T00:00:00.000 +08:00', 1000)",
    );

    final dates = await db.getInstitutionalMarketDates(startDate: d1);

    expect(dates, {
      'TWSE': {d2},
    });
  });

  test('沒給 endDate 就沒有上界', () async {
    await seedStocks();
    await seedInst('2330', d1);
    await seedInst('2330', d5);

    final dates = await db.getInstitutionalMarketDates(startDate: d2);

    expect(dates, {
      'TWSE': {d5},
    });
  });
}
