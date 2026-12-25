import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/insider_repository.dart';
import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:daredevil/data/loaders/stock_chip_loader.dart';

// ==========================================
// Mocks
// ==========================================

class MockAppDatabase extends Mock implements AppDatabase {}

class MockInsiderRepository extends Mock implements InsiderRepository {}

class _FakeClock implements AppClock {
  @override
  DateTime now() => DateTime(2026, 2, 15, 14, 0);
}

// ==========================================
// Tests
// ==========================================

void main() {
  late MockAppDatabase mockDb;
  late MockInsiderRepository mockInsiderRepo;
  late StockChipLoader loader;

  setUp(() {
    mockDb = MockAppDatabase();
    mockInsiderRepo = MockInsiderRepository();
    loader = StockChipLoader(
      db: mockDb,
      insiderRepo: mockInsiderRepo,
      clock: _FakeClock(),
    );
  });

  // ==========================================
  // ==========================================
  // loadInsiderFromDb
  // ==========================================

  group('loadInsiderFromDb', () {
    test('returns sorted data (newest first)', () async {
      final entries = [
        InsiderHoldingEntry(
          symbol: '2330',
          dataYear: 2025,
          dataMonth: 12,
          date: DateTime(2026, 1, 1),
          pledgeRatio: 0.0,
        ),
        InsiderHoldingEntry(
          symbol: '2330',
          dataYear: 2026,
          dataMonth: 1,
          date: DateTime(2026, 2, 1),
          pledgeRatio: 0.0,
        ),
      ];

      when(
        () => mockInsiderRepo.getInsiderHoldingHistory(
          any(),
          months: any(named: 'months'),
        ),
      ).thenAnswer((_) async => entries);

      final result = await loader.loadInsiderFromDb('2330');

      expect(result, hasLength(2));
      // Should be sorted descending (newest first)
      expect(result.first.date.isAfter(result.last.date), isTrue);
    });

    test('🚨 DB 失敗要往上拋,不得回空清單', () async {
      // 本測試原本斷言「出錯回空清單」——那正是讓消費端的 insiderError
      // 欄位**永遠不可達**的行為(2026-08-29 DAO 稽核 H3):
      // stock_detail_provider 的 loadInsiderData 包了 try/catch 專門要設
      // insiderError,但 loader 先吃掉了,於是 DB 故障以「沒有內部人資料」
      // 呈現。
      when(
        () => mockInsiderRepo.getInsiderHoldingHistory(
          any(),
          months: any(named: 'months'),
        ),
      ).thenThrow(Exception('DB error'));

      await expectLater(
        loader.loadInsiderFromDb('2330'),
        throwsA(isA<Exception>()),
      );
    });
  });

  // ==========================================
  // loadAllChipData
  // ==========================================

  group('loadAllChipData', () {
    // 天數依據（春節後仍湊得到 6 列）見 DataFreshness.chipMarginLookbackDays
    test('融資回溯 22 天、當沖維持 15 天', () async {
      when(
        () => mockDb.getDayTradingHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => <DayTradingEntry>[]);
      when(
        () => mockDb.getShareholdingHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => <ShareholdingEntry>[]);
      when(
        () => mockDb.getMarginTradingHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => <MarginTradingEntry>[]);
      when(
        () => mockDb.getLatestHoldingDistribution(any()),
      ).thenAnswer((_) async => <HoldingDistributionEntry>[]);
      when(
        () => mockDb.getRecentInsiderHoldings(
          any(),
          months: any(named: 'months'),
        ),
      ).thenAnswer((_) async => <InsiderHoldingEntry>[]);

      await loader.loadAllChipData('2330', existingInstitutional: []);

      final now = DateTime(2026, 2, 15, 14, 0);
      final marginStart =
          verify(
                () => mockDb.getMarginTradingHistory(
                  '2330',
                  startDate: captureAny(named: 'startDate'),
                ),
              ).captured.single
              as DateTime;
      final dayTradingStart =
          verify(
                () => mockDb.getDayTradingHistory(
                  '2330',
                  startDate: captureAny(named: 'startDate'),
                ),
              ).captured.single
              as DateTime;
      expect(marginStart, now.subtract(const Duration(days: 22)));
      expect(dayTradingStart, now.subtract(const Duration(days: 15)));
    });

    test('董監持股讀最新幾筆，回傳的就是讀到的那份', () async {
      when(
        () => mockDb.getDayTradingHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => <DayTradingEntry>[]);
      when(
        () => mockDb.getShareholdingHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => <ShareholdingEntry>[]);
      when(
        () => mockDb.getMarginTradingHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => <MarginTradingEntry>[]);
      when(
        () => mockDb.getLatestHoldingDistribution(any()),
      ).thenAnswer((_) async => <HoldingDistributionEntry>[]);
      when(
        () => mockDb.getRecentInsiderHoldings(
          any(),
          months: any(named: 'months'),
        ),
      ).thenAnswer(
        (_) async => [
          InsiderHoldingEntry(
            symbol: '2330',
            dataYear: 2026,
            dataMonth: 1,
            date: DateTime(2026, 2, 1),
            pledgeRatio: 0.0,
          ),
        ],
      );

      final result = await loader.loadAllChipData(
        '2330',
        existingInstitutional: [],
      );

      verify(
        () => mockDb.getRecentInsiderHoldings(
          '2330',
          months: DataFreshness.insiderRecentMonths,
        ),
      ).called(1);
      expect(result.dayTrading, isEmpty);
      expect(result.shareholding, isEmpty);
      expect(result.marginTrading, isEmpty);
      expect(result.holdingDist, isEmpty);
      expect(result.insider, hasLength(1));
      // 其餘五個域都沒資料，量到的只有董監這一域
      expect(result.strength.measuredDomains, 1);
    });
  });
}
