import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/market_data_repository.dart';
import 'package:daredevil/domain/models/industry_ranking.dart';
import 'package:daredevil/presentation/providers/industry_ranking_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';

class MockMarketDataRepository extends Mock implements MarketDataRepository {}

/// 族群排行的法人 3 日合計：沒有列的日子照 0 算（這檔有成交、所屬市場當天
/// 有法人資料卻沒列＝那天三方都是 0），不能跳過它往前多拿一天。
void main() {
  final t = DateTime(2026, 2, 13);
  DateTime daysBefore(int n) => t.subtract(Duration(days: n));
  final days = [for (var i = 4; i >= 0; i--) daysBefore(i)];
  const members = ['S001', 'S002', 'S003', 'S004', 'S005'];

  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.forTesting();
    final repo = MockMarketDataRepository();
    when(() => repo.getLatestDataDate()).thenAnswer((_) async => t);
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        marketDataRepositoryProvider.overrideWithValue(repo),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  /// S001～S005 同產業、每天收盤 100；T 那列明給漲跌（今日報酬直接用它）。
  /// S002 每天都有法人列（外資、投信 0），讓那個市場每天都有法人資料。
  /// S001 的法人列在 T−3、T−2、T，外資各 +1000。
  Future<void> seed({
    String market = 'TWSE',
    Set<DateTime> nullCloseForS001 = const {},
    Set<DateTime> s002Skips = const {},
  }) async {
    await db.upsertStocks([
      for (final s in members)
        StockMasterCompanion.insert(
          symbol: s,
          name: s,
          market: market,
          industry: const Value('半導體'),
        ),
    ]);
    await db.insertPrices([
      for (final s in members)
        for (final d in days)
          DailyPriceCompanion.insert(
            symbol: s,
            date: d,
            close: Value(
              s == 'S001' && nullCloseForS001.contains(d) ? null : 100,
            ),
            volume: const Value(1000),
            priceChange: d == t ? const Value(1) : const Value.absent(),
          ),
    ]);
    await db.insertInstitutionalData([
      for (final d in days)
        if (!s002Skips.contains(d))
          DailyInstitutionalCompanion.insert(
            symbol: 'S002',
            date: d,
            foreignNet: const Value(0),
            investmentTrustNet: const Value(0),
          ),
      for (final d in [daysBefore(3), daysBefore(2), t])
        DailyInstitutionalCompanion.insert(
          symbol: 'S001',
          date: d,
          foreignNet: const Value(1000),
          investmentTrustNet: const Value(0),
        ),
    ]);
  }

  Future<double> semiconductorNet() async {
    final rankings = await container.read(
      industryRankingProvider(RankingWindow.d1).future,
    );
    return rankings
        .firstWhere((r) => r.industry == '半導體')
        .institutionalNetShares;
  }

  test('產業排行的 3 日合計照 0 算', () async {
    await seed();

    // T、補出的 T−1（0）、T−2
    expect(await semiconductorNet(), 2000);
  });

  test('只有上櫃有法人資料的日子不補上市股', () async {
    // T−1 上市沒有任何法人列，只有上櫃股 S006 有
    await seed(s002Skips: {daysBefore(1)});
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: 'S006', name: 'S006', market: 'TPEx'),
    ]);
    await db.insertInstitutionalData([
      DailyInstitutionalCompanion.insert(
        symbol: 'S006',
        date: daysBefore(1),
        foreignNet: const Value(0),
      ),
    ]);

    // S001 的 T−1 不補，3 日是 T、T−2、T−3
    expect(await semiconductorNet(), 3000);
  });

  test('上櫃股照上櫃的日期補', () async {
    await seed(market: 'TPEx');

    // 全是上櫃股：S002 讓上櫃每天都有法人資料，S001 的 T−1 補 0
    expect(await semiconductorNet(), 2000);
  });

  test('收盤價空值的日子不補', () async {
    await seed(nullCloseForS001: {daysBefore(1)});

    // T−1 沒成交不補，3 日是 T、T−2、T−3
    expect(await semiconductorNet(), 3000);
  });
}
