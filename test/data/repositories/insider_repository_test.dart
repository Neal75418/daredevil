import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/data/repositories/insider_repository.dart';
import 'package:daredevil/domain/services/insider_signal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockAppDatabase extends Mock implements AppDatabase {}

class MockTpexClient extends Mock implements TpexClient {}

class MockTwseClient extends Mock implements TwseClient {}

void main() {
  late MockAppDatabase mockDb;
  late MockTpexClient mockTpexClient;
  late MockTwseClient mockTwseClient;
  late InsiderRepository repository;

  setUp(() {
    mockDb = MockAppDatabase();
    mockTpexClient = MockTpexClient();
    mockTwseClient = MockTwseClient();
    repository = InsiderRepository(
      database: mockDb,
      tpexClient: mockTpexClient,
      twseClient: mockTwseClient,
    );
  });

  group('InsiderRepository', () {
    // 連續減持與顯著增持的判斷本身在 insider_signal_test；這裡只驗接線：
    // 以評分日與訊號起始月序查 DAO、每檔交給 computeInsiderStatus
    group('calculateInsiderStatusBatch', () {
      test('以 asOf 與訊號起始月序查 DAO，沒資料的檔回預設值', () async {
        final asOf = DateTime(2026, 12, 10);
        when(
          () => mockDb.getRecentInsiderHoldingsBatch(
            ['2330', '2331'],
            asOf: asOf,
            fromDataMonthIndex: insiderSignalFromMonthIndex(asOf),
          ),
        ).thenAnswer(
          (_) async => {
            '2330': [
              for (final dataMonth in const [8, 9, 10])
                _createInsiderHolding(
                  symbol: '2330',
                  dataYear: 2026,
                  dataMonth: dataMonth,
                  date: DateTime(2026, dataMonth + 1, 15),
                  sharesChange: -1000,
                  sharesIssued: 1000000,
                ),
            ],
          },
        );

        final status = await repository.calculateInsiderStatusBatch([
          '2330',
          '2331',
        ], asOf: asOf);

        expect(status['2330']!.hasSellingStreak, isTrue);
        expect(status['2330']!.sellingStreakMonths, 3);
        expect(status['2331']!.hasSellingStreak, isFalse);
        expect(status['2331']!.sellingStreakMonths, 0);
        expect(status['2331']!.buyingChange, isNull);
      });
    });

    group('getWatchlistHighPledgeStocks — 單檔高質押判定', () {
      test('returns true when pledge ratio >= threshold', () async {
        final holding = _createInsiderHolding(
          symbol: 'TEST',
          date: DateTime(2026, 1, 15),
          pledgeRatio: 75.0,
        );

        when(
          () => mockDb.getLatestInsiderHoldingsBatch(['TEST']),
        ).thenAnswer((_) async => {'TEST': holding});

        final risky = await repository.getWatchlistHighPledgeStocks([
          'TEST',
        ], threshold: FundamentalParams.highPledgeRatioThreshold);
        final result = risky.containsKey('TEST');

        expect(result, isTrue);
      });

      test('returns false when pledge ratio < threshold', () async {
        final holding = _createInsiderHolding(
          symbol: 'TEST',
          date: DateTime(2026, 1, 15),
          pledgeRatio: 40.0,
        );

        when(
          () => mockDb.getLatestInsiderHoldingsBatch(['TEST']),
        ).thenAnswer((_) async => {'TEST': holding});

        final risky = await repository.getWatchlistHighPledgeStocks([
          'TEST',
        ], threshold: FundamentalParams.highPledgeRatioThreshold);
        final result = risky.containsKey('TEST');

        expect(result, isFalse);
      });

      test('returns false when no data', () async {
        when(
          () => mockDb.getLatestInsiderHoldingsBatch(['TEST']),
        ).thenAnswer((_) async => {});

        final risky = await repository.getWatchlistHighPledgeStocks([
          'TEST',
        ], threshold: FundamentalParams.highPledgeRatioThreshold);
        final result = risky.containsKey('TEST');

        expect(result, isFalse);
      });

      test('returns false when pledge ratio is null', () async {
        final holding = _createInsiderHolding(
          symbol: 'TEST',
          date: DateTime(2026, 1, 15),
          pledgeRatio: null,
        );

        when(
          () => mockDb.getLatestInsiderHoldingsBatch(['TEST']),
        ).thenAnswer((_) async => {'TEST': holding});

        final risky = await repository.getWatchlistHighPledgeStocks([
          'TEST',
        ], threshold: FundamentalParams.highPledgeRatioThreshold);
        final result = risky.containsKey('TEST');

        expect(result, isFalse);
      });

      // ==========================================
      // 邊界案例測試
      // ==========================================

      test('returns true when pledge ratio exactly equals threshold', () async {
        // 剛好等於門檻
        final holding = _createInsiderHolding(
          symbol: 'TEST',
          date: DateTime(2026, 1, 15),
          pledgeRatio: FundamentalParams.highPledgeRatioThreshold, // 70.0
        );

        when(
          () => mockDb.getLatestInsiderHoldingsBatch(['TEST']),
        ).thenAnswer((_) async => {'TEST': holding});

        final risky = await repository.getWatchlistHighPledgeStocks([
          'TEST',
        ], threshold: FundamentalParams.highPledgeRatioThreshold);
        final result = risky.containsKey('TEST');

        expect(result, isTrue);
      });

      test('returns false when pledge ratio is zero', () async {
        final holding = _createInsiderHolding(
          symbol: 'TEST',
          date: DateTime(2026, 1, 15),
          pledgeRatio: 0.0,
        );

        when(
          () => mockDb.getLatestInsiderHoldingsBatch(['TEST']),
        ).thenAnswer((_) async => {'TEST': holding});

        final risky = await repository.getWatchlistHighPledgeStocks([
          'TEST',
        ], threshold: FundamentalParams.highPledgeRatioThreshold);
        final result = risky.containsKey('TEST');

        expect(result, isFalse);
      });
    });

    group('getWatchlistHighPledgeStocks', () {
      test('returns stocks with pledge ratio >= threshold', () async {
        final holdings = {
          'HIGH1': _createInsiderHolding(
            symbol: 'HIGH1',
            date: DateTime(2026, 1, 15),
            pledgeRatio: 75.0,
          ),
          'LOW1': _createInsiderHolding(
            symbol: 'LOW1',
            date: DateTime(2026, 1, 15),
            pledgeRatio: 30.0,
          ),
          'HIGH2': _createInsiderHolding(
            symbol: 'HIGH2',
            date: DateTime(2026, 1, 15),
            pledgeRatio: 60.0,
          ),
        };

        when(
          () =>
              mockDb.getLatestInsiderHoldingsBatch(['HIGH1', 'LOW1', 'HIGH2']),
        ).thenAnswer((_) async => holdings);

        final result = await repository.getWatchlistHighPledgeStocks([
          'HIGH1',
          'LOW1',
          'HIGH2',
        ], threshold: 50.0);

        expect(result.length, equals(2));
        expect(result.keys, containsAll(['HIGH1', 'HIGH2']));
        expect(result.keys, isNot(contains('LOW1')));
      });

      test('returns empty map when no stocks in watchlist', () async {
        final result = await repository.getWatchlistHighPledgeStocks([]);

        expect(result, isEmpty);
      });

      // ==========================================
      // 邊界案例測試
      // ==========================================

      test('handles stocks with null pledge ratios', () async {
        final holdings = {
          'HIGH1': _createInsiderHolding(
            symbol: 'HIGH1',
            date: DateTime(2026, 1, 15),
            pledgeRatio: 75.0,
          ),
          'NULL1': _createInsiderHolding(
            symbol: 'NULL1',
            date: DateTime(2026, 1, 15),
            pledgeRatio: null, // null 應被當作 0 處理
          ),
        };

        when(
          () => mockDb.getLatestInsiderHoldingsBatch(['HIGH1', 'NULL1']),
        ).thenAnswer((_) async => holdings);

        final result = await repository.getWatchlistHighPledgeStocks([
          'HIGH1',
          'NULL1',
        ], threshold: 50.0);

        expect(result.length, equals(1));
        expect(result.keys, contains('HIGH1'));
        expect(result.keys, isNot(contains('NULL1')));
      });

      test('returns empty map when all stocks below threshold', () async {
        final holdings = {
          'LOW1': _createInsiderHolding(
            symbol: 'LOW1',
            date: DateTime(2026, 1, 15),
            pledgeRatio: 30.0,
          ),
          'LOW2': _createInsiderHolding(
            symbol: 'LOW2',
            date: DateTime(2026, 1, 15),
            pledgeRatio: 40.0,
          ),
        };

        when(
          () => mockDb.getLatestInsiderHoldingsBatch(['LOW1', 'LOW2']),
        ).thenAnswer((_) async => holdings);

        final result = await repository.getWatchlistHighPledgeStocks([
          'LOW1',
          'LOW2',
        ], threshold: 50.0);

        expect(result, isEmpty);
      });

      test(
        'includes stock when pledge ratio exactly equals threshold',
        () async {
          final holdings = {
            'EXACT': _createInsiderHolding(
              symbol: 'EXACT',
              date: DateTime(2026, 1, 15),
              pledgeRatio: 50.0, // 剛好等於門檻
            ),
          };

          when(
            () => mockDb.getLatestInsiderHoldingsBatch(['EXACT']),
          ).thenAnswer((_) async => holdings);

          final result = await repository.getWatchlistHighPledgeStocks([
            'EXACT',
          ], threshold: 50.0);

          expect(result.length, equals(1));
          expect(result.keys, contains('EXACT'));
        },
      );
    });
  });
}

/// 建立測試用 InsiderHoldingEntry
InsiderHoldingEntry _createInsiderHolding({
  required String symbol,
  required DateTime date,
  int dataYear = 2026,
  int dataMonth = 1,
  double? insiderRatio,
  double? pledgeRatio,
  double? sharesChange,
  double? sharesIssued,
}) {
  return InsiderHoldingEntry(
    symbol: symbol,
    dataYear: dataYear,
    dataMonth: dataMonth,
    date: date,
    insiderRatio: insiderRatio,
    pledgeRatio: pledgeRatio,
    sharesChange: sharesChange,
    sharesIssued: sharesIssued,
  );
}
