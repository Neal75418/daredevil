// 董監訊號用的批次查詢（getRecentInsiderHoldingsBatch）：只回出表日期不晚於
// 評分日、資料月序不早於下限的列，每檔依資料月升冪。
import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/insider_shares.dart';
import 'package:daredevil/data/database/app_database.dart';

void main() {
  late AppDatabase db;
  final asOf = DateTime(2026, 12, 10);

  setUp(() async {
    db = AppDatabase.forTesting();
    for (final symbol in const ['2330', '2331']) {
      await db
          .into(db.stockMaster)
          .insert(
            StockMasterCompanion.insert(
              symbol: symbol,
              name: 'S$symbol',
              market: 'TWSE',
            ),
          );
    }
    Future<void> seed(String symbol, int month, DateTime date) => db
        .into(db.insiderHolding)
        .insert(
          InsiderHoldingCompanion.insert(
            symbol: symbol,
            dataYear: 2026,
            dataMonth: month,
            date: date,
            sharesChange: Value(-month.toDouble()),
          ),
        );
    // 故意亂序寫入
    await seed('2330', 10, DateTime(2026, 11, 20));
    await seed('2330', 7, DateTime(2026, 8, 20));
    await seed('2330', 9, DateTime(2026, 10, 20));
    await seed('2330', 11, DateTime(2026, 12, 16)); // 評分日之後才公布
    await seed('2330', 8, DateTime(2026, 9, 18));
    await seed('2331', 11, DateTime(2026, 12, 10)); // 剛好是評分日
  });

  tearDown(() => db.close());

  test('只回出表日期 ≤ 評分日、資料月序 ≥ 下限的列，每檔依資料月升冪', () async {
    final result = await db.getRecentInsiderHoldingsBatch(
      ['2330', '2331'],
      asOf: asOf,
      fromDataMonthIndex: insiderMonthIndex(2026, 8),
    );

    expect(result.keys, unorderedEquals(['2330', '2331']));
    expect([for (final r in result['2330']!) r.dataMonth], [8, 9, 10]);
    expect([for (final r in result['2331']!) r.dataMonth], [11]);
  });

  test('沒列的代號不回', () async {
    final result = await db.getRecentInsiderHoldingsBatch(
      ['2331'],
      asOf: asOf,
      fromDataMonthIndex: insiderMonthIndex(2026, 8),
    );

    expect(result.keys, ['2331']);
  });

  test('symbols 是空的 → 空 map', () async {
    final result = await db.getRecentInsiderHoldingsBatch(
      [],
      asOf: asOf,
      fromDataMonthIndex: insiderMonthIndex(2026, 8),
    );

    expect(result, isEmpty);
  });
}
