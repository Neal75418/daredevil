// 營收年增提醒（UserDao.checkAlerts 的 REVENUE_YOY_SURGE）：只看最新一個月
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/data/database/app_database.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting();
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '6001', name: '甲', market: 'TPEx'),
    ]);
    await db.createPriceAlert(
      symbol: '6001',
      alertType: 'REVENUE_YOY_SURGE',
      targetValue: 30,
    );
  });

  tearDown(() => db.close());

  /// 年增率，由新到舊，從上個月開始
  Future<void> revenues(List<double?> yoyGrowths) {
    final now = DeviceTime.now();
    return db.insertMonthlyRevenue([
      for (final (index, yoy) in yoyGrowths.indexed)
        () {
          final month = DateTime(now.year, now.month - 1 - index);
          return MonthlyRevenueCompanion.insert(
            symbol: '6001',
            date: month,
            revenueYear: month.year,
            revenueMonth: month.month,
            revenue: 100,
            yoyGrowth: Value(yoy),
          );
        }(),
    ]);
  }

  Future<int> triggered() async =>
      (await db.checkAlerts({'6001': 10}, {'6001': 0})).length;

  test('最新一個月達到門檻：觸發', () async {
    await revenues([50, 1]);
    expect(await triggered(), 1);
  });

  test('只有前一個月達到門檻：不觸發', () async {
    await revenues([1, 200]);
    expect(await triggered(), 0);
  });

  test('最新一個月沒有年增率：不拿前一個月的來判斷', () async {
    await revenues([null, 200]);
    expect(await triggered(), 0);
  });
}
