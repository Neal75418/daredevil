import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/loaders/stock_fundamentals_loader.dart';

// ==========================================
// Mocks
// ==========================================

class MockAppDatabase extends Mock implements AppDatabase {}

class _FakeClock implements AppClock {
  @override
  DateTime now() => DateTime(2026, 2, 15, 14, 0);
}

// ==========================================
// Test Helpers
// ==========================================

StockValuationEntry createValuation({
  String symbol = '2330',
  DateTime? date,
  double? per = 25.0,
  double? pbr = 6.0,
  double? dividendYield = 2.0,
}) {
  return StockValuationEntry(
    symbol: symbol,
    date: date ?? DateTime(2026, 2, 13),
    per: per,
    pbr: pbr,
    dividendYield: dividendYield,
  );
}

MonthlyRevenueEntry createRevenue({
  String symbol = '2330',
  DateTime? date,
  int revenueYear = 2025,
  int revenueMonth = 12,
  double revenue = 200000000,
  double? momGrowth,
  double? yoyGrowth,
}) {
  return MonthlyRevenueEntry(
    symbol: symbol,
    date: date ?? DateTime(2025, 12, 10),
    revenueYear: revenueYear,
    revenueMonth: revenueMonth,
    revenue: revenue,
    momGrowth: momGrowth,
    yoyGrowth: yoyGrowth,
  );
}

FinancialDataEntry createEps({
  String symbol = '2330',
  DateTime? date,
  String dataType = 'EPS',
  double? value = 5.0,
}) {
  return FinancialDataEntry(
    symbol: symbol,
    date: date ?? DateTime(2025, 11, 14),
    statementType: 'INCOME',
    dataType: dataType,
    value: value,
  );
}

// ==========================================
// Tests
// ==========================================

void main() {
  late MockAppDatabase mockDb;
  late StockFundamentalsLoader loader;

  setUp(() {
    mockDb = MockAppDatabase();
    loader = StockFundamentalsLoader(db: mockDb, clock: _FakeClock());
  });

  // ==========================================
  // loadAll — Valuation
  // ==========================================

  group('loadAll valuation', () {
    setUp(() {
      // Default stubs for other sub-methods
      when(
        () => mockDb.getMonthlyRevenueHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => <MonthlyRevenueEntry>[]);
      when(
        () => mockDb.getEPSHistory(any()),
      ).thenAnswer((_) async => <FinancialDataEntry>[]);
    });

    test('估值用最新一筆，查近 valuationDbLookbackDays 天', () async {
      when(
        () => mockDb.getValuationHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer(
        (_) async => [
          createValuation(date: DateTime(2026, 2, 12), per: 24),
          createValuation(),
        ],
      );

      final result = await loader.loadAll('2330');

      expect(result.latestPER!.per, 25.0);
      expect(result.latestPER!.date, DateTime(2026, 2, 13));
      verify(
        () => mockDb.getValuationHistory(
          '2330',
          startDate: _FakeClock().now().subtract(
            const Duration(days: DataFreshness.valuationDbLookbackDays),
          ),
        ),
      ).called(1);
    });

    test('沒有估值列：null', () async {
      when(
        () => mockDb.getValuationHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => []);

      expect((await loader.loadAll('2330')).latestPER, isNull);
    });

    test('估值讀取失敗：null，其他項目照常載入', () async {
      when(
        () => mockDb.getValuationHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => throw Exception('DB error'));
      when(
        () => mockDb.getMonthlyRevenueHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => [createRevenue()]);

      final result = await loader.loadAll('2330');

      expect(result.latestPER, isNull);
      expect(result.revenueData, hasLength(1));
    });
  });

  // ==========================================
  // loadAll — Revenue
  // ==========================================

  group('loadAll revenue', () {
    setUp(() {
      // Default stubs
      when(
        () => mockDb.getValuationHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => <StockValuationEntry>[]);
      when(
        () => mockDb.getEPSHistory(any()),
      ).thenAnswer((_) async => <FinancialDataEntry>[]);
    });

    test('有幾個月就回幾個月，查近兩年', () async {
      when(
        () => mockDb.getMonthlyRevenueHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => [createRevenue(yoyGrowth: 12.5)]);

      final result = await loader.loadAll('2330');

      final row = result.revenueData.single;
      expect((row.revenueYear, row.revenueMonth), (2025, 12));
      expect(row.revenue, 200000000);
      expect(row.yoyGrowth, 12.5);
      verify(
        () => mockDb.getMonthlyRevenueHistory(
          '2330',
          startDate: DateTime(2024, 2),
        ),
      ).called(1);
    });

    test('營收讀取失敗：空的，其他項目照常載入', () async {
      when(
        () => mockDb.getMonthlyRevenueHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => throw Exception('DB error'));
      when(
        () => mockDb.getValuationHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => [createValuation()]);

      final result = await loader.loadAll('2330');

      expect(result.revenueData, isEmpty);
      expect(result.latestPER!.per, 25.0);
    });
  });

  // ==========================================
  // loadAll — EPS & quarter metrics
  // ==========================================

  group('loadAll EPS', () {
    setUp(() {
      when(
        () => mockDb.getValuationHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => <StockValuationEntry>[]);
      when(
        () => mockDb.getMonthlyRevenueHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => <MonthlyRevenueEntry>[]);
    });

    test('🚨 ROE 走 DAO 的唯一口徑,不得自己用「單季×4÷期末權益」', () async {
      // 2026-08-15 的數值稽核把 ROE 改成「近四季淨利 ÷ 平均權益」並在
      // financial_data_dao 註明舊口徑「量到的是台股獲利季節性而不是股東
      // 權益報酬率」——但只改了 DAO,個股詳情頁的 loader 沒跟上
      // (2026-08-29 DAO 稽核 H1)。實測 1,424 檔:中位差 3.59pp、p90
      // 15.07pp、**159 檔(11.2%)正負號相反**;最糟 4123 舊法 −243.58
      // vs DAO +6.00。使用者會看到 ROE_EXCELLENT 觸發、點進去卻是負的。
      when(
        () => mockDb.getEPSHistory(any()),
      ).thenAnswer((_) async => [createEps()]);
      when(() => mockDb.getLatestQuarterMetrics(any())).thenAnswer(
        (_) async =>
            (date: DateTime(2026, 9, 30), metrics: {'IncomeAfterTaxes': 100.0}),
      );
      when(() => mockDb.getROEHistoryBatch(any())).thenAnswer(
        (_) async => {
          '2330': [
            FinancialDataEntry(
              symbol: '2330',
              date: DateTime(2026, 6, 30),
              statementType: 'ROE',
              dataType: 'ROE',
              value: 6.0, // DAO 口徑
              originName: null,
            ),
          ],
        },
      );

      final result = await loader.loadAll('2330');

      expect(result.quarterMetrics['ROE'], 6.0, reason: '詳情頁與評分引擎必須是同一個數字');
      verifyNever(() => mockDb.getEquityHistory(any()));
    });

    test('ROE 由 DAO 另算 → ROE 季別是那筆的日期，損益表季別另計', () async {
      // 近四季 ROE 需要連續四季資料，最新一季不齊時會停在較舊的一季
      when(
        () => mockDb.getEPSHistory(any()),
      ).thenAnswer((_) async => [createEps()]);
      when(() => mockDb.getLatestQuarterMetrics(any())).thenAnswer(
        (_) async =>
            (date: DateTime(2026, 9, 30), metrics: {'IncomeAfterTaxes': 100.0}),
      );
      when(() => mockDb.getROEHistoryBatch(any())).thenAnswer(
        (_) async => {
          '2330': [
            FinancialDataEntry(
              symbol: '2330',
              date: DateTime(2026, 6, 30),
              statementType: 'ROE',
              dataType: 'ROE',
              value: 6.0,
              originName: null,
            ),
          ],
        },
      );

      final result = await loader.loadAll('2330');

      expect(result.quarterDate, DateTime(2026, 9, 30));
      expect(result.roeQuarterDate, DateTime(2026, 6, 30));
    });

    test('DAO 算不出 ROE(資料不齊)→ 不顯示,不用可得資料湊 ×4 頂替', () async {
      when(
        () => mockDb.getEPSHistory(any()),
      ).thenAnswer((_) async => [createEps()]);
      when(() => mockDb.getLatestQuarterMetrics(any())).thenAnswer(
        (_) async =>
            (date: DateTime(2026, 9, 30), metrics: {'IncomeAfterTaxes': 100.0}),
      );
      when(
        () => mockDb.getROEHistoryBatch(any()),
      ).thenAnswer((_) async => <String, List<FinancialDataEntry>>{});

      final result = await loader.loadAll('2330');

      expect(
        result.quarterMetrics.containsKey('ROE'),
        isFalse,
        reason: '「資料不齊不產生該季 ROE」正是新口徑的設計,不得回退舊公式',
      );
      expect(result.quarterDate, DateTime(2026, 9, 30));
      expect(result.roeQuarterDate, isNull);
    });

    test('loads EPS and quarter metrics', () async {
      final epsData = [createEps()];
      when(() => mockDb.getEPSHistory(any())).thenAnswer((_) async => epsData);
      when(() => mockDb.getLatestQuarterMetrics(any())).thenAnswer(
        (_) async =>
            (date: DateTime(2026, 9, 30), metrics: {'GrossMargin': 50.0}),
      );

      final result = await loader.loadAll('2330');

      expect(result.epsData, hasLength(1));
      expect(result.quarterMetrics['GrossMargin'], 50.0);
    });

    test('skips quarter metrics when no EPS data', () async {
      when(
        () => mockDb.getEPSHistory(any()),
      ).thenAnswer((_) async => <FinancialDataEntry>[]);

      final result = await loader.loadAll('2330');

      expect(result.epsData, isEmpty);
      expect(result.quarterMetrics, isEmpty);
      verifyNever(() => mockDb.getLatestQuarterMetrics(any()));
      expect(result.quarterDate, isNull);
      expect(result.roeQuarterDate, isNull);
    });

    test('DB 已有 ROE 時不覆寫(getLatestQuarterMetrics 先行)', () async {
      // 本測試原本斷言 `IncomeAfterTaxes × 4 ÷ Equity × 100 = 100.0`——
      // 那是舊口徑的**守護者**,把 2026-08-15 已判定為錯的公式釘死在
      // 測試裡(2026-08-29 DAO 稽核 H1)。ROE 現在一律由
      // getROEHistoryBatch 供應,這條改為釘「DB 已有值就不再取」。
      when(
        () => mockDb.getEPSHistory(any()),
      ).thenAnswer((_) async => [createEps(date: DateTime(2025, 11, 14))]);
      when(() => mockDb.getLatestQuarterMetrics(any())).thenAnswer(
        (_) async => (
          date: DateTime(2026, 9, 30),
          metrics: {'ROE': 18.5, 'IncomeAfterTaxes': 50000.0},
        ),
      );

      final result = await loader.loadAll('2330');

      expect(result.quarterMetrics['ROE'], 18.5);
      verifyNever(() => mockDb.getROEHistoryBatch(any()));
      expect(result.quarterDate, DateTime(2026, 9, 30));
      expect(result.roeQuarterDate, DateTime(2026, 9, 30));
    });

    test('handles EPS error gracefully', () async {
      when(
        () => mockDb.getEPSHistory(any()),
      ).thenAnswer((_) async => throw Exception('DB error'));

      final result = await loader.loadAll('2330');

      expect(result.epsData, isEmpty);
      expect(result.quarterMetrics, isEmpty);
    });
  });
}
