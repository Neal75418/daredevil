// 董監持股同步寫入（InsiderRepository.syncAllInsiderHoldings）：每個資料月
// 一筆、寫入時算跟上個資料月比的增減。用真的 in-memory DB，client 用 mock。
import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/data/repositories/insider_repository.dart';

class MockTwseClient extends Mock implements TwseClient {}

class MockTpexClient extends Mock implements TpexClient {}

class _FixedClock implements AppClock {
  const _FixedClock(this.fixed);
  final DateTime fixed;
  @override
  DateTime now() => fixed;
}

TwseInsiderHolding _twse(
  int dataMonth,
  DateTime date, {
  String code = '2330',
  int dataYear = 2026,
  double? insiderRatio = 10.0,
  double? sharesIssued = 1000000,
}) => TwseInsiderHolding(
  date: date,
  code: code,
  dataYear: dataYear,
  dataMonth: dataMonth,
  insiderRatio: insiderRatio,
  pledgeRatio: 1.0,
  sharesIssued: sharesIssued,
);

void main() {
  late AppDatabase db;
  late MockTwseClient twse;
  late MockTpexClient tpex;
  late InsiderRepository repository;

  setUp(() async {
    db = AppDatabase.forTesting();
    twse = MockTwseClient();
    tpex = MockTpexClient();
    repository = InsiderRepository(
      database: db,
      tpexClient: tpex,
      twseClient: twse,
      clock: _FixedClock(DateTime(2026, 11, 25)),
    );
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
    when(() => tpex.getInsiderHoldings()).thenAnswer((_) async => []);
  });

  tearDown(() => db.close());

  Future<void> seed(
    int dataMonth,
    DateTime date, {
    String symbol = '2330',
    int dataYear = 2026,
    double insiderRatio = 10.0,
    double sharesIssued = 1000000,
    double? sharesChange,
  }) => db
      .into(db.insiderHolding)
      .insert(
        InsiderHoldingCompanion.insert(
          symbol: symbol,
          dataYear: dataYear,
          dataMonth: dataMonth,
          date: date,
          insiderRatio: Value(insiderRatio),
          sharesIssued: Value(sharesIssued),
          sharesChange: Value(sharesChange),
        ),
      );

  Future<List<InsiderHoldingEntry>> rowsOf(String symbol) =>
      (db.select(db.insiderHolding)
            ..where((t) => t.symbol.equals(symbol))
            ..orderBy([
              (t) => OrderingTerm.asc(t.dataYear),
              (t) => OrderingTerm.asc(t.dataMonth),
            ]))
          .get();

  test('寫入時算出跟上個資料月比的增減', () async {
    await seed(9, DateTime(2026, 10, 15));
    when(() => twse.getInsiderHoldings()).thenAnswer(
      (_) async => [_twse(10, DateTime(2026, 11, 20), insiderRatio: 9.9)],
    );

    await repository.syncAllInsiderHoldings(force: true);

    final rows = await rowsOf('2330');
    expect(rows.map((r) => r.dataMonth), [9, 10]);
    // 99,000 − 100,000
    expect(rows.last.sharesChange, -1000);
  });

  test('同月第二次出表蓋掉第一次、增減重算', () async {
    await seed(9, DateTime(2026, 10, 15));
    await seed(10, DateTime(2026, 11, 16), insiderRatio: 9.9);
    when(() => twse.getInsiderHoldings()).thenAnswer(
      (_) async => [
        _twse(
          10,
          DateTime(2026, 11, 20),
          insiderRatio: 9.9,
          sharesIssued: 1010000,
        ),
      ],
    );

    await repository.syncAllInsiderHoldings(force: true);

    final rows = await rowsOf('2330');
    expect(rows.map((r) => r.dataMonth), [9, 10]);
    expect(rows.last.date, DateTime(2026, 11, 20));
    expect(rows.last.sharesIssued, 1010000);
    // 9.9% × 1,010,000 = 99,990；− 100,000
    expect(rows.last.sharesChange, -10);
  });

  test('既有列的出表日期比這次晚 → 這檔不寫', () async {
    await seed(9, DateTime(2026, 10, 15));
    await seed(10, DateTime(2026, 11, 20), insiderRatio: 9.9);
    when(() => twse.getInsiderHoldings()).thenAnswer(
      (_) async => [_twse(10, DateTime(2026, 11, 16), insiderRatio: 8.0)],
    );

    await repository.syncAllInsiderHoldings(force: true);

    final rows = await rowsOf('2330');
    expect(rows.last.date, DateTime(2026, 11, 20));
    expect(rows.last.insiderRatio, 9.9);
    expect(rows.last.sharesChange, isNull);
  });

  test('同月、出表日期相同 → 照寫（拿到這次的發行股數）', () async {
    await seed(9, DateTime(2026, 10, 15));
    await seed(10, DateTime(2026, 11, 20), insiderRatio: 9.9);
    when(() => twse.getInsiderHoldings()).thenAnswer(
      (_) async => [
        _twse(
          10,
          DateTime(2026, 11, 20),
          insiderRatio: 9.9,
          sharesIssued: 1010000,
        ),
      ],
    );

    await repository.syncAllInsiderHoldings(force: true);

    final rows = await rowsOf('2330');
    expect(rows.last.sharesIssued, 1010000);
    // 9.9% × 1,010,000 = 99,990；− 100,000
    expect(rows.last.sharesChange, -10);
  });

  test('1 月的資料接前一年 12 月算增減', () async {
    await seed(12, DateTime(2026, 12, 15));
    when(() => twse.getInsiderHoldings()).thenAnswer(
      (_) async => [
        _twse(1, DateTime(2027, 2, 16), dataYear: 2027, insiderRatio: 9.9),
      ],
    );

    await repository.syncAllInsiderHoldings(force: true);

    final rows = await rowsOf('2330');
    expect(rows.map((r) => (r.dataYear, r.dataMonth)), [(2026, 12), (2027, 1)]);
    // 99,000 − 100,000
    expect(rows.last.sharesChange, -1000);
  });

  test('改寫這個月時，已存的下個月增減跟著重算', () async {
    await seed(9, DateTime(2026, 10, 15));
    await seed(
      10,
      DateTime(2026, 11, 16),
      insiderRatio: 9.9,
      sharesChange: -1000,
    );
    // 端點回到 9 月較晚那次出表（10/20），9 月合計從 100,000 變 105,000
    when(() => twse.getInsiderHoldings()).thenAnswer(
      (_) async => [_twse(9, DateTime(2026, 10, 20), insiderRatio: 10.5)],
    );

    await repository.syncAllInsiderHoldings(force: true);

    final rows = await rowsOf('2330');
    expect(rows.map((r) => r.dataMonth), [9, 10]);
    expect(rows.first.date, DateTime(2026, 10, 20));
    expect(rows.first.insiderRatio, 10.5);
    // 10 月其他欄位不動；增減改成 99,000 − 105,000
    expect(rows.last.date, DateTime(2026, 11, 16));
    expect(rows.last.insiderRatio, 9.9);
    expect(rows.last.sharesChange, -6000);
  });

  test('同一次同步帶進這個月與下個月 → 下個月寫這次的資料，不被重算的舊列蓋回', () async {
    await seed(9, DateTime(2026, 10, 15));
    await seed(
      10,
      DateTime(2026, 11, 16),
      insiderRatio: 9.9,
      sharesChange: -1000,
    );
    when(() => twse.getInsiderHoldings()).thenAnswer(
      (_) async => [_twse(9, DateTime(2026, 10, 20), insiderRatio: 10.5)],
    );
    when(() => tpex.getInsiderHoldings()).thenAnswer(
      (_) async => [
        TpexInsiderHolding(
          date: DateTime(2026, 11, 20),
          code: '2330',
          dataYear: 2026,
          dataMonth: 10,
          insiderRatio: 9.8,
          pledgeRatio: 1.0,
          sharesIssued: 1000000,
        ),
      ],
    );

    await repository.syncAllInsiderHoldings(force: true);

    final rows = await rowsOf('2330');
    expect(rows.map((r) => r.dataMonth), [9, 10]);
    expect(rows.last.date, DateTime(2026, 11, 20));
    expect(rows.last.insiderRatio, 9.8);
  });

  test('代號都不在股票清單 → 回 0、不寫入、不丟例外', () async {
    when(() => twse.getInsiderHoldings()).thenAnswer(
      (_) async => [_twse(10, DateTime(2026, 11, 20), code: '9999')],
    );

    final written = await repository.syncAllInsiderHoldings(force: true);

    expect(written, 0);
    expect(await db.select(db.insiderHolding).get(), isEmpty);
  });

  test('上個資料月不存在 → 增減空值', () async {
    await seed(8, DateTime(2026, 9, 15));
    when(() => twse.getInsiderHoldings()).thenAnswer(
      (_) async => [_twse(10, DateTime(2026, 11, 20), insiderRatio: 9.9)],
    );

    await repository.syncAllInsiderHoldings(force: true);

    final rows = await rowsOf('2330');
    expect(rows.map((r) => r.dataMonth), [8, 10]);
    expect(rows.last.sharesChange, isNull);
  });

  test('同一份資料同步兩次結果一樣', () async {
    await seed(9, DateTime(2026, 10, 15));
    when(() => twse.getInsiderHoldings()).thenAnswer(
      (_) async => [_twse(10, DateTime(2026, 11, 20), insiderRatio: 9.9)],
    );

    await repository.syncAllInsiderHoldings(force: true);
    final first = await rowsOf('2330');
    await repository.syncAllInsiderHoldings(force: true);
    final second = await rowsOf('2330');

    expect(second, first);
    expect(second.last.sharesChange, -1000);
  });

  const parseError = ParseException('x');
  final failsWithParseError = throwsA(
    isA<DatabaseException>().having((e) => e.cause, 'cause', same(parseError)),
  );

  test('上市失敗 → 上櫃照寫，寫完才拋', () async {
    when(
      () => twse.getInsiderHoldings(),
    ).thenAnswer((_) async => throw parseError);
    when(() => tpex.getInsiderHoldings()).thenAnswer(
      (_) async => [
        TpexInsiderHolding(
          date: DateTime(2026, 11, 20),
          code: '2331',
          dataYear: 2026,
          dataMonth: 10,
          insiderRatio: 10.0,
          pledgeRatio: 1.0,
          sharesIssued: 1000000,
        ),
      ],
    );

    await expectLater(
      repository.syncAllInsiderHoldings(force: true),
      failsWithParseError,
    );

    final rows = await rowsOf('2331');
    expect(rows, hasLength(1));
    expect(rows.single.dataMonth, 10);
    expect(await rowsOf('2330'), isEmpty);
  });

  test('上櫃失敗 → 上市照寫，寫完才拋', () async {
    when(
      () => twse.getInsiderHoldings(),
    ).thenAnswer((_) async => [_twse(10, DateTime(2026, 11, 20))]);
    when(
      () => tpex.getInsiderHoldings(),
    ).thenAnswer((_) async => throw parseError);

    await expectLater(
      repository.syncAllInsiderHoldings(force: true),
      failsWithParseError,
    );
    expect(await rowsOf('2330'), hasLength(1));
  });

  test('一個失敗、另一個沒有可寫的 → 仍要拋', () async {
    when(
      () => tpex.getInsiderHoldings(),
    ).thenAnswer((_) async => throw parseError);
    for (final rows in [
      <TwseInsiderHolding>[],
      [_twse(10, DateTime(2026, 11, 20), code: '9999')],
    ]) {
      when(() => twse.getInsiderHoldings()).thenAnswer((_) async => rows);
      await expectLater(
        repository.syncAllInsiderHoldings(force: true),
        failsWithParseError,
      );
    }
    expect(await db.select(db.insiderHolding).get(), isEmpty);
  });
}
