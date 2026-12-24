import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/data/database/app_database.dart';

/// 某日哪個市場的法人還沒到（今日訊號、掃描頁、收盤摘要共用的判斷）
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.forTesting());
  tearDown(() => db.close());

  final day = DateTime(2026, 11, 19);
  final prevDay = DateTime(2026, 11, 18);

  const twse = ['1101', '1102', '1103', '1104'];
  const tpex = ['6101', '6102', '6103', '6104'];

  Future<void> seedStocks() => db.upsertStocks([
    for (final s in twse)
      StockMasterCompanion.insert(symbol: s, name: s, market: MarketCode.twse),
    for (final s in tpex)
      StockMasterCompanion.insert(symbol: s, name: s, market: MarketCode.tpex),
  ]);

  Future<void> seedPrices(List<String> symbols, DateTime date) =>
      db.insertPrices([
        for (final s in symbols)
          DailyPriceCompanion.insert(
            symbol: s,
            date: date,
            close: const Value(100),
          ),
      ]);

  Future<void> seedInstitutional(List<String> symbols, DateTime date) =>
      db.insertInstitutionalData([
        for (final s in symbols)
          DailyInstitutionalCompanion.insert(
            symbol: s,
            date: date,
            foreignNet: const Value(1),
          ),
      ]);

  setUp(() async {
    await seedStocks();
    await seedPrices([...twse, ...tpex], day);
    await seedPrices([...twse, ...tpex], prevDay);
    // 前一天兩個市場都到了：每一條都要確認看的是指定那天
    await seedInstitutional([...twse, ...tpex], prevDay);
  });

  test('countInstitutionalByDateAndMarket 只數指定那天、那個市場', () async {
    await seedInstitutional(['1101', '6101', '6102'], day);
    Future<int> count(String market) =>
        db.countInstitutionalByDateAndMarket(day, market);
    expect(await count(MarketCode.twse), 1);
    expect(await count(MarketCode.tpex), 2);
  });

  test('兩個市場都到了 → 空集合', () async {
    await seedInstitutional([...twse, ...tpex], day);
    expect(await db.getInstitutionalPendingMarkets(day), isEmpty);
  });

  test('只有上櫃到了（15:30 那輪）→ 上市未到；看前一天則都到了', () async {
    await seedInstitutional(tpex, day);
    expect(await db.getInstitutionalPendingMarkets(day), {MarketCode.twse});
    expect(await db.getInstitutionalPendingMarkets(prevDay), isEmpty);
  });

  test('前後天的列都不算', () async {
    final nextDay = DateTime(2026, 11, 20);
    await seedInstitutional(tpex, day);
    await seedInstitutional([...twse, ...tpex], nextDay);
    expect(await db.getInstitutionalPendingMarkets(day), {MarketCode.twse});

    // 價格也只算當天：前一天、隔天的價格不能把分母灌大
    await seedInstitutional(twse.take(2).toList(), day);
    await seedPrices([...twse, ...tpex], nextDay);
    expect(await db.getInstitutionalPendingMarkets(day), isEmpty);
  });

  test('只有上市到了 → 上櫃未到', () async {
    await seedInstitutional(twse, day);
    expect(await db.getInstitutionalPendingMarkets(day), {MarketCode.tpex});
  });

  test('兩個市場都沒有 → 兩個都未到', () async {
    expect(await db.getInstitutionalPendingMarkets(day), {
      MarketCode.twse,
      MarketCode.tpex,
    });
  });

  test('上櫃轉上市當天：上櫃的表帶進一檔主檔已是上市的股票 → 上市仍算未到', () async {
    await seedInstitutional([...tpex, twse.first], day);
    expect(await db.getInstitutionalPendingMarkets(day), {MarketCode.twse});
  });

  test('有價格的股票剛好一半有法人列 → 算到了', () async {
    await seedInstitutional([...tpex, ...twse.take(2)], day);
    expect(await db.getInstitutionalPendingMarkets(day), isEmpty);
  });

  test('某市場價格與法人都沒有 → 仍算法人未到', () async {
    final other = DateTime(2026, 11, 20);
    await seedPrices(tpex, other);
    await seedInstitutional(tpex, other);
    expect(await db.getInstitutionalPendingMarkets(other), {MarketCode.twse});
  });

  test('日期帶時間分量的列也算在當天', () async {
    await seedInstitutional(tpex, day);
    await seedInstitutional(twse, day.add(const Duration(hours: 8)));
    expect(await db.getInstitutionalPendingMarkets(day), isEmpty);
  });
}
