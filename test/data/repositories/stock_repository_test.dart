import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/data/repositories/stock_repository.dart';

class MockAppDatabase extends Mock implements AppDatabase {}

class MockTwseClient extends Mock implements TwseClient {}

class MockTpexClient extends Mock implements TpexClient {}

// 同步股票清單見 stock_list_sync_test.dart
void main() {
  late MockAppDatabase mockDb;
  late StockRepository repository;

  setUp(() {
    mockDb = MockAppDatabase();
    repository = StockRepository(
      database: mockDb,
      twseClient: MockTwseClient(),
      tpexClient: MockTpexClient(),
    );
  });

  group('StockRepository', () {
    group('getAllStocks', () {
      test('returns all active stocks from database', () async {
        final stocks = [
          StockMasterEntry(
            symbol: '2330',
            name: '台積電',
            market: 'TWSE',
            industry: '半導體',
            isActive: true,
            updatedAt: DateTime(2024, 6, 15),
          ),
          StockMasterEntry(
            symbol: '2317',
            name: '鴻海',
            market: 'TWSE',
            industry: '電子',
            isActive: true,
            updatedAt: DateTime(2024, 6, 15),
          ),
        ];

        when(() => mockDb.getAllActiveStocks()).thenAnswer((_) async => stocks);

        final result = await repository.getAllStocks();

        expect(result, equals(stocks));
        expect(result.length, equals(2));
        verify(() => mockDb.getAllActiveStocks()).called(1);
      });

      test('returns empty list when no stocks', () async {
        when(() => mockDb.getAllActiveStocks()).thenAnswer((_) async => []);

        final result = await repository.getAllStocks();

        expect(result, isEmpty);
      });
    });

    group('getStock', () {
      test('returns stock for given symbol', () async {
        final stock = StockMasterEntry(
          symbol: '2330',
          name: '台積電',
          market: 'TWSE',
          industry: '半導體',
          isActive: true,
          updatedAt: DateTime(2024, 6, 15),
        );

        when(() => mockDb.getStock('2330')).thenAnswer((_) async => stock);

        final result = await repository.getStock('2330');

        expect(result, equals(stock));
        expect(result?.name, equals('台積電'));
      });

      test('returns null when stock not found', () async {
        when(() => mockDb.getStock('9999')).thenAnswer((_) async => null);

        final result = await repository.getStock('9999');

        expect(result, isNull);
      });
    });

    group('searchStocks', () {
      test('searches stocks by query', () async {
        final stocks = [
          StockMasterEntry(
            symbol: '2330',
            name: '台積電',
            market: 'TWSE',
            industry: '半導體',
            isActive: true,
            updatedAt: DateTime(2024, 6, 15),
          ),
        ];

        when(() => mockDb.searchStocks('台積')).thenAnswer((_) async => stocks);

        final result = await repository.searchStocks('台積');

        expect(result, equals(stocks));
        expect(result.length, equals(1));
        verify(() => mockDb.searchStocks('台積')).called(1);
      });

      test('returns empty list when no matches', () async {
        when(() => mockDb.searchStocks('xyz')).thenAnswer((_) async => []);

        final result = await repository.searchStocks('xyz');

        expect(result, isEmpty);
      });

      test('searches by symbol', () async {
        final stocks = [
          StockMasterEntry(
            symbol: '2330',
            name: '台積電',
            market: 'TWSE',
            industry: '半導體',
            isActive: true,
            updatedAt: DateTime(2024, 6, 15),
          ),
        ];

        when(() => mockDb.searchStocks('2330')).thenAnswer((_) async => stocks);

        final result = await repository.searchStocks('2330');

        expect(result.length, equals(1));
        expect(result.first.symbol, equals('2330'));
      });
    });

    group('getStocksByMarket', () {
      test('returns stocks for TWSE market', () async {
        final stocks = [
          StockMasterEntry(
            symbol: '2330',
            name: '台積電',
            market: 'TWSE',
            industry: '半導體',
            isActive: true,
            updatedAt: DateTime(2024, 6, 15),
          ),
        ];

        when(
          () => mockDb.getStocksByMarket('TWSE'),
        ).thenAnswer((_) async => stocks);

        final result = await repository.getStocksByMarket('TWSE');

        expect(result, equals(stocks));
        verify(() => mockDb.getStocksByMarket('TWSE')).called(1);
      });

      test('returns stocks for TPEx market', () async {
        final stocks = [
          StockMasterEntry(
            symbol: '3008',
            name: '大立光',
            market: 'TPEx',
            industry: '光電',
            isActive: true,
            updatedAt: DateTime(2024, 6, 15),
          ),
        ];

        when(
          () => mockDb.getStocksByMarket('TPEx'),
        ).thenAnswer((_) async => stocks);

        final result = await repository.getStocksByMarket('TPEx');

        expect(result, equals(stocks));
        expect(result.first.market, equals('TPEx'));
      });

      test('returns empty list when no stocks in market', () async {
        when(
          () => mockDb.getStocksByMarket('UNKNOWN'),
        ).thenAnswer((_) async => []);

        final result = await repository.getStocksByMarket('UNKNOWN');

        expect(result, isEmpty);
      });
    });
  });
}
