import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';

/// 最新一季財務指標：帶出那一季損益表的日期（個股頁獲利能力卡標季別用）
void main() {
  late AppDatabase db;

  Future<void> put(
    DateTime date,
    String statementType,
    String dataType,
    double? value,
  ) => db.insertFinancialData([
    FinancialDataCompanion.insert(
      symbol: '2330',
      date: date,
      statementType: statementType,
      dataType: dataType,
      value: Value(value),
    ),
  ]);

  setUp(() async {
    db = AppDatabase.forTesting();
    // financial_data 對 stock_master 有外鍵
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '2330', name: 'X', market: 'TWSE'),
    ]);
  });

  tearDown(() async => db.close());

  test('有兩季損益表 → 日期是較新那季，指標也是那季的值', () async {
    await put(DateTime(2026, 6, 30), 'INCOME', 'Revenue', 900);
    await put(DateTime(2026, 6, 30), 'INCOME', 'GrossProfit', 400);
    await put(DateTime(2026, 9, 30), 'INCOME', 'Revenue', 1000);
    await put(DateTime(2026, 9, 30), 'INCOME', 'GrossProfit', 500);

    final latest = await db.getLatestQuarterMetrics('2330');

    expect(latest.date, DateTime(2026, 9, 30));
    expect(latest.metrics, {'Revenue': 1000, 'GrossProfit': 500});
  });

  test('值是空的項目不在指標裡(不是 0)', () async {
    await put(DateTime(2026, 9, 30), 'INCOME', 'Revenue', 1000);
    await put(DateTime(2026, 9, 30), 'INCOME', 'GrossProfit', null);

    final latest = await db.getLatestQuarterMetrics('2330');

    expect(latest.metrics, {'Revenue': 1000});
  });

  test('沒有損益表 → 沒有日期、沒有指標', () async {
    await put(DateTime(2026, 9, 30), 'BALANCE', 'Equity', 5000);

    final latest = await db.getLatestQuarterMetrics('2330');

    expect(latest.date, isNull);
    expect(latest.metrics, isEmpty);
  });
}
