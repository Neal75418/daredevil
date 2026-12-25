import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/data/database/app_database.dart';

void main() {
  test('countValuationsByDateAndMarket 只數指定那天、那個市場', () async {
    final db = AppDatabase.forTesting();
    addTearDown(db.close);
    final day = DateTime(2024, 1, 3);
    await db.upsertStocks([
      for (final (symbol, market) in const [
        ('1101', MarketCode.twse),
        ('1102', MarketCode.twse),
        ('6101', MarketCode.tpex),
      ])
        StockMasterCompanion.insert(
          symbol: symbol,
          name: symbol,
          market: market,
        ),
    ]);
    await db.insertValuationData([
      for (final (symbol, date) in [
        ('1101', day),
        ('1102', day),
        ('6101', day),
        ('6101', DateTime(2024, 1, 2)),
      ])
        StockValuationCompanion.insert(symbol: symbol, date: date),
    ]);

    expect(await db.countValuationsByDateAndMarket(day, MarketCode.twse), 2);
    expect(await db.countValuationsByDateAndMarket(day, MarketCode.tpex), 1);
  });
}
