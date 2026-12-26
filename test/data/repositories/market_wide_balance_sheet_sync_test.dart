// 當季權益沒有別的來源：一個市場失敗時另一個照寫，但一定要讓呼叫端知道。
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/data/repositories/market_data_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockTwse extends Mock implements TwseClient {}

class _MockTpex extends Mock implements TpexClient {}

void main() {
  late AppDatabase db;
  late _MockTwse twse;
  late _MockTpex tpex;
  late MarketDataRepository repo;

  MarketWideFinancial equity(String symbol, double value) =>
      MarketWideFinancial(
        symbol: symbol,
        date: DateTime(2026, 9, 30),
        statementType: 'BALANCE',
        dataType: 'Equity',
        value: value,
      );

  Future<Map<String, double?>> stored() async => {
    for (final row in await db.select(db.financialData).get())
      row.symbol: row.value,
  };

  setUp(() async {
    db = AppDatabase.forTesting();
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '1111', name: 'A', market: 'TWSE'),
      StockMasterCompanion.insert(symbol: '6666', name: 'B', market: 'TPEx'),
    ]);
    twse = _MockTwse();
    tpex = _MockTpex();
    repo = MarketDataRepository(
      database: db,
      twseClient: twse,
      tpexClient: tpex,
    );
    when(() => twse.getAllBalanceSheets()).thenAnswer(
      (_) async =>
          (rows: [equity('1111', 100), equity('9999', 1)], error: null),
    );
    when(
      () => tpex.getAllBalanceSheets(),
    ).thenAnswer((_) async => (rows: [equity('6666', 200)], error: null));
  });

  tearDown(() => db.close());

  test('兩個市場都寫入，股票清單沒有的代號略過', () async {
    expect(await repo.syncMarketWideBalanceSheets(), 2);
    expect(await stored(), {'1111': 100, '6666': 200});
  });

  test('上市失敗：上櫃照寫，錯誤往上拋', () async {
    when(
      () => twse.getAllBalanceSheets(),
    ).thenAnswer((_) async => throw const NetworkException('斷線'));
    await expectLater(
      repo.syncMarketWideBalanceSheets(),
      throwsA(isA<NetworkException>()),
    );
    expect(await stored(), {'6666': 200});
  });

  test('缺一個業別：抓到的照寫，寫完才拋', () async {
    const partial = NetworkException('TWSE 資產負債表：1/6 個業別取得失敗（ci）');
    when(
      () => twse.getAllBalanceSheets(),
    ).thenAnswer((_) async => (rows: [equity('1111', 100)], error: partial));
    await expectLater(
      repo.syncMarketWideBalanceSheets(),
      throwsA(same(partial)),
    );
    expect(await stored(), {'1111': 100, '6666': 200});
  });

  test('上櫃失敗：上市照寫，錯誤往上拋', () async {
    when(
      () => tpex.getAllBalanceSheets(),
    ).thenAnswer((_) async => throw const FormatException('不是 JSON'));
    await expectLater(
      repo.syncMarketWideBalanceSheets(),
      throwsA(isA<DatabaseException>()),
    );
    expect(await stored(), {'1111': 100});
  });

  test('一個失敗、另一個沒有資料：仍要拋錯', () async {
    when(
      () => twse.getAllBalanceSheets(),
    ).thenAnswer((_) async => throw const NetworkException('斷線'));
    when(
      () => tpex.getAllBalanceSheets(),
    ).thenAnswer((_) async => (rows: <MarketWideFinancial>[], error: null));
    await expectLater(
      repo.syncMarketWideBalanceSheets(),
      throwsA(isA<NetworkException>()),
    );
  });

  test('被限流：直接往上拋，不再打另一個市場', () async {
    when(
      () => twse.getAllBalanceSheets(),
    ).thenAnswer((_) async => throw const RateLimitException());
    await expectLater(
      repo.syncMarketWideBalanceSheets(),
      throwsA(isA<RateLimitException>()),
    );
    verifyNever(() => tpex.getAllBalanceSheets());
  });

  test('上市抓到後上櫃被限流：上市照寫，限流往上拋', () async {
    when(
      () => tpex.getAllBalanceSheets(),
    ).thenAnswer((_) async => throw const RateLimitException());
    await expectLater(
      repo.syncMarketWideBalanceSheets(),
      throwsA(isA<RateLimitException>()),
    );
    expect(await stored(), {'1111': 100});
  });
}
