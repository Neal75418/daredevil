import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/mops_client.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/data/repositories/fundamental_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockAppDatabase extends Mock implements AppDatabase {}

class MockTwseClient extends Mock implements TwseClient {}

class MockTpexClient extends Mock implements TpexClient {}

class MockMopsClient extends Mock implements MopsClient {}

void main() {
  late MockAppDatabase mockDb;
  late MockTwseClient mockTwse;
  late MockTpexClient mockTpex;
  late FundamentalRepository repo;

  setUpAll(() {
    registerFallbackValue(<StockValuationCompanion>[]);
  });

  StockMasterEntry activeStock(String symbol) => StockMasterEntry(
    symbol: symbol,
    name: symbol,
    market: 'TWSE',
    isActive: true,
    updatedAt: DateTime(2026, 1, 1),
  );

  setUp(() {
    mockDb = MockAppDatabase();
    mockTwse = MockTwseClient();
    mockTpex = MockTpexClient();
    repo = FundamentalRepository(
      mops: MockMopsClient(),
      db: mockDb,
      twse: mockTwse,
      tpex: mockTpex,
    );
  });

  // ==========================================
  // syncAllMarketValuation
  // ==========================================
  group('syncAllMarketValuation', () {
    test('來源沒有資料：算失敗', () async {
      when(() => mockTwse.getAllStockValuation()).thenAnswer((_) async => []);

      await expectLater(
        repo.syncAllMarketValuation(),
        throwsA(isA<ParseException>()),
      );
    });

    test('rethrows NetworkException', () async {
      when(
        () => mockTwse.getAllStockValuation(),
      ).thenThrow(const NetworkException('Timeout'));

      await expectLater(
        () => repo.syncAllMarketValuation(),
        throwsA(isA<NetworkException>()),
      );
    });

    test('wraps other exceptions as DatabaseException', () async {
      // 之前 return 0 屬 silent failure（caller 看不出來是真 0 還是壞了）。
      when(
        () => mockTwse.getAllStockValuation(),
      ).thenThrow(Exception('unknown'));

      await expectLater(
        repo.syncAllMarketValuation(),
        throwsA(isA<DatabaseException>()),
      );
    });
  });

  // ==========================================
  // syncTwseValuationForDate
  // ==========================================
  group('syncTwseValuationForDate', () {
    test('BWIBBU_d 回一筆 → 寫入 insertValuationData，日期取自資料本身', () async {
      when(
        () => mockDb.getAllActiveStocks(),
      ).thenAnswer((_) async => [activeStock('1101')]);
      final captured = <List<StockValuationCompanion>>[];
      when(() => mockTwse.getStockValuationForDate(any())).thenAnswer(
        (_) async => [
          TwseValuation(
            date: DateTime(2026, 9, 24),
            code: '1101',
            per: 10.5,
            pbr: 0.82,
            dividendYield: 3.17,
          ),
        ],
      );
      when(() => mockDb.insertValuationData(any())).thenAnswer((
        invocation,
      ) async {
        captured.add(
          invocation.positionalArguments.first as List<StockValuationCompanion>,
        );
      });

      final result = await repo.syncTwseValuationForDate(DateTime(2026, 9, 24));

      expect(result, 1);
      expect(captured, hasLength(1));
      final companion = captured.single.single;
      expect(companion.symbol.value, '1101');
      expect(companion.date.value, DateTime(2026, 9, 24));
      expect(companion.per.value, 10.5);
    });

    test('未知代碼被 stock_master 過濾，不拖垮整批寫入（FK 保護）', () async {
      when(
        () => mockDb.getAllActiveStocks(),
      ).thenAnswer((_) async => [activeStock('1101')]);
      when(() => mockTwse.getStockValuationForDate(any())).thenAnswer(
        (_) async => [
          TwseValuation(
            date: DateTime(2026, 9, 24),
            code: '1101',
            per: 10.5,
            pbr: 0.82,
            dividendYield: 3.17,
          ),
          TwseValuation(
            date: DateTime(2026, 9, 24),
            code: '9999',
            per: 8,
            pbr: 1,
            dividendYield: 0,
          ),
        ],
      );
      final captured = <List<StockValuationCompanion>>[];
      when(() => mockDb.insertValuationData(any())).thenAnswer((
        invocation,
      ) async {
        captured.add(
          invocation.positionalArguments.first as List<StockValuationCompanion>,
        );
      });

      final result = await repo.syncTwseValuationForDate(DateTime(2026, 9, 24));

      expect(result, 1, reason: '只有 1101 在 stock_master，9999 應被濾掉');
      expect(captured.single.map((c) => c.symbol.value), ['1101']);
    });
  });

  // ==========================================
  // syncTpexValuationForDate
  // ==========================================
  group('syncTpexValuationForDate', () {
    final day = DateTime(2024, 1, 2);
    TpexValuation row(String code) => TpexValuation(
      date: day,
      code: code,
      name: code,
      per: 17.13,
      pbr: 1.48,
      dividendYield: 2.5,
    );

    setUp(() {
      when(
        () => mockDb.getAllActiveStocks(),
      ).thenAnswer((_) async => [activeStock('1240')]);
    });

    test('寫入在市公司那一天的三個比率，不在市的不寫', () async {
      when(
        () => mockTpex.getValuationForDate(day),
      ).thenAnswer((_) async => [row('1240'), row('9999')]);
      when(() => mockDb.insertValuationData(any())).thenAnswer((_) async {});

      expect(await repo.syncTpexValuationForDate(day), 1);

      final written =
          verify(() => mockDb.insertValuationData(captureAny())).captured.single
              as List<StockValuationCompanion>;
      final c = written.single;
      expect(
        (
          c.symbol.value,
          c.date.value,
          c.per.value,
          c.pbr.value,
          c.dividendYield.value,
        ),
        ('1240', day, 17.13, 1.48, 2.5),
      );
    });

    test('那天沒有資料：回 0，不寫', () async {
      when(() => mockTpex.getValuationForDate(day)).thenAnswer((_) async => []);

      expect(await repo.syncTpexValuationForDate(day), 0);
      verifyNever(() => mockDb.insertValuationData(any()));
    });

    for (final (error, expected) in [
      (const RateLimitException('限流'), isA<RateLimitException>()),
      (const NetworkException('斷線'), isA<NetworkException>()),
      (Exception('其他'), isA<DatabaseException>()),
    ]) {
      test('${error.runtimeType} → 拋 $expected', () async {
        when(
          () => mockTpex.getValuationForDate(day),
        ).thenAnswer((_) async => throw error);

        await expectLater(
          repo.syncTpexValuationForDate(day),
          throwsA(expected),
        );
      });
    }
  });
}
