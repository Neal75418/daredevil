import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/core/utils/taiwan_time.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/finmind_client.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/data/repositories/insider_repository.dart';
import 'package:daredevil/core/constants/chip_strength.dart';
import 'package:daredevil/core/constants/market_index_names.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/domain/models/market_overview_models.dart';
import 'package:daredevil/domain/services/chip_analysis_service.dart';
import 'package:daredevil/domain/services/data_sync_service.dart';
import 'package:daredevil/domain/services/rule_accuracy_service.dart';
import 'package:daredevil/domain/services/technical_indicator_service.dart';
import 'package:daredevil/presentation/providers/data_update_epoch_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/stock_detail_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/stock_detail_header.dart';

// ==========================================
// Mocks
// ==========================================

class MockAppDatabase extends Mock implements AppDatabase {}

class MockFinMindClient extends Mock implements FinMindClient {}

class MockInsiderRepository extends Mock implements InsiderRepository {}

class MockTpexClient extends Mock implements TpexClient {}

class MockTwseClient extends Mock implements TwseClient {}

class MockDataSyncService extends Mock implements DataSyncService {}

class MockRuleAccuracyService extends Mock implements RuleAccuracyService {}

class MockWatchlistNotifier extends Notifier<WatchlistState>
    with Mock
    implements WatchlistNotifier {
  @override
  WatchlistState build() => WatchlistState();

  @override
  Future<bool> addStock(String symbol) async => true;

  @override
  Future<bool> removeStock(String symbol) async => true;
}

class MockAppClock extends Mock implements AppClock {}

// ==========================================
// Test Helpers
// ==========================================

const _testSymbol = '2330';
final _defaultDate = DateTime(2026, 2, 13);

/// 加權收盤：到 [_defaultDate] 連漲 80 天（多頭排列），隔天跌到 MA20 下方
/// （均線糾結），第三天又漲回多頭
final _stageDays = [
  for (var i = 79; i >= 0; i--) _defaultDate.subtract(Duration(days: i)),
];
final List<DatedValue> _stageCloses = [
  for (var i = 0; i < 80; i++) (date: _stageDays[i], value: 100.0 + i),
  (date: _defaultDate.add(const Duration(days: 1)), value: 150.0),
  (date: _defaultDate.add(const Duration(days: 2)), value: 200.0),
];

/// [closes] 轉成 DB 的加權指數列
List<MarketIndexEntry> _taiexRows(List<DatedValue> closes) => [
  for (final (i, p) in closes.indexed)
    MarketIndexEntry(
      id: i,
      date: p.date,
      name: MarketIndexNames.taiex,
      close: p.value,
      change: 0,
      changePercent: 0,
      createdAt: p.date,
    ),
];

StockMasterEntry createStock({
  String symbol = _testSymbol,
  String name = '台積電',
  String market = 'TWSE',
}) {
  return StockMasterEntry(
    symbol: symbol,
    name: name,
    market: market,
    industry: '半導體',
    isActive: true,
    updatedAt: _defaultDate,
  );
}

DailyPriceEntry createPrice({
  String symbol = _testSymbol,
  DateTime? date,
  double close = 600.0,
}) {
  final d = date ?? _defaultDate;
  return DailyPriceEntry(
    symbol: symbol,
    date: d,
    open: close * 0.99,
    high: close * 1.02,
    low: close * 0.98,
    close: close,
    volume: 50000,
  );
}

DailyAnalysisEntry createAnalysis({
  String symbol = _testSymbol,
  DateTime? date,
  double score = 75.0,
}) {
  return DailyAnalysisEntry(
    symbol: symbol,
    date: date ?? _defaultDate,
    scoreShort: score,
    scoreLong: score,
    trendState: 'BULLISH',
    reversalState: '',
    computedAt: date ?? _defaultDate,
  );
}

DailyReasonEntry createReason({
  String symbol = _testSymbol,
  DateTime? date,
  int rank = 1,
  String reasonType = 'GOLDEN_CROSS',
}) {
  return DailyReasonEntry(
    symbol: symbol,
    date: date ?? _defaultDate,
    rank: rank,
    reasonType: reasonType,
    evidenceJson: '{}',
    ruleScoreShort: 10.0,
    ruleScoreLong: 10.0,
  );
}

DailyInstitutionalEntry createInstitutional({
  String symbol = _testSymbol,
  DateTime? date,
  double foreignNet = 1000.0,
}) {
  return DailyInstitutionalEntry(
    symbol: symbol,
    date: date ?? _defaultDate,
    foreignNet: foreignNet,
    investmentTrustNet: 500.0,
    dealerNet: -200.0,
  );
}

/// 帶漲跌價差的價格列（[createPrice] 不帶）
DailyPriceEntry _pricedRow(DateTime date, double? close, {double? change}) =>
    DailyPriceEntry(
      symbol: _testSymbol,
      date: date,
      close: close,
      volume: 50000,
      priceChange: change,
    );

/// 支撐 100、壓力 120 的分析：收盤在兩者之間時摘要寫距離，低於 100 寫已跌破
DailyAnalysisEntry _analysisWithLevels(DateTime date) => DailyAnalysisEntry(
  symbol: _testSymbol,
  date: date,
  scoreShort: 50,
  scoreLong: 50,
  trendState: 'UP',
  reversalState: 'NONE',
  supportLevel: 100,
  resistanceLevel: 120,
  computedAt: date,
);

// ==========================================
// Tests
// ==========================================

void main() {
  late MockAppDatabase mockDb;
  late MockFinMindClient mockFinMind;
  late MockInsiderRepository mockInsiderRepo;
  late MockDataSyncService mockDataSyncService;
  late MockRuleAccuracyService mockRuleAccuracy;
  late MockAppClock mockClock;
  late ProviderContainer container;

  /// 設定 loadData 所需的所有 mock 行為
  void setupLoadDataMocks({
    StockMasterEntry? stock,
    List<DailyPriceEntry>? priceHistory,
    List<DailyPriceEntry>? recentPrices,
    DailyAnalysisEntry? analysis,
    List<DailyReasonEntry>? reasons,
    List<DailyInstitutionalEntry>? instHistory,
    bool isInWatchlist = false,
    DateTime? latestDataDate,
    List<DatedValue> taiexCloses = const [],
    Map<String, Set<DateTime>> marketDates = const {},
  }) {
    final defaultPriceHistory =
        priceHistory ??
        [
          createPrice(date: DateTime(2026, 2, 12), close: 595.0),
          createPrice(date: _defaultDate, close: 600.0),
        ];
    final defaultRecentPrices =
        recentPrices ??
        [
          createPrice(date: _defaultDate, close: 600.0),
          createPrice(date: DateTime(2026, 2, 12), close: 595.0),
        ];
    final defaultInstHistory =
        instHistory ?? [createInstitutional(date: _defaultDate)];

    when(
      () => mockDb.getLatestDataDate(),
    ).thenAnswer((_) async => latestDataDate ?? _defaultDate);
    when(
      () => mockDb.getStock(_testSymbol),
    ).thenAnswer((_) async => stock ?? createStock());
    when(
      () => mockDb.getPriceHistory(
        _testSymbol,
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) async => defaultPriceHistory);
    when(
      () => mockDb.getRecentPrices(_testSymbol, count: 2),
    ).thenAnswer((_) async => defaultRecentPrices);
    when(
      () => mockDb.getAnalysis(_testSymbol, any()),
    ).thenAnswer((_) async => analysis ?? createAnalysis());
    when(
      () => mockDb.getReasons(_testSymbol, any()),
    ).thenAnswer((_) async => reasons ?? [createReason()]);
    when(
      () => mockDb.getInstitutionalHistory(
        _testSymbol,
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) async => defaultInstHistory);
    when(
      () => mockDb.getInstitutionalMarketDates(
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) async => marketDates);
    when(
      () => mockDb.isInWatchlist(_testSymbol),
    ).thenAnswer((_) async => isInWatchlist);
    when(
      () => mockDb.getIndexHistoryBatch(
        any(),
        days: any(named: 'days'),
        now: any(named: 'now'),
      ),
    ).thenAnswer(
      (_) async => {MarketIndexNames.taiex: _taiexRows(taiexCloses)},
    );

    // DataSyncService
    when(
      () => mockDataSyncService.synchronizeDataDates(any(), any()),
    ).thenReturn((
      latestPrice: defaultPriceHistory.last,
      institutionalHistory: defaultInstHistory,
      dataDate: _defaultDate,
      hasDataMismatch: false,
    ));
  }

  setUpAll(() {
    registerFallbackValue(DateTime(2026));
    registerFallbackValue(<String>[]);
    registerFallbackValue(<DailyPriceEntry>[]);
    registerFallbackValue(<DailyInstitutionalEntry>[]);
  });

  setUp(() {
    mockDb = MockAppDatabase();
    mockFinMind = MockFinMindClient();
    mockInsiderRepo = MockInsiderRepository();
    mockDataSyncService = MockDataSyncService();
    mockRuleAccuracy = MockRuleAccuracyService();
    mockClock = MockAppClock();

    when(() => mockClock.now()).thenReturn(_defaultDate);

    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(mockDb),
        finMindClientProvider.overrideWithValue(mockFinMind),
        insiderRepositoryProvider.overrideWithValue(mockInsiderRepo),
        dataSyncServiceProvider.overrideWithValue(mockDataSyncService),
        ruleAccuracyServiceProvider.overrideWithValue(mockRuleAccuracy),
        appClockProvider.overrideWithValue(mockClock),
        watchlistProvider.overrideWith(() => MockWatchlistNotifier()),
      ],
    );
  });

  tearDown(() {
    container.dispose();
  });

  /// 分析與理由是 [_defaultDate] 的隔天，股價（對齊法人）仍是 [_defaultDate]
  void setupAnalysisAfterPriceMocks() {
    final analysisDay = _defaultDate.add(const Duration(days: 1));
    setupLoadDataMocks(
      latestDataDate: analysisDay,
      analysis: createAnalysis(date: analysisDay),
      reasons: [createReason(date: analysisDay)],
      taiexCloses: _stageCloses,
    );
  }

  // ==========================================
  // StockDetailNotifier.loadData
  // ==========================================

  // 基本面的查詢：營收（6 個月，年增率 [yoy]）、EPS、估值都有，錯誤只會來自
  // 股利
  void stubFundamentalsReads({
    Exception? dividendError,
    double per = 20,
    double? yoy,
  }) {
    when(
      () => mockDb.getValuationHistory(
        _testSymbol,
        startDate: any(named: 'startDate'),
      ),
    ).thenAnswer(
      (_) async => [
        StockValuationEntry(
          symbol: _testSymbol,
          date: _defaultDate,
          per: per,
          pbr: 5,
          dividendYield: 2,
        ),
      ],
    );
    when(
      () => mockDb.getMonthlyRevenueHistory(
        _testSymbol,
        startDate: any(named: 'startDate'),
      ),
    ).thenAnswer(
      (_) async => [
        for (var m = 1; m <= 6; m++)
          MonthlyRevenueEntry(
            symbol: _testSymbol,
            date: DateTime(2025, m + 1, 10),
            revenueYear: 2025,
            revenueMonth: m,
            revenue: 1e9,
            yoyGrowth: yoy,
          ),
      ],
    );
    when(() => mockDb.getEPSHistory(_testSymbol)).thenAnswer(
      (_) async => [
        FinancialDataEntry(
          symbol: _testSymbol,
          date: DateTime(2025, 11, 14),
          statementType: 'INCOME',
          dataType: 'EPS',
          value: 5,
        ),
      ],
    );
    when(() => mockDb.getLatestQuarterMetrics(_testSymbol)).thenAnswer(
      (_) async => (date: DateTime(2025, 9, 30), metrics: {'ROE': 20.0}),
    );
    when(
      () => mockDb.getDividendDistributions(_testSymbol),
    ).thenAnswer((_) async => []);
    if (dividendError != null) {
      when(() => mockDb.getDividendListings()).thenThrow(dividendError);
    } else {
      when(() => mockDb.getDividendListings()).thenAnswer((_) async => []);
    }
    when(
      () => mockDb.getDividendMonthLedgerEntries(),
    ).thenAnswer((_) async => []);
    when(() => mockDb.getDividendUnresolved()).thenAnswer((_) async => []);
    when(
      () => mockDb.getDividendMissingPriceKeys(),
    ).thenAnswer((_) async => <(String, DateTime)>{});
  }

  // 董監分頁的查詢：近 12 個月，舊到新
  void stubInsiderTab({
    required List<InsiderHoldingEntry> history,
    List<InsiderTransferEntry> transfers = const [],
  }) {
    when(
      () => mockInsiderRepo.getInsiderHoldingHistory(
        _testSymbol,
        months: any(named: 'months'),
      ),
    ).thenAnswer((_) async => List.of(history));
    when(
      () => mockDb.getRecentTransfers(_testSymbol, limit: any(named: 'limit')),
    ).thenAnswer((_) async => List.of(transfers));
  }

  // 籌碼分頁的查詢：最新幾筆，新到舊
  void stubChipTab({required List<InsiderHoldingEntry> recent}) {
    when(
      () => mockDb.getDayTradingHistory(
        _testSymbol,
        startDate: any(named: 'startDate'),
      ),
    ).thenAnswer((_) async => <DayTradingEntry>[]);
    when(
      () => mockDb.getShareholdingHistory(
        _testSymbol,
        startDate: any(named: 'startDate'),
      ),
    ).thenAnswer((_) async => <ShareholdingEntry>[]);
    when(
      () => mockDb.getMarginTradingHistory(
        _testSymbol,
        startDate: any(named: 'startDate'),
      ),
    ).thenAnswer((_) async => <MarginTradingEntry>[]);
    when(
      () => mockDb.getLatestHoldingDistribution(_testSymbol),
    ).thenAnswer((_) async => <HoldingDistributionEntry>[]);
    when(
      () => mockDb.getRecentInsiderHoldings(
        _testSymbol,
        months: any(named: 'months'),
      ),
    ).thenAnswer((_) async => List.of(recent));
  }

  group('StockDetailNotifier.loadData', () {
    test('initial state has correct defaults', () {
      setupLoadDataMocks();

      final state = container.read(stockDetailProvider(_testSymbol));

      expect(state.loading.isLoading, isFalse);
      expect(state.price.stock, isNull);
      expect(state.error, isNull);
    });

    test('sets loading state and loads all data', () async {
      setupLoadDataMocks();

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      final loadFuture = notifier.loadData();

      // 驗證 loading 狀態
      expect(
        container.read(stockDetailProvider(_testSymbol)).loading.isLoading,
        isTrue,
      );

      await loadFuture;

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.loading.isLoading, isFalse);
      expect(state.error, isNull);
      expect(state.price.stock, isNotNull);
      expect(state.price.stock!.name, equals('台積電'));
      expect(state.price.latestPrice, isNotNull);
      expect(state.price.priceHistory, hasLength(2));
      expect(state.reasons, hasLength(1));
      expect(state.chip.institutionalHistory, hasLength(1));
      expect(state.aiSummary, isNotNull);
      expect(state.dataDate, equals(_defaultDate));
    });

    test('handles missing stock gracefully', () async {
      setupLoadDataMocks();
      when(() => mockDb.getStock(_testSymbol)).thenAnswer((_) async => null);

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.loading.isLoading, isFalse);
      expect(state.error, isNull);
      expect(state.price.stock, isNull);
      expect(state.stockName, isNull);
    });

    test('falls back to API when DB has no institutional data', () async {
      setupLoadDataMocks(instHistory: []);
      when(
        () => mockDb.getInstitutionalHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => <DailyInstitutionalEntry>[]);

      // Mock FinMindClient.getInstitutionalData
      when(
        () => mockFinMind.getInstitutionalData(
          stockId: any(named: 'stockId'),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => <FinMindInstitutional>[]);

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.loading.isLoading, isFalse);
      expect(state.error, isNull);

      // 驗證確實呼叫了 API fallback
      verify(
        () => mockFinMind.getInstitutionalData(
          stockId: any(named: 'stockId'),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).called(1);
    });

    test('handles error gracefully', () async {
      when(
        () => mockDb.getLatestDataDate(),
      ).thenThrow(Exception('Database corrupted'));

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.loading.isLoading, isFalse);
      expect(state.error, isNotNull);
      expect(state.error, isNotEmpty);
    });

    test('clears previous error on successful load', () async {
      // 先觸發錯誤
      when(
        () => mockDb.getLatestDataDate(),
      ).thenThrow(Exception('First error'));

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      expect(container.read(stockDetailProvider(_testSymbol)).error, isNotNull);

      // 重設 mock 為成功
      setupLoadDataMocks();
      await notifier.loadData();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.error, isNull);
      expect(state.price.stock, isNotNull);
    });

    test('handles null latestDataDate', () async {
      setupLoadDataMocks();
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) async => null);

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.loading.isLoading, isFalse);
      expect(state.error, isNull);
    });

    test('sets isInWatchlist from DB', () async {
      setupLoadDataMocks(isInWatchlist: true);

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.isInWatchlist, isTrue);
    });

    test('handles data mismatch correctly', () async {
      final priceHistory = [
        createPrice(date: DateTime(2026, 2, 11), close: 590.0),
        createPrice(date: DateTime(2026, 2, 12), close: 595.0),
        createPrice(date: _defaultDate, close: 600.0),
      ];

      setupLoadDataMocks(priceHistory: priceHistory);

      when(
        () => mockDataSyncService.synchronizeDataDates(any(), any()),
      ).thenReturn((
        latestPrice: priceHistory[1],
        institutionalHistory: [
          createInstitutional(date: DateTime(2026, 2, 12)),
        ],
        dataDate: DateTime(2026, 2, 12),
        hasDataMismatch: true,
      ));

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.hasDataMismatch, isTrue);
      expect(state.dataDate, equals(DateTime(2026, 2, 12)));
    });

    test('with empty reasons', () async {
      setupLoadDataMocks(reasons: []);

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.reasons, isEmpty);
    });
  });

  // ==========================================
  // StockDetailNotifier.toggleWatchlist
  // ==========================================

  group('StockDetailNotifier.toggleWatchlist', () {
    test('adds to watchlist when not in watchlist', () async {
      setupLoadDataMocks(isInWatchlist: false);

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      await notifier.toggleWatchlist();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.isInWatchlist, isTrue);
    });

    test('removes from watchlist when in watchlist', () async {
      setupLoadDataMocks(isInWatchlist: true);

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      await notifier.toggleWatchlist();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.isInWatchlist, isFalse);
    });
  });

  // ==========================================
  // StockDetailNotifier.loadFundamentals
  // ==========================================

  group('StockDetailNotifier.loadFundamentals', () {
    test('handles error gracefully', () async {
      setupLoadDataMocks();

      when(
        () => mockDb.getValuationHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenThrow(Exception('Valuation API error'));

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      await notifier.loadFundamentals();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.loading.isLoadingFundamentals, isFalse);
      expect(state.error, isNull);
    });

    test('🚨 營收、估值載入後重產摘要：大盤位階仍算到分析那天', () async {
      setupAnalysisAfterPriceMocks();
      stubFundamentalsReads();

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      final loaded = container.read(stockDetailProvider(_testSymbol)).aiSummary;
      await notifier.loadFundamentals();

      final summary = container
          .read(stockDetailProvider(_testSymbol))
          .aiSummary;
      expect(summary, isNot(same(loaded)), reason: '營收、估值到了要重產摘要');
      expect(summary!.overallLines, contains('summary.overallMarketNeutral'));
    });

    // 頁面對齊法人退回前一天（state.price.latestPrice），摘要用的是分析日那筆
    test('🚨 營收、估值載入後重產摘要：仍用分析日的價格，不用頁面對齊後的那筆', () async {
      final y = _defaultDate.subtract(const Duration(days: 1));
      final yesterdayRow = _pricedRow(y, 95, change: -5);
      final todayRow = _pricedRow(_defaultDate, 104.5, change: 9.5);
      final inst = [createInstitutional(date: y)];
      setupLoadDataMocks(
        priceHistory: [yesterdayRow, todayRow],
        recentPrices: [todayRow, yesterdayRow],
        analysis: _analysisWithLevels(_defaultDate),
        reasons: [createReason(reasonType: 'ROE_EXCELLENT')],
        instHistory: inst,
      );
      when(
        () => mockDataSyncService.synchronizeDataDates(any(), any()),
      ).thenReturn((
        latestPrice: yesterdayRow,
        institutionalHistory: inst,
        dataDate: y,
        hasDataMismatch: true,
      ));
      stubFundamentalsReads();

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      final loaded = container.read(stockDetailProvider(_testSymbol)).aiSummary;
      await notifier.loadFundamentals();

      final state = container.read(stockDetailProvider(_testSymbol));
      final summary = state.aiSummary!;
      expect(summary, isNot(same(loaded)), reason: '營收、估值到了要重產摘要');
      expect(state.price.latestPrice!.date, y, reason: '頁面仍對齊法人那天');
      expect(
        summary.overallLines,
        contains('summary.overallSupport'),
        reason: '今天收盤 104.5 在支撐 100 與壓力 120 之間',
      );
      expect(summary.keySignals, contains('summary.limitUp'));
      expect(
        summary.supportingData,
        contains('summary.institutionalFlowDated'),
      );
      expect(state.summaryDate, _defaultDate, reason: '重產摘要不能把摘要日清掉');
      expect(
        summary.keySignals,
        contains('summary.roeExcellent'),
        reason: '重產仍帶著載入時的理由',
      );
      expect(
        summary.supportingData,
        contains('summary.peOvervalued'),
        reason: '剛載到的本益比 20 倍要進摘要',
      );
    });

    test('🚨 重載後這檔沒有分析：再載基本面，摘要仍是沒有訊號（不拿上一輪的分析）', () async {
      final y = _defaultDate.subtract(const Duration(days: 1));
      final yesterdayRow = _pricedRow(y, 104.5, change: 4.5);
      final todayRow = _pricedRow(_defaultDate, 95, change: -9.5);
      setupLoadDataMocks(
        latestDataDate: y,
        priceHistory: [yesterdayRow],
        recentPrices: [yesterdayRow],
        analysis: _analysisWithLevels(y),
        reasons: [createReason(date: y)],
        instHistory: [createInstitutional(date: y)],
      );
      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      expect(
        container
            .read(stockDetailProvider(_testSymbol))
            .aiSummary!
            .overallLines,
        contains('summary.overallSupport'),
      );

      // 每日更新後重載：分析日是今天，這檔今天沒有分析
      setupLoadDataMocks(
        priceHistory: [yesterdayRow, todayRow],
        recentPrices: [todayRow, yesterdayRow],
        reasons: [],
        instHistory: [createInstitutional(date: _defaultDate)],
      );
      when(
        () => mockDb.getAnalysis(_testSymbol, any()),
      ).thenAnswer((_) async => null);
      await notifier.loadData();
      expect(
        container
            .read(stockDetailProvider(_testSymbol))
            .aiSummary!
            .overallLines,
        ['summary.overallNoSignals'],
      );

      stubFundamentalsReads();
      await notifier.loadFundamentals();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.fundamentals.revenueHistory, isNotEmpty);
      expect(state.aiSummary!.overallLines, ['summary.overallNoSignals']);
    });

    test('基本面比個股資料先載完：不產生摘要，個股資料載入時帶著估值一起算', () async {
      setupLoadDataMocks();
      stubFundamentalsReads();
      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );

      await notifier.loadFundamentals();

      final early = container.read(stockDetailProvider(_testSymbol));
      expect(early.fundamentals.latestPER, isNotNull);
      expect(early.fundamentalsError, isNull);
      expect(early.aiSummary, isNull);

      await notifier.loadData();

      expect(
        container
            .read(stockDetailProvider(_testSymbol))
            .aiSummary!
            .supportingData,
        contains('summary.peOvervalued'),
        reason: '先載到的本益比 20 倍要進摘要',
      );
    });

    test('🚨 股利資料建置中（新安裝、尚無完整度事實）：頁首不出現錯誤', () async {
      setupLoadDataMocks();
      stubFundamentalsReads();

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      await notifier.loadFundamentals();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.fundamentals.dividendSummary!.allBuilding, isTrue);
      expect(state.fundamentalsError, isNull);
    });

    test('損益表與 ROE 的季別寫進狀態', () async {
      setupLoadDataMocks();
      stubFundamentalsReads();
      // ROE 不在損益表那一季，由 DAO 另算到較舊的一季
      when(() => mockDb.getLatestQuarterMetrics(_testSymbol)).thenAnswer(
        (_) async =>
            (date: DateTime(2025, 9, 30), metrics: {'IncomeAfterTaxes': 1.0}),
      );
      when(() => mockDb.getROEHistoryBatch([_testSymbol])).thenAnswer(
        (_) async => {
          _testSymbol: [
            FinancialDataEntry(
              symbol: _testSymbol,
              date: DateTime(2025, 6, 30),
              statementType: 'ROE',
              dataType: 'ROE',
              value: 12,
            ),
          ],
        },
      );

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      await notifier.loadFundamentals();

      final fundamentals = container
          .read(stockDetailProvider(_testSymbol))
          .fundamentals;
      expect(fundamentals.latestQuarterDate, DateTime(2025, 9, 30));
      expect(fundamentals.roeQuarterDate, DateTime(2025, 6, 30));
    });

    test('股利讀取失敗：頁首錯誤含「股利」（可重試）', () async {
      setupLoadDataMocks();
      stubFundamentalsReads(dividendError: Exception('db locked'));

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      await notifier.loadFundamentals();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.fundamentals.dividendSummary, isNull);
      expect(state.fundamentalsError, '部分基本面資料暫無法取得（股利）');

      // 有錯誤就不跳過：再呼叫一次會重讀
      await notifier.loadFundamentals();
      verify(() => mockDb.getDividendListings()).called(2);
    });

    group('重讀：讀到的換新，沒讀到的留著先前的', () {
      // 這一輪：資料庫與 API 都沒有估值
      void stubNoValuation() {
        when(
          () => mockDb.getValuationHistory(
            _testSymbol,
            startDate: any(named: 'startDate'),
          ),
        ).thenAnswer((_) async => []);
        when(
          () => mockFinMind.getPERData(
            stockId: any(named: 'stockId'),
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).thenAnswer((_) async => []);
      }

      // 這一輪：資料庫與 API 都沒有營收
      void stubNoRevenue() {
        when(
          () => mockDb.getMonthlyRevenueHistory(
            _testSymbol,
            startDate: any(named: 'startDate'),
          ),
        ).thenAnswer((_) async => []);
        when(
          () => mockFinMind.getMonthlyRevenue(
            stockId: any(named: 'stockId'),
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).thenAnswer((_) async => []);
      }

      test('先前讀到過、這一輪沒讀到：留著先前的，錯誤訊息寫明哪幾項是先前的', () async {
        setupLoadDataMocks();
        // 第一輪：股利讀取失敗（有缺項，再呼叫會重讀），其餘都有
        stubFundamentalsReads(dividendError: Exception('db locked'));
        final notifier = container.read(
          stockDetailProvider(_testSymbol).notifier,
        );
        await notifier.loadData();
        await notifier.loadFundamentals();
        final first = container
            .read(stockDetailProvider(_testSymbol))
            .fundamentals;
        expect(first.latestPER, isNotNull, reason: '前置');
        expect(first.latestQuarterDate, isNotNull, reason: '前置');
        expect(first.roeQuarterDate, isNotNull, reason: '前置');
        expect(first.revenueHistory, isNotEmpty, reason: '前置');
        expect(first.epsHistory, isNotEmpty, reason: '前置');
        expect(first.latestQuarterMetrics, isNotEmpty, reason: '前置');

        // 第二輪：只有股利讀到；估值、營收、損益表都沒有
        stubFundamentalsReads();
        stubNoValuation();
        stubNoRevenue();
        when(
          () => mockDb.getEPSHistory(_testSymbol),
        ).thenAnswer((_) async => []);
        await notifier.loadFundamentals();

        final state = container.read(stockDetailProvider(_testSymbol));
        final second = state.fundamentals;
        expect(second.dividendSummary, isNotNull, reason: '讀到的照樣換新');
        expect(second.latestPER, same(first.latestPER));
        expect(second.latestQuarterDate, first.latestQuarterDate);
        expect(second.roeQuarterDate, first.roeQuarterDate);
        expect(second.revenueHistory, same(first.revenueHistory));
        expect(second.epsHistory, same(first.epsHistory));
        expect(second.latestQuarterMetrics, same(first.latestQuarterMetrics));
        expect(
          state.fundamentalsError,
          '部分基本面資料暫無法取得（營收、每股盈餘、估值、獲利能力），'
          '營收、每股盈餘、估值、獲利能力顯示的是先前讀到的內容',
        );
        expect(
          StockHeaderData.fromState(state).missingDomains,
          isNot(contains('stockDetail.domain.valuation')),
          reason: '畫面上有本益比，頁頭不說缺估值',
        );
      });

      test('從沒讀到過的項目：錯誤訊息只說缺，不說是先前的', () async {
        setupLoadDataMocks();
        // 第一輪：營收從來沒有，估值有
        stubFundamentalsReads();
        stubNoRevenue();
        final notifier = container.read(
          stockDetailProvider(_testSymbol).notifier,
        );
        await notifier.loadData();
        await notifier.loadFundamentals();
        expect(
          container.read(stockDetailProvider(_testSymbol)).fundamentalsError,
          '部分基本面資料暫無法取得（營收）',
        );

        // 第二輪：估值也沒讀到
        stubNoValuation();
        await notifier.loadFundamentals();

        expect(
          container.read(stockDetailProvider(_testSymbol)).fundamentalsError,
          '部分基本面資料暫無法取得（營收、估值），估值顯示的是先前讀到的內容',
        );
      });

      test('新一季的指標沒有 ROE：ROE 的季別跟著清掉，不留上一季的', () async {
        setupLoadDataMocks();
        stubFundamentalsReads(dividendError: Exception('db locked'));
        final notifier = container.read(
          stockDetailProvider(_testSymbol).notifier,
        );
        await notifier.loadData();
        await notifier.loadFundamentals();
        expect(
          container
              .read(stockDetailProvider(_testSymbol))
              .fundamentals
              .roeQuarterDate,
          isNotNull,
          reason: '前置',
        );

        stubFundamentalsReads();
        when(() => mockDb.getLatestQuarterMetrics(_testSymbol)).thenAnswer(
          (_) async => (
            date: DateTime(2025, 12, 31),
            metrics: {'IncomeAfterTaxes': 1.0},
          ),
        );
        when(
          () => mockDb.getROEHistoryBatch([_testSymbol]),
        ).thenAnswer((_) async => {});
        await notifier.loadFundamentals();

        final fundamentals = container
            .read(stockDetailProvider(_testSymbol))
            .fundamentals;
        expect(fundamentals.latestQuarterMetrics, {'IncomeAfterTaxes': 1.0});
        expect(fundamentals.latestQuarterDate, DateTime(2025, 12, 31));
        expect(fundamentals.roeQuarterDate, isNull);
      });

      test('這一輪沒讀到估值與營收：摘要照先前的寫，個股資料再重載也一樣', () async {
        List<String> supporting() => container
            .read(stockDetailProvider(_testSymbol))
            .aiSummary!
            .supportingData;

        setupLoadDataMocks();
        // 第一輪：本益比 3、營收年增 50%（摘要各寫一句）；股利讀取失敗，
        // 再呼叫會重讀
        stubFundamentalsReads(
          dividendError: Exception('db locked'),
          per: 3,
          yoy: 50,
        );
        final fromFirst = containsAll([
          'summary.peUndervalued',
          'summary.revenueYoySurge',
        ]);
        final notifier = container.read(
          stockDetailProvider(_testSymbol).notifier,
        );
        await notifier.loadData();
        await notifier.loadFundamentals();
        expect(supporting(), fromFirst, reason: '前置');

        // 第二輪：估值與營收沒讀到，畫面上留著先前的
        stubFundamentalsReads();
        stubNoValuation();
        stubNoRevenue();
        await notifier.loadFundamentals();
        expect(supporting(), fromFirst);

        // 個股資料重載時摘要用狀態裡的估值與營收重產
        await notifier.loadData();
        expect(supporting(), fromFirst);
      });

      test('先前有股利摘要、這一輪讀取失敗：留著先前的', () async {
        setupLoadDataMocks();
        // 第一輪：沒有每股盈餘（有缺項，再呼叫會重讀），股利讀到
        stubFundamentalsReads();
        when(
          () => mockDb.getEPSHistory(_testSymbol),
        ).thenAnswer((_) async => []);
        final notifier = container.read(
          stockDetailProvider(_testSymbol).notifier,
        );
        await notifier.loadData();
        await notifier.loadFundamentals();
        final first = container.read(stockDetailProvider(_testSymbol));
        expect(first.fundamentals.dividendSummary, isNotNull, reason: '前置');
        expect(
          first.fundamentalsError,
          '部分基本面資料暫無法取得（每股盈餘）',
          reason: '從沒有過季度指標時不列獲利能力',
        );

        // 第二輪：股利讀取失敗
        stubFundamentalsReads(dividendError: Exception('db locked'));
        await notifier.loadFundamentals();

        final state = container.read(stockDetailProvider(_testSymbol));
        expect(
          state.fundamentals.dividendSummary,
          same(first.fundamentals.dividendSummary),
        );
        expect(state.fundamentalsError, '部分基本面資料暫無法取得（股利），股利顯示的是先前讀到的內容');
      });

      test('整輪失敗（被限流）：上一輪的內容都留著，只記錯誤', () async {
        setupLoadDataMocks();
        // 第一輪：沒有營收（有缺項，再呼叫會重讀），其餘都有
        stubFundamentalsReads();
        stubNoRevenue();
        final notifier = container.read(
          stockDetailProvider(_testSymbol).notifier,
        );
        await notifier.loadData();
        await notifier.loadFundamentals();
        final first = container
            .read(stockDetailProvider(_testSymbol))
            .fundamentals;
        expect(first.dividendSummary, isNotNull, reason: '前置');
        expect(first.latestPER, isNotNull, reason: '前置');
        expect(first.latestQuarterDate, isNotNull, reason: '前置');
        expect(first.roeQuarterDate, isNotNull, reason: '前置');

        // 第二輪：資料庫沒有估值，改問 API 時被限流，整輪拋出
        stubFundamentalsReads();
        when(
          () => mockDb.getValuationHistory(
            _testSymbol,
            startDate: any(named: 'startDate'),
          ),
        ).thenAnswer((_) async => []);
        when(
          () => mockFinMind.getPERData(
            stockId: any(named: 'stockId'),
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).thenAnswer((_) async => throw const RateLimitException());
        await notifier.loadFundamentals();

        final state = container.read(stockDetailProvider(_testSymbol));
        expect(state.fundamentalsError, isNotNull);
        expect(state.loading.isLoadingFundamentals, isFalse);
        expect(state.fundamentals.dividendSummary, same(first.dividendSummary));
        expect(state.fundamentals.latestPER, same(first.latestPER));
        expect(state.fundamentals.latestQuarterDate, first.latestQuarterDate);
        expect(state.fundamentals.roeQuarterDate, first.roeQuarterDate);
        expect(
          state.fundamentals.latestQuarterMetrics,
          same(first.latestQuarterMetrics),
        );
        expect(state.fundamentals.epsHistory, same(first.epsHistory));
        expect(state.fundamentals.revenueHistory, same(first.revenueHistory));
      });
    });
  });

  // ==========================================
  // StockDetailNotifier.loadInsiderData
  // ==========================================

  group('StockDetailNotifier.loadInsiderData', () {
    test('loads insider data from DB', () async {
      setupLoadDataMocks();

      final insiderData = <InsiderHoldingEntry>[
        InsiderHoldingEntry(
          symbol: _testSymbol,
          dataYear: 2026,
          dataMonth: 1,
          date: _defaultDate,
          pledgeRatio: 5.0,
        ),
      ];

      when(
        () => mockInsiderRepo.getInsiderHoldingHistory(
          _testSymbol,
          months: any(named: 'months'),
        ),
      ).thenAnswer((_) async => insiderData);
      when(
        () =>
            mockDb.getRecentTransfers(_testSymbol, limit: any(named: 'limit')),
      ).thenAnswer((_) async => <InsiderTransferEntry>[]);

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      await notifier.loadInsiderData();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.chip.insiderHistory, hasLength(1));
      expect(state.loading.isLoadingInsider, isFalse);
    });

    test('skips when already loaded', () async {
      setupLoadDataMocks();

      final insiderData = <InsiderHoldingEntry>[
        InsiderHoldingEntry(
          symbol: _testSymbol,
          dataYear: 2026,
          dataMonth: 1,
          date: _defaultDate,
          pledgeRatio: 5.0,
        ),
      ];

      when(
        () => mockInsiderRepo.getInsiderHoldingHistory(
          _testSymbol,
          months: any(named: 'months'),
        ),
      ).thenAnswer((_) async => insiderData);
      when(
        () =>
            mockDb.getRecentTransfers(_testSymbol, limit: any(named: 'limit')),
      ).thenAnswer((_) async => <InsiderTransferEntry>[]);

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      await notifier.loadInsiderData();
      await notifier.loadInsiderData(); // 第二次應跳過

      verify(
        () => mockInsiderRepo.getInsiderHoldingHistory(
          _testSymbol,
          months: any(named: 'months'),
        ),
      ).called(1);
    });
  });

  // ==========================================
  // StockDetailNotifier.loadChipData
  // ==========================================

  group('StockDetailNotifier.loadChipData', () {
    test('loads all chip data', () async {
      setupLoadDataMocks();

      when(
        () => mockDb.getDayTradingHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => <DayTradingEntry>[]);
      when(
        () => mockDb.getShareholdingHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => <ShareholdingEntry>[]);
      when(
        () => mockDb.getMarginTradingHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => <MarginTradingEntry>[]);
      when(
        () => mockDb.getLatestHoldingDistribution(_testSymbol),
      ).thenAnswer((_) async => <HoldingDistributionEntry>[]);
      when(
        () => mockDb.getRecentInsiderHoldings(
          _testSymbol,
          months: any(named: 'months'),
        ),
      ).thenAnswer((_) async => <InsiderHoldingEntry>[]);

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      await notifier.loadChipData();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.loading.isLoadingChip, isFalse);
      expect(state.chip.chipStrength, isNotNull);
    });

    test('handles error gracefully', () async {
      setupLoadDataMocks();

      when(
        () => mockDb.getDayTradingHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
        ),
      ).thenThrow(Exception('DB error'));

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      await notifier.loadChipData();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.loading.isLoadingChip, isFalse);
    });
  });

  // ==========================================
  // 董監分頁與籌碼分頁各讀各的董監持股
  // ==========================================

  group('董監分頁與籌碼分頁各讀各的董監持股', () {
    InsiderHoldingEntry holding(int month, {double? pledgeRatio}) =>
        InsiderHoldingEntry(
          symbol: _testSymbol,
          dataYear: 2025,
          dataMonth: month,
          date: DateTime(2025, month, 15),
          pledgeRatio: pledgeRatio,
        );

    final transfer = InsiderTransferEntry(
      symbol: _testSymbol,
      reportDate: DateTime(2025, 12, 20),
      identity: '董事',
      name: '測試',
      transferMethod: '一般交易',
      transferShares: 1000,
      currentHolding: 5000,
    );

    // 一檔每月都有資料的股票：12 個月的窗裡 12 筆，最新 6 筆是 7～12 月
    final twelveMonths = [for (var m = 1; m <= 12; m++) holding(m)];
    final latestSix = [for (var m = 12; m >= 7; m--) holding(m)];

    Future<StockDetailState> open(
      Future<void> Function(StockDetailNotifier notifier) tabs,
    ) async {
      setupLoadDataMocks();
      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      await tabs(notifier);
      return container.read(stockDetailProvider(_testSymbol));
    }

    test('先開籌碼分頁再開董監分頁：轉讓申報與 12 個月的董監持股照樣載入', () async {
      stubChipTab(recent: latestSix);
      stubInsiderTab(history: twelveMonths, transfers: [transfer]);

      final state = await open((notifier) async {
        await notifier.loadChipData();
        await notifier.loadInsiderData();
      });

      expect(state.chip.insiderTransfers, hasLength(1));
      expect(state.chip.insiderHistory.map((e) => e.dataMonth), [
        for (var m = 12; m >= 1; m--) m,
      ]);
      expect(state.chip.recentInsiderHoldings.map((e) => e.dataMonth), [
        for (var m = 12; m >= 7; m--) m,
      ]);
    });

    test('先開董監分頁再開籌碼分頁：籌碼分頁仍讀自己的最新幾筆', () async {
      stubInsiderTab(history: twelveMonths);
      stubChipTab(recent: latestSix);

      final state = await open((notifier) async {
        await notifier.loadInsiderData();
        await notifier.loadChipData();
      });

      verify(
        () => mockDb.getRecentInsiderHoldings(
          _testSymbol,
          months: any(named: 'months'),
        ),
      ).called(1);
      expect(state.chip.recentInsiderHoldings.map((e) => e.dataMonth), [
        for (var m = 12; m >= 7; m--) m,
      ]);
      expect(state.chip.insiderHistory, hasLength(12));
    });

    // 只有 12 個月以前資料的股票：董監分頁的窗裡沒有列，籌碼分頁讀得到舊的那筆
    test('董監分頁沒有資料時，後開的籌碼分頁讀到的舊資料不會出現在董監分頁', () async {
      final old = [holding(1, pledgeRatio: 40)];
      stubInsiderTab(history: const []);
      stubChipTab(recent: old);

      final state = await open((notifier) async {
        await notifier.loadInsiderData();
        await notifier.loadChipData();
      });

      expect(state.chip.insiderHistory, isEmpty);
      expect(state.chip.recentInsiderHoldings, hasLength(1));

      // 籌碼強度照籌碼分頁自己讀到的那筆算（高質押扣分），不因董監分頁
      // 先載入過、而且是空的就少算
      ChipStrengthResult strengthWith(List<InsiderHoldingEntry> insider) =>
          const ChipAnalysisService().compute(
            institutionalHistory: state.chip.institutionalHistory,
            shareholdingHistory: const [],
            marginHistory: const [],
            dayTradingHistory: const [],
            holdingDistribution: const [],
            insiderHistory: insider,
          );
      final strength = state.chip.chipStrength!;
      expect(strengthWith(old).score, lessThan(strengthWith(const []).score));
      expect(strength.score, strengthWith(old).score);
      expect(strength.measuredDomains, strengthWith(old).measuredDomains);
    });

    test('籌碼分頁先讀到舊資料，後開的董監分頁仍照自己的查詢顯示沒有資料', () async {
      stubChipTab(recent: [holding(1, pledgeRatio: 40)]);
      stubInsiderTab(history: const []);

      final state = await open((notifier) async {
        await notifier.loadChipData();
        await notifier.loadInsiderData();
      });

      verify(
        () => mockInsiderRepo.getInsiderHoldingHistory(
          _testSymbol,
          months: any(named: 'months'),
        ),
      ).called(1);
      expect(state.chip.insiderHistory, isEmpty);
      expect(state.chip.recentInsiderHoldings, hasLength(1));
    });

    // 上面幾條的清單是 mock 給的；這條用真的資料庫與真的 InsiderRepository，
    // 守兩個查詢本身的範圍
    group('兩個查詢各自的範圍（真的資料庫）', () {
      late AppDatabase db;
      late ProviderContainer realDb;

      // 每月 1 號出表，2025-10 ～ 2026-12 共 15 筆；時鐘固定在 2026-12-23，
      // 2025-12-01 那筆剛好落在董監分頁窗口的起點上
      final published = [
        for (var i = 0; i < 15; i++) DateTime(2025, 10 + i, 1),
      ];
      int yearMonth(DateTime d) => d.year * 100 + d.month;

      setUp(() async {
        db = AppDatabase.forTesting();
        when(() => mockClock.now()).thenReturn(DateTime(2026, 12, 23));
        realDb = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            finMindClientProvider.overrideWithValue(mockFinMind),
            insiderRepositoryProvider.overrideWithValue(
              InsiderRepository(
                database: db,
                tpexClient: MockTpexClient(),
                twseClient: MockTwseClient(),
                clock: mockClock,
              ),
            ),
            dataSyncServiceProvider.overrideWithValue(mockDataSyncService),
            ruleAccuracyServiceProvider.overrideWithValue(mockRuleAccuracy),
            appClockProvider.overrideWithValue(mockClock),
            watchlistProvider.overrideWith(() => MockWatchlistNotifier()),
          ],
        );

        await db
            .into(db.stockMaster)
            .insert(
              StockMasterCompanion.insert(
                symbol: _testSymbol,
                name: '測試',
                market: 'TWSE',
              ),
            );
        // 故意亂序寫入
        for (final date in [...published.reversed.skip(1), published.last]) {
          final dataMonth = DateTime(date.year, date.month - 1);
          await db
              .into(db.insiderHolding)
              .insert(
                InsiderHoldingCompanion.insert(
                  symbol: _testSymbol,
                  dataYear: dataMonth.year,
                  dataMonth: dataMonth.month,
                  date: date,
                  insiderRatio: const Value(20),
                ),
              );
        }
        await db
            .into(db.insiderTransfer)
            .insert(
              InsiderTransferCompanion.insert(
                symbol: _testSymbol,
                reportDate: DateTime(2026, 12, 20),
                identity: '董事',
                name: '測試',
                transferMethod: '一般交易',
                transferShares: 1000,
                currentHolding: 5000,
              ),
            );
      });

      tearDown(() async {
        realDb.dispose();
        await db.close();
      });

      test('先開籌碼分頁再開董監分頁：籌碼是最新 6 筆，董監是 12 個月前那個月 1 號起的每一筆', () async {
        final notifier = realDb.read(stockDetailProvider(_testSymbol).notifier);
        await notifier.loadChipData();
        await notifier.loadInsiderData();
        final chip = realDb.read(stockDetailProvider(_testSymbol)).chip;

        // 2026-07 ～ 2026-12，新到舊
        expect(chip.recentInsiderHoldings.map((e) => yearMonth(e.date)), [
          for (final d in published.reversed.take(6)) yearMonth(d),
        ]);
        // 窗口從 2025-12-01 起（含當天）：2025-12 ～ 2026-12 共 13 筆，新到舊；
        // 2025-10、2025-11 不在內
        expect(chip.insiderHistory.map((e) => yearMonth(e.date)), [
          for (final d in published.reversed.take(13)) yearMonth(d),
        ]);
        expect(chip.insiderTransfers, hasLength(1));
      });
    });
  });

  // ==========================================
  // primaryRuleAccuracySummaryProvider
  // ==========================================

  group('primaryRuleAccuracySummaryProvider', () {
    test('returns null when no reasons', () async {
      setupLoadDataMocks(reasons: []);

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();

      final result = await container.read(
        primaryRuleAccuracySummaryProvider(_testSymbol).future,
      );

      expect(result, isNull);
    });

    test('uses primary reason with rank=1', () async {
      final reasons = [
        createReason(rank: 2, reasonType: 'VOLUME_BREAKOUT'),
        createReason(rank: 1, reasonType: 'GOLDEN_CROSS'),
      ];

      setupLoadDataMocks(reasons: reasons);

      when(
        () => mockRuleAccuracy.getRuleSummaryText('GOLDEN_CROSS'),
      ).thenAnswer((_) async => '命中率 65%，平均 5 日報酬 +2.3%');

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();

      final result = await container.read(
        primaryRuleAccuracySummaryProvider(_testSymbol).future,
      );

      expect(result, equals('命中率 65%，平均 5 日報酬 +2.3%'));
      verify(
        () => mockRuleAccuracy.getRuleSummaryText('GOLDEN_CROSS'),
      ).called(1);
    });

    test('falls back to first reason when rank=1 not found', () async {
      final reasons = [
        createReason(rank: 2, reasonType: 'VOLUME_BREAKOUT'),
        createReason(rank: 3, reasonType: 'RSI_OVERSOLD'),
      ];

      setupLoadDataMocks(reasons: reasons);

      when(
        () => mockRuleAccuracy.getRuleSummaryText('VOLUME_BREAKOUT'),
      ).thenAnswer((_) async => '量能突破摘要');

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();

      final result = await container.read(
        primaryRuleAccuracySummaryProvider(_testSymbol).future,
      );

      expect(result, equals('量能突破摘要'));
    });
  });

  group('finMindClientProvider 失效重建', () {
    test('invalidate 後 notifier 重建,不得沿用已 dispose 的舊 client', () async {
      // 2026-07-29 審查發現:build() 用 ref.read 快照 client,使用者更新
      // token → finMindClientProvider invalidate → 舊 client 的 Dio 已被
      // close,存活頁面的 API fallback 全打在死連線上被 catch-all 吞掉,
      // 症狀恰為「設了 token 還是沒資料」。watch 語意下 invalidate 應
      // 重建 notifier(state 歸零、重新持有新 client)。
      //
      // override 用 factory 而非 value:每次 invalidate 產生新 instance,
      // 才會通知 dependents(same-value 不通知,測不出 read/watch 差異)。
      setupLoadDataMocks();
      final localContainer = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(mockDb),
          finMindClientProvider.overrideWith((ref) => MockFinMindClient()),
          insiderRepositoryProvider.overrideWithValue(mockInsiderRepo),
          dataSyncServiceProvider.overrideWithValue(mockDataSyncService),
          ruleAccuracyServiceProvider.overrideWithValue(mockRuleAccuracy),
          appClockProvider.overrideWithValue(mockClock),
          watchlistProvider.overrideWith(() => MockWatchlistNotifier()),
        ],
      );
      addTearDown(localContainer.dispose);

      final sub = localContainer.listen(
        stockDetailProvider(_testSymbol),
        (_, _) {},
      );
      addTearDown(sub.close);

      await localContainer
          .read(stockDetailProvider(_testSymbol).notifier)
          .loadData();
      expect(
        localContainer.read(stockDetailProvider(_testSymbol)).price.stock,
        isNotNull,
        reason: '前置:資料已載入',
      );

      localContainer.invalidate(finMindClientProvider);
      await localContainer.pump();
      // 重建會清空 state;自動恢復走 microtask reload,多推幾輪事件圈
      await Future<void>.delayed(Duration.zero);
      await localContainer.pump();
      await Future<void>.delayed(Duration.zero);

      expect(
        localContainer.read(stockDetailProvider(_testSymbol)).price.stock,
        isNotNull,
        reason:
            '重建清空後必須自動重載——否則使用者換個 token，開著的個股頁'
            '變空白，要等下一輪資料更新或重新進頁才恢復',
      );
    });
  });

  group('StockDetailNotifier.loadData 重入', () {
    test('較早發起、較晚完成的載入不得覆蓋較新的結果', () async {
      setupLoadDataMocks();
      final older = DateTime(2026, 2, 12);
      final newer = DateTime(2026, 2, 13);
      final firstDate = Completer<DateTime?>();
      var dateCalls = 0;
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) {
        dateCalls++;
        return dateCalls == 1 ? firstDate.future : Future.value(newer);
      });
      when(
        () => mockDb.getAnalysis(_testSymbol, older),
      ).thenAnswer((_) async => createAnalysis(score: 10));
      when(
        () => mockDb.getAnalysis(_testSymbol, newer),
      ).thenAnswer((_) async => createAnalysis(score: 90));

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      final first = notifier.loadData();
      await notifier.loadData();
      expect(
        container
            .read(stockDetailProvider(_testSymbol))
            .price
            .analysis!
            .scoreShort,
        90,
      );

      firstDate.complete(older);
      await first;

      expect(
        container
            .read(stockDetailProvider(_testSymbol))
            .price
            .analysis!
            .scoreShort,
        90,
        reason: '第一次載入讀到的是更新前的資料，晚到時不得蓋掉第二次的結果',
      );
    });

    test('重建前發起的載入，續行排在自動重載之前（microtask 窗口）：不得寫入舊資料，呼叫端等到自動重載完成', () async {
      // 舊一輪停在 .wait（getStock 未完成）；同一段同步程式裡依序完成它、
      // 重建 notifier——舊一輪的續行 microtask 排在 build() 的自動重載之前
      setupLoadDataMocks();
      final older = DateTime(2026, 2, 12);
      final newer = DateTime(2026, 2, 13);
      var dateCalls = 0;
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) async {
        dateCalls++;
        return dateCalls == 1 ? older : newer;
      });
      when(
        () => mockDb.getAnalysis(_testSymbol, older),
      ).thenAnswer((_) async => createAnalysis(score: 10));
      when(
        () => mockDb.getAnalysis(_testSymbol, newer),
      ).thenAnswer((_) async => createAnalysis(score: 90));
      final blockedStock = Completer<StockMasterEntry?>();
      var stockCalls = 0;
      when(() => mockDb.getStock(_testSymbol)).thenAnswer((_) {
        stockCalls++;
        return stockCalls == 1
            ? blockedStock.future
            : Future.value(createStock());
      });

      final localContainer = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(mockDb),
          finMindClientProvider.overrideWith((ref) => MockFinMindClient()),
          insiderRepositoryProvider.overrideWithValue(mockInsiderRepo),
          dataSyncServiceProvider.overrideWithValue(mockDataSyncService),
          ruleAccuracyServiceProvider.overrideWithValue(mockRuleAccuracy),
          appClockProvider.overrideWithValue(mockClock),
          watchlistProvider.overrideWith(() => MockWatchlistNotifier()),
        ],
      );
      addTearDown(localContainer.dispose);
      final scores = <double?>[];
      final sub = localContainer.listen(
        stockDetailProvider(_testSymbol),
        (_, next) => scores.add(next.price.analysis?.scoreShort),
      );
      addTearDown(sub.close);

      final stale = localContainer
          .read(stockDetailProvider(_testSymbol).notifier)
          .loadData();
      await Future<void>.delayed(Duration.zero);

      blockedStock.complete(createStock());
      localContainer.invalidate(finMindClientProvider);
      localContainer.read(stockDetailProvider(_testSymbol));
      await stale;
      expect(
        localContainer.read(stockDetailProvider(_testSymbol)).hasContent,
        isTrue,
        reason: '呼叫端（_swapTo）在 await 回來時據此切換畫面，不得先於自動重載完成',
      );
      await Future<void>.delayed(Duration.zero);
      await localContainer.pump();
      await Future<void>.delayed(Duration.zero);

      expect(scores, isNot(contains(10)), reason: '重建前的舊資料不得出現在畫面上');
      expect(scores.last, 90);
    });

    test('被取代那一輪的 Future 等到最新一輪寫入後才完成（_swapTo 依此切換）', () async {
      setupLoadDataMocks();
      final older = DateTime(2026, 2, 12);
      final newer = DateTime(2026, 2, 13);
      final firstDate = Completer<DateTime?>();
      final secondDate = Completer<DateTime?>();
      var dateCalls = 0;
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) {
        dateCalls++;
        return dateCalls == 1 ? firstDate.future : secondDate.future;
      });
      when(
        () => mockDb.getAnalysis(_testSymbol, newer),
      ).thenAnswer((_) async => createAnalysis(score: 90));

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      var firstDone = false;
      final first = notifier.loadData().then((_) => firstDone = true);
      final second = notifier.loadData();

      firstDate.complete(older);
      await Future<void>.delayed(Duration.zero);
      expect(firstDone, isFalse, reason: '最新一輪還沒寫入，呼叫端不該以為已載完');

      secondDate.complete(newer);
      await first;
      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.loading.isLoading, isFalse);
      expect(state.price.analysis!.scoreShort, 90);
      await second;
    });

    test('被取代的載入晚到失敗時，不得把錯誤寫進較新的結果', () async {
      setupLoadDataMocks();
      final firstDate = Completer<DateTime?>();
      var dateCalls = 0;
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) {
        dateCalls++;
        return dateCalls == 1 ? firstDate.future : Future.value(_defaultDate);
      });

      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      final first = notifier.loadData();
      await notifier.loadData();

      firstDate.completeError(Exception('Database error'));
      await first;

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.error, isNull);
      expect(state.price.analysis, isNotNull);
    });

    test('重建（換 token）前發起的載入，晚到時不得寫入重建後的 state', () async {
      setupLoadDataMocks();
      final older = DateTime(2026, 2, 12);
      final newer = DateTime(2026, 2, 13);
      final firstDate = Completer<DateTime?>();
      var dateCalls = 0;
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) {
        dateCalls++;
        return dateCalls == 1 ? firstDate.future : Future.value(newer);
      });
      when(
        () => mockDb.getAnalysis(_testSymbol, older),
      ).thenAnswer((_) async => createAnalysis(score: 10));
      when(
        () => mockDb.getAnalysis(_testSymbol, newer),
      ).thenAnswer((_) async => createAnalysis(score: 90));

      // factory override：每次 invalidate 產生新 instance，才會重建 notifier
      final localContainer = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(mockDb),
          finMindClientProvider.overrideWith((ref) => MockFinMindClient()),
          insiderRepositoryProvider.overrideWithValue(mockInsiderRepo),
          dataSyncServiceProvider.overrideWithValue(mockDataSyncService),
          ruleAccuracyServiceProvider.overrideWithValue(mockRuleAccuracy),
          appClockProvider.overrideWithValue(mockClock),
          watchlistProvider.overrideWith(() => MockWatchlistNotifier()),
        ],
      );
      addTearDown(localContainer.dispose);
      final sub = localContainer.listen(
        stockDetailProvider(_testSymbol),
        (_, _) {},
      );
      addTearDown(sub.close);

      final stale = localContainer
          .read(stockDetailProvider(_testSymbol).notifier)
          .loadData();

      // 重建 → build() 排 microtask 自動重載（讀到 newer）
      localContainer.invalidate(finMindClientProvider);
      await localContainer.pump();
      await Future<void>.delayed(Duration.zero);
      await localContainer.pump();
      await Future<void>.delayed(Duration.zero);
      expect(
        localContainer
            .read(stockDetailProvider(_testSymbol))
            .price
            .analysis
            ?.scoreShort,
        90,
        reason: '前置：重建後的自動重載已完成',
      );

      firstDate.complete(older);
      await stale;

      expect(
        localContainer
            .read(stockDetailProvider(_testSymbol))
            .price
            .analysis!
            .scoreShort,
        90,
        reason: '_active 在 build() 重跑時被設回 true，擋不住重建前的載入',
      );
    });
  });

  // 每日評分只替一部分股票寫分析：昨天有分析、今天沒有的股票每天都有
  group('重載：這一輪讀到的結果取代上一輪', () {
    test('🚨 重載後這檔沒有分析：狀態裡沒有分析，頁頭不顯示上一輪的趨勢、支撐、壓力', () async {
      final y = _defaultDate.subtract(const Duration(days: 1));
      setupLoadDataMocks(
        latestDataDate: y,
        analysis: _analysisWithLevels(y),
        reasons: [createReason(date: y)],
      );
      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      final before = StockHeaderData.fromState(
        container.read(stockDetailProvider(_testSymbol)),
      );
      expect(
        (before.trendState, before.support, before.resistance),
        ('UP', 100.0, 120.0),
        reason: '前置：上一輪有分析',
      );

      setupLoadDataMocks(reasons: []);
      when(
        () => mockDb.getAnalysis(_testSymbol, any()),
      ).thenAnswer((_) async => null);
      await notifier.loadData();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.price.analysis, isNull);
      final header = StockHeaderData.fromState(state);
      expect(header.trendState, isNull);
      expect(header.support, isNull);
      expect(header.resistance, isNull);
      expect(header.stockName, isNotNull, reason: '股票與價格這一輪有讀到，照常顯示');
      expect(header.latestClose, 600.0);
    });

    test('重載後 DB 已經沒有這檔的資料：股票、價格、資料日期、摘要日期都跟著清掉', () async {
      final realSync = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(mockDb),
          finMindClientProvider.overrideWithValue(mockFinMind),
          insiderRepositoryProvider.overrideWithValue(mockInsiderRepo),
          dataSyncServiceProvider.overrideWithValue(const DataSyncService()),
          ruleAccuracyServiceProvider.overrideWithValue(mockRuleAccuracy),
          appClockProvider.overrideWithValue(mockClock),
          watchlistProvider.overrideWith(() => MockWatchlistNotifier()),
        ],
      );
      addTearDown(realSync.dispose);
      setupLoadDataMocks();
      final notifier = realSync.read(stockDetailProvider(_testSymbol).notifier);
      await notifier.loadData();
      final loaded = realSync.read(stockDetailProvider(_testSymbol));
      expect(
        [
          loaded.price.stock,
          loaded.price.latestPrice,
          loaded.price.analysis,
          loaded.dataDate,
          loaded.summaryDate,
        ],
        everyElement(isNotNull),
        reason: '前置：上一輪每一項都有值',
      );

      when(() => mockDb.getLatestDataDate()).thenAnswer((_) async => null);
      when(() => mockDb.getStock(_testSymbol)).thenAnswer((_) async => null);
      when(
        () => mockDb.getPriceHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => <DailyPriceEntry>[]);
      when(
        () => mockDb.getRecentPrices(_testSymbol, count: 2),
      ).thenAnswer((_) async => <DailyPriceEntry>[]);
      when(
        () => mockDb.getAnalysis(_testSymbol, any()),
      ).thenAnswer((_) async => null);
      when(
        () => mockDb.getReasons(_testSymbol, any()),
      ).thenAnswer((_) async => <DailyReasonEntry>[]);
      when(
        () => mockDb.getInstitutionalHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => <DailyInstitutionalEntry>[]);
      when(
        () => mockFinMind.getInstitutionalData(
          stockId: any(named: 'stockId'),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => <FinMindInstitutional>[]);
      await notifier.loadData();

      final state = realSync.read(stockDetailProvider(_testSymbol));
      expect(state.error, isNull, reason: '這一輪是讀成功、只是沒有資料');
      expect(state.price.stock, isNull);
      expect(state.price.latestPrice, isNull);
      expect(state.price.priceHistory, isEmpty);
      expect(state.price.analysis, isNull);
      expect(state.dataDate, isNull);
      expect(state.summaryDate, isNull);
      expect(state.hasContent, isFalse);
    });

    test('重載失敗：上一輪的內容留著（股票、價格、分析、資料日期）', () async {
      setupLoadDataMocks();
      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();

      when(
        () => mockDb.getStock(_testSymbol),
      ).thenAnswer((_) async => throw Exception('db locked'));
      await notifier.loadData();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.error, isNotNull);
      expect(state.price.stock, isNotNull);
      expect(state.price.latestPrice, isNotNull);
      expect(state.price.analysis, isNotNull);
      expect(state.dataDate, _defaultDate);
      expect(state.summaryDate, _defaultDate);
    });
  });

  group('資料更新完成後自動重載（dataUpdateEpoch）', () {
    /// 開著的頁面：有人訂閱、已載入過一次
    Future<void> openPage() async {
      final sub = container.listen(stockDetailProvider(_testSymbol), (_, _) {});
      addTearDown(sub.close);
      await container
          .read(stockDetailProvider(_testSymbol).notifier)
          .loadData();
    }

    /// 新一輪資料：今天多一筆收盤 [close]
    void stubNextDay(double close, {DailyAnalysisEntry? analysis}) {
      final next = _defaultDate.add(const Duration(days: 1));
      final row = _pricedRow(next, close);
      setupLoadDataMocks(
        latestDataDate: next,
        priceHistory: [createPrice(), row],
        recentPrices: [row, createPrice()],
        analysis: analysis,
        reasons: [],
        instHistory: [createInstitutional(date: next)],
      );
      if (analysis == null) {
        when(
          () => mockDb.getAnalysis(_testSymbol, any()),
        ).thenAnswer((_) async => null);
      }
    }

    double? shownClose() =>
        container.read(stockDetailProvider(_testSymbol)).latestClose;

    test('🚨 沒有分析也沒有理由的股票：開著的頁面照樣重載', () async {
      setupLoadDataMocks(reasons: []);
      when(
        () => mockDb.getAnalysis(_testSymbol, any()),
      ).thenAnswer((_) async => null);
      await openPage();
      expect(shownClose(), 600.0);

      stubNextDay(612);
      container.read(dataUpdateEpochProvider.notifier).bump();
      await pumpEventQueue();

      expect(shownClose(), 612.0);
    });

    test('有分析的股票：開著的頁面重載', () async {
      setupLoadDataMocks();
      await openPage();

      final next = _defaultDate.add(const Duration(days: 1));
      stubNextDay(612, analysis: createAnalysis(date: next, score: 33));
      container.read(dataUpdateEpochProvider.notifier).bump();
      await pumpEventQueue();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.latestClose, 612.0);
      expect(state.price.analysis!.scoreShort, 33);
    });

    test('上一輪有分析、這一輪沒有：之後每一輪資料更新仍會重載', () async {
      setupLoadDataMocks();
      await openPage();

      stubNextDay(612);
      container.read(dataUpdateEpochProvider.notifier).bump();
      await pumpEventQueue();
      expect(
        container.read(stockDetailProvider(_testSymbol)).price.analysis,
        isNull,
        reason: '前置：這一輪分析已經沒有了',
      );

      stubNextDay(620);
      container.read(dataUpdateEpochProvider.notifier).bump();
      await pumpEventQueue();

      expect(shownClose(), 620.0);
    });

    test('第一次載入失敗、頁面沒有內容：資料更新後照樣重載', () async {
      setupLoadDataMocks();
      when(
        () => mockDb.getLatestDataDate(),
      ).thenAnswer((_) async => throw Exception('db locked'));
      await openPage();
      final failed = container.read(stockDetailProvider(_testSymbol));
      expect(failed.error, isNotNull, reason: '前置：第一次載入失敗');
      expect(failed.hasContent, isFalse);
      expect(failed.dataDate, isNull);

      stubNextDay(612);
      container.read(dataUpdateEpochProvider.notifier).bump();
      await pumpEventQueue();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.error, isNull);
      expect(state.latestClose, 612.0);
    });

    test('第一次載入還沒完成就收到資料更新：另起一輪，畫面是新一輪的結果', () async {
      setupLoadDataMocks();
      final firstDate = Completer<DateTime?>();
      when(
        () => mockDb.getLatestDataDate(),
      ).thenAnswer((_) => firstDate.future);
      final sub = container.listen(stockDetailProvider(_testSymbol), (_, _) {});
      addTearDown(sub.close);
      final first = container
          .read(stockDetailProvider(_testSymbol).notifier)
          .loadData();
      await pumpEventQueue();
      final loading = container.read(stockDetailProvider(_testSymbol));
      expect(loading.loading.isLoading, isTrue, reason: '前置：第一輪還卡著');
      expect(loading.hasContent, isFalse);

      stubNextDay(612);
      container.read(dataUpdateEpochProvider.notifier).bump();
      await pumpEventQueue();

      final next = _defaultDate.add(const Duration(days: 1));
      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.loading.isLoading, isFalse);
      expect(state.latestClose, 612.0);
      expect(state.summaryDate, next);

      // 第一輪晚到：它拿到的最新資料日是更新前的，不得蓋掉新一輪
      firstDate.complete(_defaultDate);
      await first;
      expect(
        container.read(stockDetailProvider(_testSymbol)).summaryDate,
        next,
      );
    });

    test('還沒載入過的頁面狀態：不因資料更新而開始載入', () async {
      setupLoadDataMocks();
      final sub = container.listen(stockDetailProvider(_testSymbol), (_, _) {});
      addTearDown(sub.close);

      container.read(dataUpdateEpochProvider.notifier).bump();
      await pumpEventQueue();

      verifyNever(() => mockDb.getLatestDataDate());
      expect(
        container.read(stockDetailProvider(_testSymbol)).hasContent,
        isFalse,
      );
    });
  });

  // ==========================================
  // 基本面、董監、籌碼：跟著個股資料重讀
  // ==========================================

  group('載入過的區塊跟著重讀（基本面、董監、籌碼）', () {
    InsiderHoldingEntry holding(int month) => InsiderHoldingEntry(
      symbol: _testSymbol,
      dataYear: 2025,
      dataMonth: month,
      date: DateTime(2025, month, 15),
    );

    final transfer = InsiderTransferEntry(
      symbol: _testSymbol,
      reportDate: DateTime(2025, 12, 20),
      identity: '董事',
      name: '測試',
      transferMethod: '一般交易',
      transferShares: 1000,
      currentHolding: 5000,
    );

    // 法人連續 [days] 天外資買賣超 [net]：籌碼強度的輸入
    List<DailyInstitutionalEntry> foreignRun(double net, {int days = 6}) => [
      for (var i = days - 1; i >= 0; i--)
        DailyInstitutionalEntry(
          symbol: _testSymbol,
          date: _defaultDate.subtract(Duration(days: i)),
          foreignNet: net,
          investmentTrustNet: net,
          dealerNet: 0,
        ),
    ];

    StockDetailState read([ProviderContainer? c]) =>
        (c ?? container).read(stockDetailProvider(_testSymbol));

    // 只看這份法人資料時的籌碼強度（其餘輸入都是空的）
    int scoreOf(List<DailyInstitutionalEntry> institutional) =>
        const ChipAnalysisService()
            .compute(
              institutionalHistory: institutional,
              shareholdingHistory: const [],
              marginHistory: const [],
              dayTradingHistory: const [],
              holdingDistribution: const [],
              insiderHistory: const [],
            )
            .score;

    /// 更新前的資料：本益比 20、董監 1 筆、法人連買
    void stubBefore() {
      setupLoadDataMocks(instHistory: foreignRun(9e6));
      stubFundamentalsReads();
      stubInsiderTab(history: [holding(11)]);
      stubChipTab(recent: const []);
    }

    /// 更新後的資料：本益比 25、董監 2 筆加 1 筆轉讓、法人連賣
    void stubAfter() {
      setupLoadDataMocks(instHistory: foreignRun(-9e6));
      stubFundamentalsReads(per: 25);
      stubInsiderTab(
        history: [holding(11), holding(12)],
        transfers: [transfer],
      );
      stubChipTab(recent: const []);
    }

    /// 三個區塊這一輪都整個讀取失敗
    void stubSectionsFail() {
      when(
        () => mockDb.getMonthlyRevenueHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => throw const RateLimitException());
      when(
        () => mockInsiderRepo.getInsiderHoldingHistory(
          _testSymbol,
          months: any(named: 'months'),
        ),
      ).thenAnswer((_) async => throw Exception('db locked'));
      when(
        () => mockDb.getLatestHoldingDistribution(_testSymbol),
      ).thenAnswer((_) async => throw Exception('db locked'));
    }

    /// 三個區塊從現在起讀到一半停住，呼叫回傳的函式才讀完（內容是目前
    /// stub 的那份）
    void Function() holdSections() {
      final gate = Completer<void>();
      final valuation = mockDb.getValuationHistory(
        _testSymbol,
        startDate: _defaultDate,
      );
      final history = mockInsiderRepo.getInsiderHoldingHistory(
        _testSymbol,
        months: 12,
      );
      final distribution = mockDb.getLatestHoldingDistribution(_testSymbol);
      when(
        () => mockDb.getValuationHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) => gate.future.then((_) => valuation));
      when(
        () => mockInsiderRepo.getInsiderHoldingHistory(
          _testSymbol,
          months: any(named: 'months'),
        ),
      ).thenAnswer((_) => gate.future.then((_) => history));
      when(
        () => mockDb.getLatestHoldingDistribution(_testSymbol),
      ).thenAnswer((_) => gate.future.then((_) => distribution));
      return gate.complete;
    }

    /// 開著的頁面：有人訂閱，個股資料與基本面進頁就載入，[insider]、[chip]
    /// 是開過的分頁
    Future<StockDetailNotifier> openPage({
      ProviderContainer? c,
      bool insider = false,
      bool chip = false,
    }) async {
      final target = c ?? container;
      final sub = target.listen(stockDetailProvider(_testSymbol), (_, _) {});
      addTearDown(sub.close);
      final notifier = target.read(stockDetailProvider(_testSymbol).notifier);
      await notifier.loadData();
      await notifier.loadFundamentals();
      if (insider) await notifier.loadInsiderData();
      if (chip) await notifier.loadChipData();
      return notifier;
    }

    void finishUpdate() =>
        container.read(dataUpdateEpochProvider.notifier).bump();

    ProviderContainer rebuildableContainer() {
      // factory override：每次 invalidate 產生新 instance，才會重建 notifier
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(mockDb),
          finMindClientProvider.overrideWith((ref) => MockFinMindClient()),
          insiderRepositoryProvider.overrideWithValue(mockInsiderRepo),
          dataSyncServiceProvider.overrideWithValue(mockDataSyncService),
          ruleAccuracyServiceProvider.overrideWithValue(mockRuleAccuracy),
          appClockProvider.overrideWithValue(mockClock),
          watchlistProvider.overrideWith(() => MockWatchlistNotifier()),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('資料更新完成：基本面重讀', () async {
      stubBefore();
      await openPage();
      final before = read().fundamentals;
      expect(before.latestPER!.per, 20, reason: '前置');
      expect(read().fundamentalsError, isNull, reason: '前置：沒有缺項');

      stubAfter();
      finishUpdate();
      await pumpEventQueue();

      // 每次讀取都產生新的物件：不是同一個就是換成這一輪讀到的
      final after = read().fundamentals;
      expect(after.latestPER!.per, 25);
      expect(after.revenueHistory, isNot(same(before.revenueHistory)));
      expect(after.epsHistory, isNot(same(before.epsHistory)));
      expect(after.dividendSummary, isNot(same(before.dividendSummary)));
      expect(
        after.latestQuarterMetrics,
        isNot(same(before.latestQuarterMetrics)),
      );
      expect(read().loading.isLoadingFundamentals, isFalse);
    });

    test('資料更新完成：開過的董監分頁重讀', () async {
      stubBefore();
      await openPage(insider: true);
      expect(read().chip.insiderHistory, hasLength(1), reason: '前置');

      stubAfter();
      finishUpdate();
      await pumpEventQueue();

      expect(read().chip.insiderHistory, hasLength(2));
      expect(read().chip.insiderTransfers, hasLength(1));
      expect(read().loading.isLoadingInsider, isFalse);
    });

    test('資料更新完成：開過的籌碼分頁重讀，籌碼強度用新的法人資料算', () async {
      expect(
        scoreOf(foreignRun(9e6)),
        isNot(scoreOf(foreignRun(-9e6))),
        reason: '前置：兩份法人資料算出來的強度不同',
      );
      stubBefore();
      await openPage(chip: true);
      expect(read().chip.chipStrength!.score, scoreOf(foreignRun(9e6)));

      stubAfter();
      final traded = DayTradingEntry(symbol: _testSymbol, date: _defaultDate);
      when(
        () => mockDb.getDayTradingHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => [traded]);
      finishUpdate();
      await pumpEventQueue();

      expect(read().chip.chipStrength!.score, scoreOf(foreignRun(-9e6)));
      expect(read().chip.dayTradingHistory, [traded]);
      expect(read().loading.isLoadingChip, isFalse);
    });

    test('資料更新完成：沒讀過基本面的不讀', () async {
      stubBefore();
      final sub = container.listen(stockDetailProvider(_testSymbol), (_, _) {});
      addTearDown(sub.close);
      await container
          .read(stockDetailProvider(_testSymbol).notifier)
          .loadData();

      stubAfter();
      finishUpdate();
      await pumpEventQueue();

      expect(read().fundamentals.latestPER, isNull);
      verifyNever(
        () => mockDb.getMonthlyRevenueHistory(
          any(),
          startDate: any(named: 'startDate'),
        ),
      );
    });

    test('籌碼分頁再開一次：已有內容就不重讀', () async {
      stubBefore();
      final notifier = await openPage(chip: true);
      expect(read().chip.chipStrength, isNotNull, reason: '前置');

      await notifier.loadChipData();

      verify(() => mockDb.getLatestHoldingDistribution(_testSymbol)).called(1);
    });

    test('資料更新完成：沒開過的分頁不讀', () async {
      stubBefore();
      await openPage();

      stubAfter();
      finishUpdate();
      await pumpEventQueue();

      verifyNever(
        () => mockInsiderRepo.getInsiderHoldingHistory(
          any(),
          months: any(named: 'months'),
        ),
      );
      verifyNever(() => mockDb.getLatestHoldingDistribution(any()));
    });

    for (final failedBefore in [false, true]) {
      test('重讀途中${failedBefore ? '（上次失敗）' : ''}：內容、載入狀態、錯誤訊息都不動', () async {
        stubBefore();
        await openPage(insider: true, chip: true);
        if (failedBefore) {
          stubSectionsFail();
          finishUpdate();
          await pumpEventQueue();
        }
        final before = read();
        expect(
          [before.fundamentalsError, before.insiderError, before.chipError],
          everyElement(failedBefore ? isNotNull : isNull),
          reason: '前置',
        );

        stubAfter();
        final complete = holdSections();
        finishUpdate();
        await pumpEventQueue();

        final during = read();
        expect(during.loading.isLoadingFundamentals, isFalse);
        expect(during.loading.isLoadingInsider, isFalse);
        expect(during.loading.isLoadingChip, isFalse);
        expect(during.fundamentalsError, before.fundamentalsError);
        expect(during.insiderError, before.insiderError);
        expect(during.chipError, before.chipError);
        expect(during.fundamentals, same(before.fundamentals));
        expect(during.chip.insiderHistory, same(before.chip.insiderHistory));
        expect(during.chip.chipStrength, same(before.chip.chipStrength));

        complete();
        await pumpEventQueue();
        final after = read();
        expect(after.fundamentals.latestPER!.per, 25, reason: '前置：真的在重讀');
        expect(after.chip.insiderHistory, hasLength(2));
        expect(after.chip.chipStrength!.score, scoreOf(foreignRun(-9e6)));
        expect(after.fundamentalsError, isNull);
        expect(after.insiderError, isNull);
        expect(after.chipError, isNull);
      });
    }

    test('按重試：途中顯示載入中，上次的錯誤先收起來', () async {
      stubBefore();
      final notifier = await openPage(insider: true, chip: true);
      stubSectionsFail();
      finishUpdate();
      await pumpEventQueue();
      expect(read().fundamentalsError, isNotNull, reason: '前置');
      expect(read().insiderError, isNotNull, reason: '前置');
      expect(read().chipError, isNotNull, reason: '前置');

      stubAfter();
      final complete = holdSections();
      final retries = [
        notifier.loadFundamentals(),
        notifier.loadInsiderData(),
        notifier.loadChipData(),
      ];
      await pumpEventQueue();

      expect(read().loading.isLoadingFundamentals, isTrue);
      expect(read().loading.isLoadingInsider, isTrue);
      expect(read().loading.isLoadingChip, isTrue);
      expect(read().fundamentalsError, isNull);
      expect(read().insiderError, isNull);
      expect(read().chipError, isNull);

      complete();
      await Future.wait(retries);
    });

    test('重讀時有一項沒讀到：那一項留著先前的並寫明，其餘換新', () async {
      stubBefore();
      await openPage();
      final before = read();

      stubAfter();
      when(
        () => mockDb.getMonthlyRevenueHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => throw Exception('db locked'));
      finishUpdate();
      await pumpEventQueue();

      final after = read();
      expect(after.fundamentals.latestPER!.per, 25);
      expect(
        after.fundamentals.revenueHistory,
        same(before.fundamentals.revenueHistory),
      );
      expect(after.fundamentalsError, '部分基本面資料暫無法取得（營收），營收顯示的是先前讀到的內容');
    });

    group('資料庫的營收不到 6 個月，要靠 FinMind 補歷史', () {
      // 資料庫只有最近 [dbMonths] 個月；[api] 是 FinMind 給的月數，null 是
      // 連不上
      void stubRevenue({required int dbMonths, required int? api}) {
        when(
          () => mockDb.getMonthlyRevenueHistory(
            _testSymbol,
            startDate: any(named: 'startDate'),
          ),
        ).thenAnswer(
          (_) async => [
            for (var m = 1; m <= dbMonths; m++)
              MonthlyRevenueEntry(
                symbol: _testSymbol,
                date: DateTime(2025, m + 1, 10),
                revenueYear: 2025,
                revenueMonth: m,
                revenue: 1e9,
              ),
          ],
        );
        when(
          () => mockFinMind.getMonthlyRevenue(
            stockId: any(named: 'stockId'),
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).thenAnswer((_) async {
          if (api == null) throw const NetworkException('offline');
          return [
            for (var i = 0; i < api; i++)
              FinMindRevenue(
                stockId: _testSymbol,
                date: '2025-01-10',
                revenueYear: 2024 + i ~/ 12,
                revenueMonth: i % 12 + 1,
                revenue: 1e9,
              ),
          ];
        });
      }

      test('重讀時 FinMind 連不上：留著先前較長的歷史並寫明', () async {
        stubBefore();
        stubRevenue(dbMonths: 3, api: 24);
        await openPage();
        final before = read().fundamentals.revenueHistory;
        expect(before, hasLength(24), reason: '前置');

        stubAfter();
        stubRevenue(dbMonths: 3, api: null);
        finishUpdate();
        await pumpEventQueue();

        expect(read().fundamentals.revenueHistory, same(before));
        expect(read().fundamentalsError, '部分基本面資料暫無法取得（營收），營收顯示的是先前讀到的內容');
        expect(read().fundamentals.latestPER!.per, 25, reason: '其餘照樣換新');
      });

      test('先前也只有資料庫那幾個月：換成這一輪較新的', () async {
        stubBefore();
        stubRevenue(dbMonths: 3, api: null);
        await openPage();
        expect(read().fundamentals.revenueHistory, hasLength(3), reason: '前置');

        stubAfter();
        stubRevenue(dbMonths: 4, api: null);
        finishUpdate();
        await pumpEventQueue();

        expect(read().fundamentals.revenueHistory, hasLength(4));
        expect(read().fundamentalsError, isNull);
      });

      test('重讀時資料庫已經滿 6 個月：不是連不上，照樣換成資料庫的', () async {
        stubBefore();
        stubRevenue(dbMonths: 5, api: 24);
        await openPage();
        expect(read().fundamentals.revenueHistory, hasLength(24), reason: '前置');

        stubAfter();
        stubRevenue(dbMonths: 6, api: null);
        finishUpdate();
        await pumpEventQueue();

        expect(read().fundamentals.revenueHistory, hasLength(6));
        expect(read().fundamentalsError, isNull);
      });

      test('重讀時月數一樣：換成這一輪的', () async {
        stubBefore();
        stubRevenue(dbMonths: 3, api: null);
        await openPage();
        final before = read().fundamentals.revenueHistory;

        stubAfter();
        stubRevenue(dbMonths: 3, api: null);
        finishUpdate();
        await pumpEventQueue();

        expect(read().fundamentals.revenueHistory, hasLength(3));
        expect(read().fundamentals.revenueHistory, isNot(same(before)));
        expect(read().fundamentalsError, isNull);
      });
    });

    test('載入途中資料更新完成：先發起的載入等到重讀完才算完成（_swapTo 依此切換）', () async {
      stubBefore();
      final sub = container.listen(stockDetailProvider(_testSymbol), (_, _) {});
      addTearDown(sub.close);
      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      final completeFirst = holdSections();
      var done = false;
      final first = notifier.loadFundamentals().then((_) => done = true);
      await pumpEventQueue();

      stubAfter();
      final completeSecond = holdSections();
      finishUpdate();
      await pumpEventQueue();
      completeFirst();
      await pumpEventQueue();
      expect(done, isFalse, reason: '重讀還沒完成');
      expect(read().fundamentals.latestPER, isNull, reason: '被取代的不寫入');
      expect(read().loading.isLoadingFundamentals, isTrue);

      completeSecond();
      await first;
      expect(read().fundamentals.latestPER!.per, 25);
      expect(read().loading.isLoadingFundamentals, isFalse);
    });

    test('重讀失敗：留著原本的內容，記錯誤', () async {
      stubBefore();
      await openPage(insider: true, chip: true);
      final before = read();

      stubAfter();
      stubSectionsFail();
      finishUpdate();
      await pumpEventQueue();

      final after = read();
      expect(after.fundamentalsError, isNotNull);
      expect(after.insiderError, isNotNull);
      expect(after.chipError, isNotNull);
      expect(after.fundamentals, same(before.fundamentals));
      expect(after.chip.insiderHistory, same(before.chip.insiderHistory));
      expect(after.chip.chipStrength, same(before.chip.chipStrength));
      expect(after.loading.isLoadingFundamentals, isFalse);
      expect(after.loading.isLoadingInsider, isFalse);
      expect(after.loading.isLoadingChip, isFalse);
    });

    test('第一次就讀失敗：資料更新完成時也重讀，錯誤清掉', () async {
      stubBefore();
      stubSectionsFail();
      await openPage(insider: true, chip: true);
      expect(read().fundamentalsError, isNotNull, reason: '前置');
      expect(read().insiderError, isNotNull, reason: '前置');
      expect(read().chipError, isNotNull, reason: '前置');
      expect(read().loading.isLoadingFundamentals, isFalse);
      expect(read().loading.isLoadingInsider, isFalse);
      expect(read().loading.isLoadingChip, isFalse);

      stubAfter();
      finishUpdate();
      await pumpEventQueue();

      expect(read().fundamentals.latestPER!.per, 25);
      expect(read().chip.insiderHistory, hasLength(2));
      expect(read().chip.chipStrength!.score, scoreOf(foreignRun(-9e6)));
      expect(read().fundamentalsError, isNull);
      expect(read().insiderError, isNull);
      expect(read().chipError, isNull);
    });

    test('重讀失敗後按重試：有舊內容也再讀一次，錯誤清掉', () async {
      stubBefore();
      final notifier = await openPage(insider: true, chip: true);
      stubAfter();
      stubSectionsFail();
      finishUpdate();
      await pumpEventQueue();
      expect(read().fundamentalsError, isNotNull, reason: '前置');
      expect(read().insiderError, isNotNull, reason: '前置');
      expect(read().chipError, isNotNull, reason: '前置');

      stubAfter();
      await notifier.loadFundamentals();
      await notifier.loadInsiderData();
      await notifier.loadChipData();

      expect(read().fundamentals.latestPER!.per, 25);
      expect(read().chip.insiderHistory, hasLength(2));
      expect(read().chip.chipStrength!.score, scoreOf(foreignRun(-9e6)));
      expect(read().fundamentalsError, isNull);
      expect(read().insiderError, isNull);
      expect(read().chipError, isNull);
    });

    // 更新前發起的那一輪卡著，更新完成後重讀完，舊的一輪才結束
    for (final fails in [false, true]) {
      test('更新前發起的載入${fails ? '較晚失敗' : '較晚讀到'}：不蓋掉重讀的結果', () async {
        stubBefore();
        final revenue = Completer<List<MonthlyRevenueEntry>>();
        final history = Completer<List<InsiderHoldingEntry>>();
        final distribution = Completer<List<HoldingDistributionEntry>>();
        when(
          () => mockDb.getMonthlyRevenueHistory(
            _testSymbol,
            startDate: any(named: 'startDate'),
          ),
        ).thenAnswer((_) => revenue.future);
        when(
          () => mockInsiderRepo.getInsiderHoldingHistory(
            _testSymbol,
            months: any(named: 'months'),
          ),
        ).thenAnswer((_) => history.future);
        when(
          () => mockDb.getLatestHoldingDistribution(_testSymbol),
        ).thenAnswer((_) => distribution.future);
        final sub = container.listen(
          stockDetailProvider(_testSymbol),
          (_, _) {},
        );
        addTearDown(sub.close);
        final notifier = container.read(
          stockDetailProvider(_testSymbol).notifier,
        );
        await notifier.loadData();
        final stale = [
          notifier.loadFundamentals(),
          notifier.loadInsiderData(),
          notifier.loadChipData(),
        ];
        await pumpEventQueue();
        expect(read().loading.isLoadingFundamentals, isTrue, reason: '前置');
        expect(read().loading.isLoadingInsider, isTrue, reason: '前置');
        expect(read().loading.isLoadingChip, isTrue, reason: '前置');

        stubAfter();
        finishUpdate();
        await pumpEventQueue();
        final fresh = read();
        expect(fresh.fundamentals.latestPER!.per, 25);
        expect(fresh.chip.insiderHistory, hasLength(2));
        expect(fresh.chip.chipStrength!.score, scoreOf(foreignRun(-9e6)));

        if (fails) {
          revenue.completeError(const RateLimitException());
          history.completeError(Exception('late'));
          distribution.completeError(Exception('late'));
        } else {
          revenue.complete([]);
          history.complete([holding(1)]);
          distribution.complete([]);
        }
        await Future.wait(stale);

        final last = read();
        expect(last.fundamentals, same(fresh.fundamentals));
        expect(last.chip, same(fresh.chip));
        expect(last.fundamentalsError, isNull);
        expect(last.insiderError, isNull);
        expect(last.chipError, isNull);
      });
    }

    test('離開頁面期間資料更新，保活時間內再進來：載入過的區塊是新的', () async {
      stubBefore();
      final sub = container.listen(stockDetailProvider(_testSymbol), (_, _) {});
      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      await notifier.loadData();
      await notifier.loadFundamentals();
      await notifier.loadInsiderData();
      await notifier.loadChipData();
      sub.close();
      await pumpEventQueue();

      stubAfter();
      finishUpdate();
      await pumpEventQueue();

      // 再進頁：畫面呼叫的是這兩個，分頁還沒開
      final back = container.listen(
        stockDetailProvider(_testSymbol),
        (_, _) {},
      );
      addTearDown(back.close);
      final again = container.read(stockDetailProvider(_testSymbol).notifier);
      expect(again, same(notifier), reason: '前置：頁面狀態還留著');
      unawaited(again.loadData());
      unawaited(again.loadFundamentals());
      await pumpEventQueue();

      expect(read().fundamentals.latestPER!.per, 25);
      expect(read().chip.insiderHistory, hasLength(2));
      expect(read().chip.chipStrength!.score, scoreOf(foreignRun(-9e6)));
    });

    test('個股資料還沒載完就開籌碼分頁：法人到了之後籌碼強度重算', () async {
      stubBefore();
      final stock = Completer<StockMasterEntry?>();
      when(() => mockDb.getStock(_testSymbol)).thenAnswer((_) => stock.future);
      final sub = container.listen(stockDetailProvider(_testSymbol), (_, _) {});
      addTearDown(sub.close);
      final notifier = container.read(
        stockDetailProvider(_testSymbol).notifier,
      );
      final loading = notifier.loadData();
      await notifier.loadChipData();
      expect(
        read().chip.chipStrength!.score,
        isNot(scoreOf(foreignRun(9e6))),
        reason: '前置：還沒有法人資料時先算了一次',
      );

      stock.complete(createStock());
      await loading;
      await pumpEventQueue();

      expect(read().chip.chipStrength!.score, scoreOf(foreignRun(9e6)));
    });

    test('籌碼載入失敗後重試成功：錯誤訊息清掉', () async {
      stubBefore();
      when(
        () => mockDb.getLatestHoldingDistribution(_testSymbol),
      ).thenAnswer((_) async => throw Exception('db locked'));
      final notifier = await openPage(chip: true);
      expect(read().chipError, isNotNull, reason: '前置');

      stubBefore();
      await notifier.loadChipData();

      expect(read().chip.chipStrength, isNotNull);
      expect(read().chipError, isNull);
    });

    test('換 token 重建頁面狀態：載入過的區塊都重讀回來', () async {
      stubBefore();
      final c = rebuildableContainer();
      await openPage(c: c, insider: true, chip: true);

      stubAfter();
      final complete = holdSections();
      c.invalidate(finMindClientProvider);
      await c.pump();
      await pumpEventQueue();
      expect(read(c).fundamentals.latestPER, isNull, reason: '前置：重建後是空的');
      expect(read(c).loading.isLoadingFundamentals, isTrue);
      expect(read(c).loading.isLoadingInsider, isTrue);
      expect(read(c).loading.isLoadingChip, isTrue);

      complete();
      await pumpEventQueue();
      expect(read(c).latestClose, isNotNull);
      expect(read(c).fundamentals.latestPER?.per, 25);
      expect(read(c).chip.insiderHistory, hasLength(2));
      expect(read(c).chip.chipStrength?.score, scoreOf(foreignRun(-9e6)));
    });

    test('換 token 重建：個股資料還沒回來時，不拿重建前的個股資料產生摘要', () async {
      stubBefore();
      final c = rebuildableContainer();
      await openPage(c: c);
      expect(read(c).aiSummary, isNotNull, reason: '前置');

      final dataDate = Completer<DateTime?>();
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) => dataDate.future);
      c.invalidate(finMindClientProvider);
      await c.pump();
      await pumpEventQueue();
      expect(read(c).fundamentals.latestPER, isNotNull, reason: '前置：基本面先回來');
      expect(read(c).aiSummary, isNull);

      dataDate.complete(_defaultDate);
      await pumpEventQueue();
      expect(read(c).aiSummary, isNotNull);
    });

    // 籌碼要等個股資料載完才重讀，中間這段時間只有舊的那一輪在跑
    test('換 token 重建時籌碼還在讀：舊的那一輪不寫進重建後的頁面', () async {
      stubBefore();
      final distribution = Completer<List<HoldingDistributionEntry>>();
      when(
        () => mockDb.getLatestHoldingDistribution(_testSymbol),
      ).thenAnswer((_) => distribution.future);
      final c = rebuildableContainer();
      final notifier = await openPage(c: c);
      final stale = notifier.loadChipData();
      await pumpEventQueue();
      expect(read(c).loading.isLoadingChip, isTrue, reason: '前置');

      stubAfter();
      final dataDate = Completer<DateTime?>();
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) => dataDate.future);
      c.invalidate(finMindClientProvider);
      await c.pump();
      await pumpEventQueue();
      distribution.complete([]);
      await stale;
      expect(read(c).chip.chipStrength, isNull);

      final complete = holdSections();
      dataDate.complete(_defaultDate);
      await pumpEventQueue();
      expect(
        read(c).loading.isLoadingChip,
        isTrue,
        reason: '作廢的那一輪不算讀完過，頁面還是空的',
      );

      complete();
      await pumpEventQueue();
      expect(read(c).chip.chipStrength!.score, scoreOf(foreignRun(-9e6)));
    });

    test('載入途中頁面狀態釋放、之後才失敗：不拋例外', () async {
      stubBefore();
      final revenue = Completer<List<MonthlyRevenueEntry>>();
      final history = Completer<List<InsiderHoldingEntry>>();
      final distribution = Completer<List<HoldingDistributionEntry>>();
      when(
        () => mockDb.getMonthlyRevenueHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) => revenue.future);
      when(
        () => mockInsiderRepo.getInsiderHoldingHistory(
          _testSymbol,
          months: any(named: 'months'),
        ),
      ).thenAnswer((_) => history.future);
      when(
        () => mockDb.getLatestHoldingDistribution(_testSymbol),
      ).thenAnswer((_) => distribution.future);
      final c = rebuildableContainer();
      final notifier = c.read(stockDetailProvider(_testSymbol).notifier);
      await notifier.loadData();
      final loads = {
        '基本面': notifier.loadFundamentals(),
        '董監': notifier.loadInsiderData(),
        '籌碼': notifier.loadChipData(),
      };
      await pumpEventQueue();

      c.dispose();
      revenue.completeError(const RateLimitException());
      history.completeError(Exception('late'));
      distribution.completeError(Exception('late'));

      for (final MapEntry(key: name, value: load) in loads.entries) {
        await expectLater(load, completes, reason: name);
      }
    });
  });

  // 證交所約 14:00 公布收盤、每日更新後 DB 就有今天的加權；個股分析可能還是前一天
  group('大盤位階對齊分析日', () {
    test('marketStageAsOf：只用到 asOf 那天為止的收盤', () {
      expect(marketStageAsOf(_stageCloses, _defaultDate), MarketStage.bullish);
      expect(
        marketStageAsOf(
          _stageCloses,
          _defaultDate.add(const Duration(days: 1)),
        ),
        MarketStage.neutral,
      );
    });

    test('marketStageAsOf：序列還沒有 asOf 那天 → null（不拿前一天的頂替）', () {
      expect(
        marketStageAsOf(
          _stageCloses.sublist(0, 80),
          _defaultDate.add(const Duration(days: 1)),
        ),
        isNull,
      );
    });

    test('marketStageAsOf：沒有資料日、沒有序列或不足 60 天 → null', () {
      expect(marketStageAsOf(_stageCloses, null), isNull);
      expect(marketStageAsOf(_stageCloses, DateTime(2000)), isNull);
      expect(marketStageAsOf(null, _defaultDate), isNull);
      expect(
        marketStageAsOf(_stageCloses.sublist(0, 59), _stageDays[58]),
        isNull,
      );
    });

    test('🚨 載入時：DB 已有隔天的收盤，摘要仍用分析那天的位階', () async {
      setupLoadDataMocks(taiexCloses: _stageCloses.sublist(0, 81));

      await container
          .read(stockDetailProvider(_testSymbol).notifier)
          .loadData();

      final summary = container
          .read(stockDetailProvider(_testSymbol))
          .aiSummary;
      expect(summary!.overallLines, contains('summary.overallMarketBullish'));
    });

    // 上市法人 15:30 那輪還沒出來：分析已是今天，股價對齊法人仍停在前一天
    test('🚨 分析日比股價日新：位階算到分析那天（摘要的訊號是那天的）', () async {
      setupAnalysisAfterPriceMocks();

      await container
          .read(stockDetailProvider(_testSymbol).notifier)
          .loadData();

      final summary = container
          .read(stockDetailProvider(_testSymbol))
          .aiSummary;
      expect(summary!.overallLines, contains('summary.overallMarketNeutral'));
      // 讀取窗口以分析日為終點：DB 落後很久時 MA60 仍有足夠天數
      verify(
        () => mockDb.getIndexHistoryBatch(
          any(),
          days: any(named: 'days'),
          now: _defaultDate.add(const Duration(days: 1)),
        ),
      ).called(1);
    });

    test('讀加權指數失敗：頁面照常載入，摘要不顯示位階', () async {
      setupLoadDataMocks();
      when(
        () => mockDb.getIndexHistoryBatch(
          any(),
          days: any(named: 'days'),
          now: any(named: 'now'),
        ),
      ).thenAnswer((_) async => throw Exception('db'));

      await container
          .read(stockDetailProvider(_testSymbol).notifier)
          .loadData();

      final state = container.read(stockDetailProvider(_testSymbol));
      expect(state.error, isNull);
      expect(
        state.aiSummary!.overallLines,
        isNot(contains(startsWith('summary.overallMarket'))),
      );
    });
  });

  // ==========================================
  // 法人沒有列的日子照 0 算
  // ==========================================

  group('法人沒有列的日子照 0 算（真的 DataSyncService）', () {
    final t = _defaultDate;
    DateTime daysBefore(int n) => t.subtract(Duration(days: n));

    DailyPriceEntry price(DateTime date, {double? close = 600.0}) =>
        DailyPriceEntry(
          symbol: _testSymbol,
          date: date,
          close: close,
          volume: 50000,
        );

    late ProviderContainer realSync;

    setUp(() {
      TaiwanTime.debugNowOverride = () => t;
      realSync = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(mockDb),
          finMindClientProvider.overrideWithValue(mockFinMind),
          insiderRepositoryProvider.overrideWithValue(mockInsiderRepo),
          dataSyncServiceProvider.overrideWithValue(const DataSyncService()),
          ruleAccuracyServiceProvider.overrideWithValue(mockRuleAccuracy),
          appClockProvider.overrideWithValue(mockClock),
          watchlistProvider.overrideWith(() => MockWatchlistNotifier()),
        ],
      );
    });

    tearDown(() {
      TaiwanTime.debugNowOverride = null;
      realSync.dispose();
    });

    List<DateTime> instDates() => [
      for (final e
          in realSync
              .read(stockDetailProvider(_testSymbol))
              .chip
              .institutionalHistory)
        e.date,
    ];

    test('今天沒進出：資料日期是今天、沒有不一致標記', () async {
      setupLoadDataMocks(
        stock: createStock(market: 'TWSE'),
        priceHistory: [
          price(daysBefore(11)),
          price(daysBefore(2)),
          price(daysBefore(1)),
          price(t),
        ],
        recentPrices: [price(t), price(daysBefore(1))],
        instHistory: [
          createInstitutional(date: daysBefore(2)),
          createInstitutional(date: daysBefore(1)),
        ],
        marketDates: {
          'TWSE': {daysBefore(11), daysBefore(2), daysBefore(1), t},
        },
      );

      await realSync.read(stockDetailProvider(_testSymbol).notifier).loadData();

      final state = realSync.read(stockDetailProvider(_testSymbol));
      expect(state.dataDate, t);
      expect(state.hasDataMismatch, isFalse);
      expect(state.price.latestPrice!.date, t);
      expect(instDates(), [daysBefore(2), daysBefore(1), t]);
      expect(state.chip.institutionalHistory.last.foreignNet, 0);
      verify(
        () => mockDb.getInstitutionalMarketDates(
          startDate: daysBefore(10),
          endDate: t,
        ),
      ).called(1);
    });

    test('上市法人還沒到：對齊前一天並標記不一致', () async {
      setupLoadDataMocks(
        stock: createStock(market: 'TWSE'),
        priceHistory: [
          price(daysBefore(11)),
          price(daysBefore(2)),
          price(daysBefore(1)),
          price(t),
        ],
        recentPrices: [price(t), price(daysBefore(1))],
        instHistory: [
          createInstitutional(date: daysBefore(2)),
          createInstitutional(date: daysBefore(1)),
        ],
        marketDates: {
          'TWSE': {daysBefore(2), daysBefore(1)},
          'TPEx': {daysBefore(2), daysBefore(1), t},
        },
      );

      await realSync.read(stockDetailProvider(_testSymbol).notifier).loadData();

      final state = realSync.read(stockDetailProvider(_testSymbol));
      expect(state.dataDate, daysBefore(1));
      expect(state.hasDataMismatch, isTrue);
      expect(instDates(), [daysBefore(2), daysBefore(1)]);
    });

    test('上櫃股只有上櫃到了：補今天', () async {
      setupLoadDataMocks(
        stock: createStock(market: 'TPEx'),
        priceHistory: [price(daysBefore(1)), price(t)],
        recentPrices: [price(t), price(daysBefore(1))],
        instHistory: [createInstitutional(date: daysBefore(1))],
        marketDates: {
          'TWSE': {daysBefore(1)},
          'TPEx': {daysBefore(1), t},
        },
      );

      await realSync.read(stockDetailProvider(_testSymbol).notifier).loadData();

      final state = realSync.read(stockDetailProvider(_testSymbol));
      expect(instDates(), [daysBefore(1), t]);
      expect(state.dataDate, t);
      expect(state.hasDataMismatch, isFalse);
    });

    test('今天沒成交：退回最後有成交的日子；收盤價空值的日子不補', () async {
      setupLoadDataMocks(
        stock: createStock(market: 'TWSE'),
        priceHistory: [
          price(daysBefore(4)),
          price(daysBefore(3), close: null),
          price(daysBefore(2)),
          price(daysBefore(1)),
          price(t, close: null),
        ],
        recentPrices: [price(t, close: null), price(daysBefore(1))],
        instHistory: [createInstitutional(date: daysBefore(4))],
        marketDates: {
          'TWSE': {
            daysBefore(4),
            daysBefore(3),
            daysBefore(2),
            daysBefore(1),
            t,
          },
        },
      );

      await realSync.read(stockDetailProvider(_testSymbol).notifier).loadData();

      final state = realSync.read(stockDetailProvider(_testSymbol));
      expect(instDates(), [daysBefore(4), daysBefore(2), daysBefore(1)]);
      expect(state.dataDate, daysBefore(1));
      expect(state.hasDataMismatch, isTrue);
    });

    test('查不到股票主檔：不知道市場，不補', () async {
      setupLoadDataMocks(
        priceHistory: [price(daysBefore(1)), price(t)],
        recentPrices: [price(t), price(daysBefore(1))],
        instHistory: [createInstitutional(date: daysBefore(1))],
        marketDates: {
          'TWSE': {daysBefore(1), t},
          'TPEx': {daysBefore(1), t},
        },
      );
      when(() => mockDb.getStock(_testSymbol)).thenAnswer((_) async => null);

      await realSync.read(stockDetailProvider(_testSymbol).notifier).loadData();

      expect(instDates(), [daysBefore(1)]);
    });

    test('補出來的列湊滿 2 列：法人算已量測，加上當沖就不再是資料不足', () async {
      setupLoadDataMocks(
        stock: createStock(market: 'TWSE'),
        priceHistory: [price(daysBefore(1)), price(t)],
        recentPrices: [price(t), price(daysBefore(1))],
        instHistory: [createInstitutional(date: daysBefore(1))],
        marketDates: {
          'TWSE': {daysBefore(1), t},
        },
      );
      when(
        () => mockDb.getDayTradingHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer(
        (_) async => [DayTradingEntry(symbol: _testSymbol, date: t)],
      );
      when(
        () => mockDb.getShareholdingHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => <ShareholdingEntry>[]);
      when(
        () => mockDb.getMarginTradingHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
        ),
      ).thenAnswer((_) async => <MarginTradingEntry>[]);
      when(
        () => mockDb.getLatestHoldingDistribution(_testSymbol),
      ).thenAnswer((_) async => <HoldingDistributionEntry>[]);
      when(
        () => mockDb.getRecentInsiderHoldings(
          _testSymbol,
          months: any(named: 'months'),
        ),
      ).thenAnswer((_) async => <InsiderHoldingEntry>[]);

      final notifier = realSync.read(stockDetailProvider(_testSymbol).notifier);
      await notifier.loadData();
      await notifier.loadChipData();

      final state = realSync.read(stockDetailProvider(_testSymbol));
      // 法人（補到 2 列）＋當沖（1 列）兩個域，到 minMeasuredDomains
      expect(state.chip.chipStrength!.measuredDomains, 2);
      expect(state.chip.chipStrength!.isInsufficient, isFalse);
    });
  });

  // ==========================================
  // 規則摘要用分析日的價格
  // ==========================================

  // 分析與理由是分析日（DB 最新價格日）那天算的；頁面為了對齊法人會把價格退回
  // 前一天（上市法人 21:30 才到），摘要不能跟著退，否則是拿前一天的收盤配
  // 今天的支撐、壓力與分數
  group('規則摘要用分析日的價格（真的 DataSyncService）', () {
    final t = _defaultDate;
    final y = t.subtract(const Duration(days: 1));
    final d2 = t.subtract(const Duration(days: 2));

    late ProviderContainer realSync;

    setUp(() {
      TaiwanTime.debugNowOverride = () => t;
      realSync = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(mockDb),
          finMindClientProvider.overrideWithValue(mockFinMind),
          insiderRepositoryProvider.overrideWithValue(mockInsiderRepo),
          dataSyncServiceProvider.overrideWithValue(const DataSyncService()),
          ruleAccuracyServiceProvider.overrideWithValue(mockRuleAccuracy),
          appClockProvider.overrideWithValue(mockClock),
          watchlistProvider.overrideWith(() => MockWatchlistNotifier()),
        ],
      );
    });

    tearDown(() {
      TaiwanTime.debugNowOverride = null;
      realSync.dispose();
    });

    Future<StockDetailState> load() async {
      await realSync.read(stockDetailProvider(_testSymbol).notifier).loadData();
      return realSync.read(stockDetailProvider(_testSymbol));
    }

    /// 15:30 之後、21:30 之前的上市股：今天漲停收 104.5（前一天 95，已跌破支撐
    /// 100），分析是今天的，法人只到前一天
    void setupListedInstitutionalPending() {
      final rows = [
        _pricedRow(d2, 100),
        _pricedRow(y, 95, change: -5),
        _pricedRow(t, 104.5, change: 9.5),
      ];
      setupLoadDataMocks(
        stock: createStock(market: 'TWSE'),
        priceHistory: rows,
        recentPrices: [rows[2], rows[1]],
        analysis: _analysisWithLevels(t),
        reasons: [createReason(date: t)],
        instHistory: [
          createInstitutional(date: d2),
          createInstitutional(date: y),
        ],
        marketDates: {
          'TWSE': {d2, y},
          'TPEx': {d2, y, t},
        },
      );
    }

    test('🚨 上市法人還沒到：摘要的收盤與漲跌用今天的，頁面仍對齊前一天', () async {
      setupListedInstitutionalPending();

      final state = await load();

      expect(state.dataDate, y);
      expect(state.hasDataMismatch, isTrue);
      expect(state.price.latestPrice!.date, y);
      final summary = state.aiSummary!;
      expect(
        summary.overallLines,
        contains('summary.overallSupport'),
        reason: '今天收盤 104.5 在支撐 100 與壓力 120 之間',
      );
      expect(
        summary.overallLines,
        isNot(contains('summary.overallSupportBroken')),
        reason: '前一天的 95 才低於支撐',
      );
      expect(summary.keySignals, contains('summary.limitUp'));
    });

    test('🚨 上市法人還沒到：法人行寫前一天的日期', () async {
      setupListedInstitutionalPending();

      final state = await load();

      expect(
        state.aiSummary!.supportingData,
        contains('summary.institutionalFlowDated'),
      );
      expect(
        state.aiSummary!.supportingData,
        isNot(contains('summary.institutionalFlow')),
      );
    });

    test('法人也到了：摘要與頁面同一天，法人行不寫日期', () async {
      final rows = [_pricedRow(y, 95), _pricedRow(t, 104.5, change: 9.5)];
      setupLoadDataMocks(
        stock: createStock(market: 'TWSE'),
        priceHistory: rows,
        recentPrices: [rows[1], rows[0]],
        analysis: _analysisWithLevels(t),
        reasons: [createReason(date: t)],
        instHistory: [
          createInstitutional(date: y),
          createInstitutional(date: t),
        ],
        marketDates: {
          'TWSE': {y, t},
        },
      );

      final state = await load();

      expect(state.dataDate, t);
      expect(state.summaryDate, t);
      expect(
        state.aiSummary!.supportingData,
        contains('summary.institutionalFlow'),
      );
    });

    test('🚨 摘要日＝分析日：上市法人還沒到時是今天，不是頁面對齊的前一天', () async {
      setupListedInstitutionalPending();

      final state = await load();

      expect(state.summaryDate, t);
    });

    // 盤中：DB 最新價格是前一個交易日
    test('🚨 摘要日＝分析日：DB 最新價格是前一天時就是前一天，不是今天', () async {
      final rows = [_pricedRow(d2, 100), _pricedRow(y, 104.5, change: 4.5)];
      setupLoadDataMocks(
        stock: createStock(market: 'TWSE'),
        latestDataDate: y,
        priceHistory: rows,
        recentPrices: [rows[1], rows[0]],
        analysis: _analysisWithLevels(y),
        reasons: [createReason(date: y)],
        instHistory: [
          createInstitutional(date: d2),
          createInstitutional(date: y),
        ],
        marketDates: {
          'TWSE': {d2, y},
        },
      );

      final state = await load();

      expect(state.summaryDate, y);
    });

    // 頁面開著時每日更新完成、自動重載
    test('🚨 重載到新的分析日：摘要日跟著變', () async {
      final rows = [_pricedRow(d2, 100), _pricedRow(y, 104.5, change: 4.5)];
      setupLoadDataMocks(
        stock: createStock(market: 'TWSE'),
        latestDataDate: y,
        priceHistory: rows,
        recentPrices: [rows[1], rows[0]],
        analysis: _analysisWithLevels(y),
        reasons: [createReason(date: y)],
        instHistory: [createInstitutional(date: y)],
        marketDates: {
          'TWSE': {y},
        },
      );
      expect((await load()).summaryDate, y);

      setupListedInstitutionalPending();

      expect((await load()).summaryDate, t);
    });

    test('DB 沒有任何價格：沒有摘要日（卡片不標日期）', () async {
      setupLoadDataMocks(instHistory: []);
      when(() => mockDb.getLatestDataDate()).thenAnswer((_) async => null);
      when(
        () => mockDb.getPriceHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => <DailyPriceEntry>[]);
      when(
        () => mockDb.getRecentPrices(_testSymbol, count: 2),
      ).thenAnswer((_) async => <DailyPriceEntry>[]);
      when(
        () => mockFinMind.getInstitutionalData(
          stockId: any(named: 'stockId'),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => <FinMindInstitutional>[]);

      final state = await load();

      expect(state.error, isNull);
      expect(state.aiSummary, isNotNull);
      expect(state.summaryDate, isNull);
    });

    // 讀完分析日之後，每日更新才把今天的價格寫進 DB：分析還是前一天的
    test('🚨 分析日之後才寫進來的價格不進摘要（收盤、漲跌都不用它）', () async {
      final rows = [
        _pricedRow(d2, 110),
        _pricedRow(y, 104.5),
        _pricedRow(t, 95, change: -9.5),
      ];
      setupLoadDataMocks(
        stock: createStock(market: 'TWSE'),
        latestDataDate: y,
        priceHistory: rows,
        recentPrices: [rows[2], rows[1]],
        analysis: _analysisWithLevels(y),
        reasons: [createReason(date: y)],
        instHistory: [
          createInstitutional(date: d2),
          createInstitutional(date: y),
        ],
        marketDates: {
          'TWSE': {d2, y},
        },
      );

      final state = await load();

      final summary = state.aiSummary!;
      expect(
        summary.overallLines,
        contains('summary.overallSupport'),
        reason: '分析日收盤 104.5；隔天的 95 不能進摘要',
      );
      expect(
        summary.keySignals,
        isNot(contains('summary.limitUp')),
        reason: '分析日漲跌是 110→104.5；拿隔天的 95 當前一日會算成漲停',
      );
      expect(summary.riskFactors, isNot(contains('summary.limitDown')));
      expect(
        summary.supportingData,
        contains('summary.institutionalFlow'),
        reason: '摘要的收盤價與法人同一天',
      );
    });

    // 回看窗口內沒有任何價格（很久沒成交）：頁面顯示的是窗口外最後一筆
    test('價格歷史是空的：摘要沿用頁面顯示的那筆價格', () async {
      final stale = _pricedRow(
        t.subtract(const Duration(days: 400)),
        104.5,
        change: 4.5,
      );
      setupLoadDataMocks(
        stock: createStock(market: 'TWSE'),
        recentPrices: [stale],
        analysis: _analysisWithLevels(t),
        reasons: [createReason(date: t)],
        instHistory: [createInstitutional(date: y)],
      );
      when(
        () => mockDb.getPriceHistory(
          _testSymbol,
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => <DailyPriceEntry>[]);

      final state = await load();

      expect(state.price.latestPrice, same(stale));
      expect(state.aiSummary!.overallLines, contains('summary.overallSupport'));
    });

    // 保底：每日評分不替沒有收盤價的日子寫分析，正式資料不會有這個組合
    test('分析日那天沒有收盤價卻有分析：摘要用之前最近一筆有收盤價的', () async {
      final rows = [
        _pricedRow(d2, 100),
        _pricedRow(y, 104.5, change: 4.5),
        _pricedRow(t, null),
      ];
      setupLoadDataMocks(
        stock: createStock(market: 'TWSE'),
        priceHistory: rows,
        recentPrices: [rows[2], rows[1]],
        analysis: _analysisWithLevels(t),
        reasons: [createReason(date: t)],
        instHistory: [
          createInstitutional(date: d2),
          createInstitutional(date: y),
        ],
        marketDates: {
          'TWSE': {d2, y, t},
        },
      );

      final state = await load();

      expect(state.aiSummary!.overallLines, contains('summary.overallSupport'));
      expect(
        state.aiSummary!.supportingData,
        contains('summary.institutionalFlow'),
        reason: '摘要的收盤價（前一天）與法人同一天',
      );
    });
  });
}
