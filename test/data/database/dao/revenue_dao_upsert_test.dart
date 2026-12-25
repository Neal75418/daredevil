// insertMonthlyRevenue 的寫入規則：同一檔同一個月整列換成新的
//
// 月營收只有官方來源，每次寫入都帶齊所有欄位，所以空的增減率是「沒有這個數字」
// （官方沒有，或存檔前刻意留空），不是「這次沒抓到」——舊值留著就是錯的。
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting();
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '2330', name: '台積電', market: 'TWSE'),
    ]);
  });

  tearDown(() => db.close());

  MonthlyRevenueCompanion rev({
    double revenue = 100000,
    double? mom,
    double? yoy,
    double? ytd,
  }) => MonthlyRevenueCompanion.insert(
    symbol: '2330',
    date: DateTime(2026, 3),
    revenueYear: 2026,
    revenueMonth: 3,
    revenue: revenue,
    momGrowth: Value(mom),
    yoyGrowth: Value(yoy),
    ytdYoyGrowth: Value(ytd),
  );

  Future<MonthlyRevenueEntry> stored() async =>
      (await db.getMonthlyRevenueHistory(
        '2330',
        startDate: DateTime(2025, 1),
      )).single;

  test('新的值蓋掉舊的', () async {
    await db.insertMonthlyRevenue([rev(mom: 5, yoy: 30, ytd: 20)]);
    await db.insertMonthlyRevenue([
      rev(revenue: 100500, mom: 6, yoy: 31, ytd: 21),
    ]);

    final row = await stored();
    expect(
      (row.revenue, row.momGrowth, row.yoyGrowth, row.ytdYoyGrowth),
      (100500, 6, 31, 21),
    );
  });

  test('更正後沒有增減率 → 舊的增減率不留著', () async {
    await db.insertMonthlyRevenue([rev(mom: 5, yoy: 30, ytd: 20)]);
    await db.insertMonthlyRevenue([rev(revenue: -500)]);

    final row = await stored();
    expect(
      (row.revenue, row.momGrowth, row.yoyGrowth, row.ytdYoyGrowth),
      (-500, null, null, null),
    );
  });
}
