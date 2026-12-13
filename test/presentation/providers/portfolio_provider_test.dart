import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/utils/calendar_month.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/portfolio_repository.dart';
import 'package:daredevil/presentation/providers/portfolio_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';

import '../../helpers/portfolio_data_builders.dart';

// ==========================================
// Mocks
// ==========================================

class MockAppDatabase extends Mock implements AppDatabase {}

class MockPortfolioRepository extends Mock implements PortfolioRepository {}

class _FixedClock implements AppClock {
  @override
  DateTime now() => DateTime(2026, 10, 2, 21, 30);
}

// ==========================================
// Test Helpers
// ==========================================

PortfolioPositionEntry createPosition({
  required int id,
  required String symbol,
  double quantity = 1000,
  double avgCost = 100,
  double realizedPnl = 0,
  double totalDividendReceived = 0,
  String? note,
}) {
  return PortfolioPositionEntry(
    id: id,
    symbol: symbol,
    quantity: quantity,
    avgCost: avgCost,
    realizedPnl: realizedPnl,
    totalDividendReceived: totalDividendReceived,
    note: note,
    createdAt: DateTime.utc(2026, 2, 13),
    updatedAt: DateTime.utc(2026, 2, 13),
  );
}

StockMasterEntry createStock({
  required String symbol,
  String? name,
  String? market,
  String? industry,
}) {
  return StockMasterEntry(
    symbol: symbol,
    name: name ?? '測試股票',
    market: market ?? 'TWSE',
    industry: industry ?? '半導體業',
    isActive: true,
    updatedAt: DateTime.utc(2026, 2, 13),
  );
}

DailyPriceEntry createPrice({required String symbol, double close = 100}) {
  return DailyPriceEntry(
    symbol: symbol,
    date: DateTime.utc(2026, 2, 13),
    open: close,
    high: close * 1.02,
    low: close * 0.98,
    close: close,
    volume: 10000,
  );
}

// ==========================================
// Tests
// ==========================================

void main() {
  group('summary.unpricedCount(2026-08-29 靜默稽核 #5)', () {
    // 缺價持股以成本價計值、未實現損益恰為 0,混進總報酬——停牌/跌停
    // 鎖死的重倉股讓總報酬看起來平穩,aggregate 原本無任何「N 檔未計價」
    // 指標。
    PortfolioPositionData pos(String sym, {double? price, double qty = 1000}) =>
        PortfolioPositionData(
          symbol: sym,
          stockName: sym,
          market: 'TWSE',
          quantity: qty,
          avgCost: 100,
          realizedPnl: 0,
          totalDividendReceived: 0,
          currentPrice: price,
        );

    test('🚨 缺價的在倉持股要計數', () {
      final state = PortfolioState(
        positions: [pos('2330', price: 600), pos('9999'), pos('8888')],
      );
      expect(state.summary.unpricedCount, 2);
    });

    test('全部有價 → 0;已平倉(quantity 0)缺價不計', () {
      final state = PortfolioState(
        positions: [pos('2330', price: 600), pos('1111', qty: 0)],
      );
      expect(state.summary.unpricedCount, 0);
    });
  });

  setUpAll(() => registerFallbackValue(DateTime(2026)));

  late MockAppDatabase mockDb;
  late MockPortfolioRepository mockRepo;
  late ProviderContainer container;

  setUp(() {
    mockDb = MockAppDatabase();
    mockRepo = MockPortfolioRepository();

    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(mockDb),
        portfolioRepositoryProvider.overrideWithValue(mockRepo),
        appClockProvider.overrideWithValue(_FixedClock()),
      ],
    );
    when(
      () => mockDb.getRecentPrices(any(), count: any(named: 'count')),
    ).thenAnswer((_) async => const []);
    when(
      () => mockDb.getPriceHistoryBatch(
        any(),
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) async => const {});
  });

  tearDown(() {
    container.dispose();
  });

  group('TransactionType', () {
    test('fromValue converts string to enum', () {
      expect(TransactionType.fromValue('BUY'), TransactionType.buy);
      expect(TransactionType.fromValue('SELL'), TransactionType.sell);
      expect(
        TransactionType.fromValue('DIVIDEND_CASH'),
        TransactionType.dividendCash,
      );
      expect(
        TransactionType.fromValue('DIVIDEND_STOCK'),
        TransactionType.dividendStock,
      );
      expect(TransactionType.fromValue('ADJUST'), TransactionType.adjust);
    });

    test('value returns correct string', () {
      expect(TransactionType.buy.value, 'BUY');
      expect(TransactionType.sell.value, 'SELL');
    });
  });

  group('PortfolioPositionData', () {
    test('marketValue uses currentPrice when available', () {
      const pos = PortfolioPositionData(
        symbol: '2330',
        quantity: 1000,
        avgCost: 500,
        realizedPnl: 0,
        totalDividendReceived: 0,
        currentPrice: 600,
      );

      expect(pos.marketValue, 600000); // 1000 * 600
    });

    test('marketValue falls back to avgCost when no currentPrice', () {
      const pos = PortfolioPositionData(
        symbol: '2330',
        quantity: 1000,
        avgCost: 500,
        realizedPnl: 0,
        totalDividendReceived: 0,
      );

      expect(pos.marketValue, 500000); // 1000 * 500
    });

    test('unrealizedPnl calculates correctly', () {
      const pos = PortfolioPositionData(
        symbol: '2330',
        quantity: 1000,
        avgCost: 500,
        realizedPnl: 0,
        totalDividendReceived: 0,
        currentPrice: 600,
      );

      expect(pos.unrealizedPnl, 100000); // (600-500)*1000
    });

    test('unrealizedPnl is zero when no currentPrice', () {
      const pos = PortfolioPositionData(
        symbol: '2330',
        quantity: 1000,
        avgCost: 500,
        realizedPnl: 0,
        totalDividendReceived: 0,
      );

      expect(pos.unrealizedPnl, 0);
    });

    test('unrealizedPnlPct calculates correctly', () {
      const pos = PortfolioPositionData(
        symbol: '2330',
        quantity: 1000,
        avgCost: 500,
        realizedPnl: 0,
        totalDividendReceived: 0,
        currentPrice: 600,
      );

      expect(pos.unrealizedPnlPct, 20.0); // (600-500)/500 * 100
    });

    test('unrealizedPnlPct is zero when avgCost is zero', () {
      const pos = PortfolioPositionData(
        symbol: '2330',
        quantity: 1000,
        avgCost: 0, // e.g. from stock dividend
        realizedPnl: 0,
        totalDividendReceived: 0,
        currentPrice: 600,
      );

      expect(pos.unrealizedPnlPct, 0); // avoids division by zero
    });

    test('totalPnl includes realized + unrealized + dividends', () {
      const pos = PortfolioPositionData(
        symbol: '2330',
        quantity: 1000,
        avgCost: 500,
        realizedPnl: 50000,
        totalDividendReceived: 10000,
        currentPrice: 600,
      );

      // realized(50000) + unrealized(100000) + dividends(10000)
      expect(pos.totalPnl, 160000);
    });

    test('costBasis is quantity * avgCost', () {
      const pos = PortfolioPositionData(
        symbol: '2330',
        quantity: 1000,
        avgCost: 500,
        realizedPnl: 0,
        totalDividendReceived: 0,
      );

      expect(pos.costBasis, 500000);
    });
    test('copyWithPrice:只換現價,其他欄位(含價格日期、價差)不變', () {
      final p = PortfolioPositionData(
        symbol: '2330',
        market: 'TWSE',
        quantity: 1000,
        avgCost: 500,
        realizedPnl: 10,
        totalDividendReceived: 5,
        currentPrice: 600,
        priceDate: DateTime(2026, 10, 5),
        priceChangeAmount: 6,
      );
      final live = p.copyWithPrice(612);
      expect(live.currentPrice, 612);
      expect(live.unrealizedPnl, closeTo(112000, 1e-6));
      expect(live.priceDate, DateTime(2026, 10, 5));
      expect(live.priceChangeAmount, 6);
      expect(live.market, 'TWSE');
      expect(live.realizedPnl, 10);
    });
  });

  group('PortfolioSummary', () {
    test('empty summary has all zeros', () {
      expect(PortfolioSummary.empty.totalMarketValue, 0);
      expect(PortfolioSummary.empty.positionCount, 0);
      expect(PortfolioSummary.empty.totalPnl, 0);
      expect(PortfolioSummary.empty.totalPnlPct, 0);
    });

    test('totalPnlPct is 0 when totalCostBasis is 0', () {
      const summary = PortfolioSummary(
        totalMarketValue: 0,
        totalCostBasis: 0,
        totalUnrealizedPnl: 0,
        totalRealizedPnl: 0,
        totalDividends: 0,
        positionCount: 0,
      );

      expect(summary.totalPnlPct, 0);
    });
  });

  group('PortfolioState', () {
    test('has correct default values', () {
      const state = PortfolioState();

      expect(state.positions, isEmpty);
      expect(state.performance, isNull);
      expect(state.dividendAnalysis, isNull);
      expect(state.isLoading, isFalse);
      expect(state.error, isNull);
    });

    test('summary returns empty when no positions', () {
      const state = PortfolioState();
      final summary = state.summary;

      expect(summary.positionCount, 0);
      expect(summary.totalMarketValue, 0);
    });

    test('summary calculates from positions', () {
      const state = PortfolioState(
        positions: [
          PortfolioPositionData(
            symbol: '2330',
            quantity: 1000,
            avgCost: 500,
            realizedPnl: 0,
            totalDividendReceived: 0,
            currentPrice: 600,
          ),
          PortfolioPositionData(
            symbol: '2317',
            quantity: 500,
            avgCost: 100,
            realizedPnl: 0,
            totalDividendReceived: 0,
            currentPrice: 120,
          ),
        ],
      );

      final summary = state.summary;
      expect(summary.positionCount, 2);
      expect(summary.totalMarketValue, 660000); // 600*1000 + 120*500
      expect(summary.totalCostBasis, 550000); // 500*1000 + 100*500
      expect(summary.totalUnrealizedPnl, 110000); // 100*1000 + 20*500
    });

    test('summary positionCount excludes zero-quantity positions', () {
      const state = PortfolioState(
        positions: [
          PortfolioPositionData(
            symbol: '2330',
            quantity: 1000,
            avgCost: 500,
            realizedPnl: 0,
            totalDividendReceived: 0,
          ),
          PortfolioPositionData(
            symbol: '2317',
            quantity: 0, // sold all
            avgCost: 100,
            realizedPnl: 5000,
            totalDividendReceived: 0,
          ),
        ],
      );

      expect(state.summary.positionCount, 1);
    });

    test('allocationMap calculates percentages', () {
      const state = PortfolioState(
        positions: [
          PortfolioPositionData(
            symbol: '2330',
            quantity: 1000,
            avgCost: 500,
            realizedPnl: 0,
            totalDividendReceived: 0,
            currentPrice: 600,
          ),
          PortfolioPositionData(
            symbol: '2317',
            quantity: 1000,
            avgCost: 100,
            realizedPnl: 0,
            totalDividendReceived: 0,
            currentPrice: 200,
          ),
        ],
      );

      final allocation = state.allocationMap;
      // 2330: 600000 / 800000 = 75%
      // 2317: 200000 / 800000 = 25%
      expect(allocation['2330'], 75.0);
      expect(allocation['2317'], 25.0);
    });

    test('allocationMap is empty when total value is zero', () {
      const state = PortfolioState(
        positions: [
          PortfolioPositionData(
            symbol: '2330',
            quantity: 0,
            avgCost: 500,
            realizedPnl: 0,
            totalDividendReceived: 0,
          ),
        ],
      );

      expect(state.allocationMap, isEmpty);
    });

    test('copyWith preserves error with sentinel', () {
      const original = PortfolioState(error: 'Some error');

      // Not passing error should preserve it
      final state1 = original.copyWith(isLoading: true);
      expect(state1.error, 'Some error');

      // Explicitly passing null should clear it
      final state2 = original.copyWith(error: null);
      expect(state2.error, isNull);
    });
    test('positionOf 與 priceDate(在倉持股價格日期的最大值)', () {
      PortfolioPositionData p(String s, DateTime? d, {double qty = 1}) =>
          PortfolioPositionData(
            symbol: s,
            quantity: qty,
            avgCost: 1,
            realizedPnl: 0,
            totalDividendReceived: 0,
            currentPrice: 1,
            priceDate: d,
          );
      final state = PortfolioState(
        positions: [
          p('A', DateTime(2026, 10, 5)),
          p('B', DateTime(2026, 10, 6)),
          p('C', DateTime(2026, 10, 7), qty: 0),
          p('D', null),
        ],
      );
      expect(state.positionOf('B')!.symbol, 'B');
      expect(state.positionOf('X'), isNull);
      expect(state.priceDate, DateTime(2026, 10, 6));
      expect(const PortfolioState().priceDate, isNull);
    });
  });

  group('PortfolioNotifier', () {
    void stubPositions(
      List<PortfolioPositionEntry> positions, {
      required double close,
    }) {
      when(
        () => mockDb.getPortfolioPositions(),
      ).thenAnswer((_) async => positions);
      when(() => mockDb.getStocksBatch(any())).thenAnswer(
        (_) async => {
          for (final p in positions) p.symbol: createStock(symbol: p.symbol),
        },
      );
      when(() => mockDb.getLatestPricesBatch(any())).thenAnswer(
        (_) async => {
          for (final p in positions)
            p.symbol: createPrice(symbol: p.symbol, close: close),
        },
      );
      when(
        () => mockDb.getAllPortfolioTransactions(),
      ).thenAnswer((_) async => []);
    }

    /// 兩市場 2021-01～2026-09 完成、10 月列到 10/2（_FixedClock 的今天）
    List<DividendListingEntry> fullListings() => [
      for (final market in [MarketCode.twse, MarketCode.tpex])
        DividendListingEntry(
          market: market,
          year: 2026,
          month: 10,
          listedThrough: DateTime(2026, 10, 2),
        ),
    ];

    List<DividendMonthLedgerEntry> fullLedger() => [
      for (final market in [MarketCode.twse, MarketCode.tpex])
        for (final m in CalendarMonth.descending(
          from: const CalendarMonth(2021, 1),
          to: const CalendarMonth(2026, 9),
        ))
          DividendMonthLedgerEntry(
            market: market,
            year: m.year,
            month: m.month,
            completedAt: DateTime(2026, 10, 1),
            listedRows: 1,
            knownRows: 1,
            skippedSymbols: '',
            pricesRecorded: true,
          ),
    ];

    /// 2330 近一年只有 2026-09-16 一次除息：近一年殖利率＝7 ÷ 2385
    final distributions2330 = {
      '2330': [
        DividendDistributionEntry(
          symbol: '2330',
          exDate: DateTime(2026, 9, 16),
          cashDividend: 7,
          stockSharesPerThousand: 0,
          closeBefore: 2385,
          referencePrice: 2378,
        ),
      ],
    };

    StockValuationEntry valuation2330({
      required DateTime date,
      double? dividendYield = 2.0,
    }) => StockValuationEntry(
      symbol: '2330',
      date: date,
      per: 20,
      pbr: 5,
      dividendYield: dividendYield,
    );

    /// 股利分析的讀取：完整度事實、配發表、官方估值與估值日收盤
    void stubDividendReads({
      List<DividendListingEntry> listings = const [],
      List<DividendMonthLedgerEntry> ledger = const [],
      Map<String, List<DividendDistributionEntry>> distributions = const {},
      Map<String, StockValuationEntry> valuations = const {},
      Map<(String, DateTime), DailyPriceEntry> pricesOnDate = const {},
    }) {
      when(
        () => mockDb.getDividendListings(),
      ).thenAnswer((_) async => listings);
      when(
        () => mockDb.getDividendMonthLedgerEntries(),
      ).thenAnswer((_) async => ledger);
      when(() => mockDb.getDividendUnresolved()).thenAnswer((_) async => []);
      when(
        () => mockDb.getDividendMissingPriceKeys(),
      ).thenAnswer((_) async => <(String, DateTime)>{});
      when(
        () => mockDb.getDividendDistributionsBatch(any()),
      ).thenAnswer((_) async => distributions);
      when(
        () => mockDb.getLatestValuationsBatch(any()),
      ).thenAnswer((_) async => valuations);
      when(() => mockDb.getPriceOnDate(any(), any())).thenAnswer(
        (inv) async =>
            pricesOnDate[(
              inv.positionalArguments[0] as String,
              inv.positionalArguments[1] as DateTime,
            )],
      );
    }

    test('initial state is empty', () {
      final state = container.read(portfolioProvider);

      expect(state.positions, isEmpty);
      expect(state.isLoading, isFalse);
      expect(state.error, isNull);
    });

    test('loadPositions with empty portfolio', () async {
      when(() => mockDb.getPortfolioPositions()).thenAnswer((_) async => []);

      final notifier = container.read(portfolioProvider.notifier);
      await notifier.loadPositions();

      final state = container.read(portfolioProvider);
      expect(state.isLoading, isFalse);
      expect(state.positions, isEmpty);
      expect(state.performance, isNotNull);
      expect(state.dividendAnalysis, isNotNull);
    });

    test('loadPositions loads positions with stock info and prices', () async {
      final positions = [
        createPosition(id: 1, symbol: '2330', quantity: 1000, avgCost: 500),
      ];

      when(
        () => mockDb.getPortfolioPositions(),
      ).thenAnswer((_) async => positions);

      when(() => mockDb.getStocksBatch(any())).thenAnswer(
        (_) async => {'2330': createStock(symbol: '2330', name: '台積電')},
      );

      when(() => mockDb.getLatestPricesBatch(any())).thenAnswer(
        (_) async => {'2330': createPrice(symbol: '2330', close: 600)},
      );

      when(
        () => mockDb.getAllPortfolioTransactions(),
      ).thenAnswer((_) async => []);

      stubDividendReads();

      final notifier = container.read(portfolioProvider.notifier);
      await notifier.loadPositions();

      final state = container.read(portfolioProvider);
      expect(state.isLoading, isFalse);
      expect(state.error, isNull);
      expect(state.positions.length, 1);
      expect(state.positions[0].symbol, '2330');
      expect(state.positions[0].stockName, '台積電');
      expect(state.positions[0].currentPrice, 600.0);
      expect(state.positions[0].quantity, 1000);
    });

    test('🚨 載入時帶出價格那一筆的日期與漲跌價差(判斷是不是今天、今日損益的昨收)', () async {
      final positions = [
        createPosition(id: 1, symbol: '2330', quantity: 1000, avgCost: 500),
      ];
      when(
        () => mockDb.getPortfolioPositions(),
      ).thenAnswer((_) async => positions);
      when(
        () => mockDb.getStocksBatch(any()),
      ).thenAnswer((_) async => {'2330': createStock(symbol: '2330')});
      when(() => mockDb.getLatestPricesBatch(any())).thenAnswer(
        (_) async => {
          '2330': DailyPriceEntry(
            symbol: '2330',
            date: DateTime(2026, 10, 5),
            close: 600,
            priceChange: 6,
          ),
        },
      );
      when(
        () => mockDb.getAllPortfolioTransactions(),
      ).thenAnswer((_) async => []);
      stubDividendReads();

      await container.read(portfolioProvider.notifier).loadPositions();

      final p = container.read(portfolioProvider).positions.single;
      expect(p.priceDate, DateTime(2026, 10, 5));
      expect(p.priceChangeAmount, 6);
      verifyNever(
        () => mockDb.getRecentPrices(any(), count: any(named: 'count')),
      );
    });

    PortfolioTransactionEntry tx(
      int id,
      String symbol,
      String type,
      DateTime date,
      double quantity,
      double price,
    ) => PortfolioTransactionEntry(
      id: id,
      symbol: symbol,
      txType: type,
      date: date,
      quantity: quantity,
      price: price,
      fee: 0,
      tax: 0,
      createdAt: date,
    );

    /// [from]～[to] 的平日，各一根收盤
    List<DailyPriceEntry> dailyBars(
      String symbol,
      DateTime from,
      DateTime to,
      double Function(DateTime day) close,
    ) => [
      for (
        var d = from;
        !d.isAfter(to);
        d = DateTime(d.year, d.month, d.day + 1)
      )
        if (d.weekday <= DateTime.friday)
          DailyPriceEntry(symbol: symbol, date: d, close: close(d)),
    ];

    void stubHoldings({
      required double quantity,
      required double avgCost,
      required double latestClose,
      required List<PortfolioTransactionEntry> transactions,
      required Map<String, List<DailyPriceEntry>> history,
    }) {
      when(() => mockDb.getPortfolioPositions()).thenAnswer(
        (_) async => [
          createPosition(
            id: 1,
            symbol: '2330',
            quantity: quantity,
            avgCost: avgCost,
          ),
        ],
      );
      when(
        () => mockDb.getStocksBatch(any()),
      ).thenAnswer((_) async => {'2330': createStock(symbol: '2330')});
      when(() => mockDb.getLatestPricesBatch(any())).thenAnswer(
        (_) async => {
          '2330': DailyPriceEntry(
            symbol: '2330',
            date: DateTime(2026, 10, 2),
            close: latestClose,
            priceChange: 0,
          ),
        },
      );
      when(
        () => mockDb.getAllPortfolioTransactions(),
      ).thenAnswer((_) async => transactions);
      when(
        () => mockDb.getPriceHistoryBatch(
          any(),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => history);
    }

    test('🚨 期間報酬：交易過的每一檔（含已賣光）讀資料日前 45 天到資料日的收盤與配發', () async {
      stubHoldings(
        quantity: 20,
        avgCost: 2040,
        latestClose: 2030,
        transactions: [
          tx(1, '2603', 'BUY', DateTime(2026, 8, 3), 1000, 200),
          tx(2, '2603', 'SELL', DateTime(2026, 9, 1), 1000, 210),
          tx(3, '2330', 'BUY', DateTime(2026, 10, 2), 20, 2040),
        ],
        history: {
          '2330': [
            DailyPriceEntry(
              symbol: '2330',
              date: DateTime(2026, 10, 1),
              close: 2000,
            ),
            DailyPriceEntry(
              symbol: '2330',
              date: DateTime(2026, 10, 2),
              close: 2030,
            ),
          ],
        },
      );
      stubDividendReads(listings: fullListings(), ledger: fullLedger());

      await container.read(portfolioProvider.notifier).loadPositions();

      final captured = verify(
        () => mockDb.getPriceHistoryBatch(
          captureAny(),
          startDate: captureAny(named: 'startDate'),
          endDate: captureAny(named: 'endDate'),
        ),
      ).captured;
      expect((captured[0] as List<String>).toSet(), {'2330', '2603'});
      expect(captured[1], DateTime(2026, 8, 18));
      expect(captured[2], DateTime(2026, 10, 3));
      final distributionSymbols = verify(
        () => mockDb.getDividendDistributionsBatch(captureAny()),
      ).captured.single;
      expect((distributionSymbols as List<String>).toSet(), {'2330', '2603'});
      final returns = container.read(portfolioProvider).performance!;
      expect(
        returns.periodReturns.daily,
        closeTo((2030 - 2040) / 2040 * 100, 1e-9),
      );
    });

    test('🚨 期間報酬：除息日以配發表的前收盤與參考價入帳', () async {
      // 2330 2026-09-16 除息：前收 2385、參考價 2378（distributions2330）
      stubHoldings(
        quantity: 1000,
        avgCost: 2300,
        latestClose: 2378,
        transactions: [tx(1, '2330', 'BUY', DateTime(2026, 9, 1), 1000, 2300)],
        history: {
          '2330': dailyBars(
            '2330',
            DateTime(2026, 9, 1),
            DateTime(2026, 10, 2),
            (d) => d.isBefore(DateTime(2026, 9, 16)) ? 2385 : 2378,
          ),
        },
      );
      stubDividendReads(
        listings: fullListings(),
        ledger: fullLedger(),
        distributions: distributions2330,
      );

      await container.read(portfolioProvider.notifier).loadPositions();

      final returns = container.read(portfolioProvider).performance!;
      // 月窗口含 9/16：股價少 7 元、流入 7 元 → 0%
      expect(returns.periodReturns.monthly, closeTo(0, 1e-9));
    });

    test('前一筆的日期不早於最新那一筆 → 不推回價差', () async {
      final positions = [
        createPosition(id: 1, symbol: '6488', quantity: 100, avgCost: 400),
      ];
      when(
        () => mockDb.getPortfolioPositions(),
      ).thenAnswer((_) async => positions);
      when(() => mockDb.getStocksBatch(any())).thenAnswer(
        (_) async => {'6488': createStock(symbol: '6488', market: 'TPEx')},
      );
      final latest = DailyPriceEntry(
        symbol: '6488',
        date: DateTime(2026, 10, 5),
        close: 420,
      );
      when(
        () => mockDb.getLatestPricesBatch(any()),
      ).thenAnswer((_) async => {'6488': latest});
      when(() => mockDb.getRecentPrices('6488', count: 2)).thenAnswer(
        (_) async => [
          latest,
          DailyPriceEntry(
            symbol: '6488',
            date: DateTime(2026, 10, 5),
            close: 410,
          ),
        ],
      );
      when(
        () => mockDb.getAllPortfolioTransactions(),
      ).thenAnswer((_) async => []);
      stubDividendReads();

      await container.read(portfolioProvider.notifier).loadPositions();

      expect(
        container.read(portfolioProvider).positions.single.priceChangeAmount,
        isNull,
      );
    });

    test('🚨 交易所價差缺(例如上櫃單檔走 FinMind 寫入)→ 以前一筆收盤推回價差', () async {
      final positions = [
        createPosition(id: 1, symbol: '6488', quantity: 100, avgCost: 400),
      ];
      when(
        () => mockDb.getPortfolioPositions(),
      ).thenAnswer((_) async => positions);
      when(() => mockDb.getStocksBatch(any())).thenAnswer(
        (_) async => {'6488': createStock(symbol: '6488', market: 'TPEx')},
      );
      final latest = DailyPriceEntry(
        symbol: '6488',
        date: DateTime(2026, 10, 5),
        close: 420,
      );
      when(
        () => mockDb.getLatestPricesBatch(any()),
      ).thenAnswer((_) async => {'6488': latest});
      when(() => mockDb.getRecentPrices('6488', count: 2)).thenAnswer(
        (_) async => [
          latest,
          DailyPriceEntry(
            symbol: '6488',
            date: DateTime(2026, 10, 2),
            close: 410,
          ),
        ],
      );
      when(
        () => mockDb.getAllPortfolioTransactions(),
      ).thenAnswer((_) async => []);
      stubDividendReads();

      await container.read(portfolioProvider.notifier).loadPositions();

      expect(
        container.read(portfolioProvider).positions.single.priceChangeAmount,
        10,
      );
    });
    test('loadPositions handles error gracefully', () async {
      when(
        () => mockDb.getPortfolioPositions(),
      ).thenThrow(Exception('DB Error'));

      final notifier = container.read(portfolioProvider.notifier);
      await notifier.loadPositions();

      final state = container.read(portfolioProvider);
      expect(state.isLoading, isFalse);
      expect(state.error, isNotNull);
      expect(state.error, isNotEmpty);
    });

    test('addBuy delegates to repository and reloads', () async {
      when(
        () => mockRepo.addBuyTransaction(
          symbol: any(named: 'symbol'),
          date: any(named: 'date'),
          quantity: any(named: 'quantity'),
          price: any(named: 'price'),
          fee: any(named: 'fee'),
          note: any(named: 'note'),
        ),
      ).thenAnswer((_) async {});

      // Setup for loadPositions (called after addBuy)
      when(() => mockDb.getPortfolioPositions()).thenAnswer((_) async => []);

      final notifier = container.read(portfolioProvider.notifier);
      await notifier.addBuy(
        symbol: '2330',
        date: DateTime.utc(2026, 2, 13),
        quantity: 1000,
        price: 500,
      );

      verify(
        () => mockRepo.addBuyTransaction(
          symbol: '2330',
          date: DateTime.utc(2026, 2, 13),
          quantity: 1000,
          price: 500,
          fee: null,
          note: null,
        ),
      ).called(1);
    });

    test('addSell delegates to repository and reloads', () async {
      when(
        () => mockRepo.addSellTransaction(
          symbol: any(named: 'symbol'),
          date: any(named: 'date'),
          quantity: any(named: 'quantity'),
          price: any(named: 'price'),
          fee: any(named: 'fee'),
          tax: any(named: 'tax'),
          note: any(named: 'note'),
        ),
      ).thenAnswer((_) async {});

      when(() => mockDb.getPortfolioPositions()).thenAnswer((_) async => []);

      final notifier = container.read(portfolioProvider.notifier);
      await notifier.addSell(
        symbol: '2330',
        date: DateTime.utc(2026, 2, 13),
        quantity: 500,
        price: 600,
      );

      verify(
        () => mockRepo.addSellTransaction(
          symbol: '2330',
          date: DateTime.utc(2026, 2, 13),
          quantity: 500,
          price: 600,
          fee: null,
          tax: null,
          note: null,
        ),
      ).called(1);
    });

    test('addAdjust 寫入 repository 後重載', () async {
      when(
        () => mockRepo.addAdjustTransaction(
          symbol: any(named: 'symbol'),
          date: any(named: 'date'),
          sharesAfter: any(named: 'sharesAfter'),
          refund: any(named: 'refund'),
          note: any(named: 'note'),
        ),
      ).thenAnswer((_) async {});
      when(() => mockDb.getPortfolioPositions()).thenAnswer((_) async => []);

      await container
          .read(portfolioProvider.notifier)
          .addAdjust(
            symbol: '2330',
            date: DateTime(2026, 11, 2),
            sharesAfter: 900,
            refund: 1000,
            note: '減資',
          );

      verifyInOrder([
        () => mockRepo.addAdjustTransaction(
          symbol: '2330',
          date: DateTime(2026, 11, 2),
          sharesAfter: 900,
          refund: 1000,
          note: '減資',
        ),
        () => mockDb.getPortfolioPositions(),
      ]);
    });

    group('latestCloseDate', () {
      Future<DateTime?> latest(DailyPriceEntry? price) {
        when(
          () => mockDb.getLatestPrice('2330'),
        ).thenAnswer((_) async => price);
        return container
            .read(portfolioProvider.notifier)
            .latestCloseDate('2330');
      }

      test('最新一列有收盤：那一列的日期，不含時刻', () async {
        final price = DailyPriceEntry(
          symbol: '2330',
          date: DateTime(2026, 11, 2, 13, 30),
          close: 600,
        );
        expect(await latest(price), DateTime(2026, 11, 2));
      });

      test('沒有價格、最新一列沒有收盤：null', () async {
        expect(await latest(null), isNull);
        expect(
          await latest(
            DailyPriceEntry(symbol: '2330', date: DateTime(2026, 11, 2)),
          ),
          isNull,
        );
      });
    });

    test('addDividend delegates to repository and reloads', () async {
      when(
        () => mockRepo.addDividendTransaction(
          symbol: any(named: 'symbol'),
          date: any(named: 'date'),
          amount: any(named: 'amount'),
          isCash: any(named: 'isCash'),
          note: any(named: 'note'),
        ),
      ).thenAnswer((_) async {});

      when(() => mockDb.getPortfolioPositions()).thenAnswer((_) async => []);

      final notifier = container.read(portfolioProvider.notifier);
      await notifier.addDividend(
        symbol: '2330',
        date: DateTime.utc(2026, 2, 13),
        amount: 3.5,
        isCash: true,
      );

      verify(
        () => mockRepo.addDividendTransaction(
          symbol: '2330',
          date: DateTime.utc(2026, 2, 13),
          amount: 3.5,
          isCash: true,
          note: null,
        ),
      ).called(1);
    });

    test('deleteTransaction delegates to repository and reloads', () async {
      when(
        () => mockRepo.deleteTransaction(any(), any()),
      ).thenAnswer((_) async {});

      when(() => mockDb.getPortfolioPositions()).thenAnswer((_) async => []);

      final notifier = container.read(portfolioProvider.notifier);
      await notifier.deleteTransaction(42, '2330');

      verify(() => mockRepo.deleteTransaction(42, '2330')).called(1);
    });

    group('寫入交易後重讀交易紀錄', () {
      final date = DateTime(2026, 11, 2);

      final deletedTx = createTestPortfolioTransaction(symbol: '2330');

      /// 明細頁開著（有人在看這檔的交易紀錄）時執行 [write]，回傳重讀幾次
      Future<int> rereadsAfter(
        Future<void> Function(PortfolioNotifier notifier) write,
      ) async {
        var reads = 0;
        when(() => mockDb.getTransactionsForSymbol('2330')).thenAnswer((
          _,
        ) async {
          reads++;
          return [];
        });
        final provider = positionTransactionsProvider('2330');
        container.listen(provider, (_, _) {});
        await container.read(provider.future);
        final before = reads;

        await write(container.read(portfolioProvider.notifier));
        await container.read(provider.future);
        return reads - before;
      }

      setUp(() {
        when(() => mockDb.getPortfolioPositions()).thenAnswer((_) async => []);
        when(
          () => mockRepo.addBuyTransaction(
            symbol: any(named: 'symbol'),
            date: any(named: 'date'),
            quantity: any(named: 'quantity'),
            price: any(named: 'price'),
            fee: any(named: 'fee'),
            note: any(named: 'note'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => mockRepo.addSellTransaction(
            symbol: any(named: 'symbol'),
            date: any(named: 'date'),
            quantity: any(named: 'quantity'),
            price: any(named: 'price'),
            fee: any(named: 'fee'),
            tax: any(named: 'tax'),
            note: any(named: 'note'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => mockRepo.addDividendTransaction(
            symbol: any(named: 'symbol'),
            date: any(named: 'date'),
            amount: any(named: 'amount'),
            isCash: any(named: 'isCash'),
            note: any(named: 'note'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => mockRepo.addAdjustTransaction(
            symbol: any(named: 'symbol'),
            date: any(named: 'date'),
            sharesAfter: any(named: 'sharesAfter'),
            refund: any(named: 'refund'),
            note: any(named: 'note'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => mockRepo.updateTransaction(
            txId: any(named: 'txId'),
            symbol: any(named: 'symbol'),
            date: any(named: 'date'),
            quantity: any(named: 'quantity'),
            price: any(named: 'price'),
            fee: any(named: 'fee'),
            tax: any(named: 'tax'),
            note: any(named: 'note'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => mockRepo.deleteTransaction(any(), any()),
        ).thenAnswer((_) async {});
        when(
          () => mockRepo.restoreTransaction(deletedTx),
        ).thenAnswer((_) async {});
      });

      final writes = <String, Future<void> Function(PortfolioNotifier)>{
        '買進': (n) =>
            n.addBuy(symbol: '2330', date: date, quantity: 1000, price: 500),
        '賣出': (n) =>
            n.addSell(symbol: '2330', date: date, quantity: 1000, price: 500),
        '股利': (n) =>
            n.addDividend(symbol: '2330', date: date, amount: 10, isCash: true),
        '股數調整': (n) => n.addAdjust(
          symbol: '2330',
          date: date,
          sharesAfter: 4000,
          refund: 0,
        ),
        '編輯': (n) => n.updateTransaction(
          txId: 1,
          symbol: '2330',
          date: date,
          quantity: 1000,
          price: 500,
        ),
        '刪除': (n) => n.deleteTransaction(1, '2330'),
        '復原': (n) => n.restoreTransaction(deletedTx),
      };
      for (final MapEntry(key: name, value: write) in writes.entries) {
        test(name, () async {
          expect(await rereadsAfter(write), 1);
        });
      }

      for (final MapEntry(key: name, value: write) in writes.entries) {
        test('$name寫入成功、重載持股失敗：照樣重讀，拋出的是「已儲存」', () async {
          when(
            () => mockDb.getPortfolioPositions(),
          ).thenAnswer((_) async => throw Exception('DB Error'));

          final rereads = await rereadsAfter(
            (n) =>
                expectLater(write(n), throwsA(isA<SavedButStaleException>())),
          );
          expect(rereads, 1);
        });
      }

      test('復原：把刪掉的那一筆交給 repository', () async {
        await rereadsAfter((n) => n.restoreTransaction(deletedTx));

        verify(() => mockRepo.restoreTransaction(deletedTx)).called(1);
      });

      test('寫入失敗：不重讀', () async {
        when(
          () => mockRepo.deleteTransaction(any(), any()),
        ).thenAnswer((_) async => throw Exception('DB Error'));

        final rereads = await rereadsAfter(
          (n) => expectLater(n.deleteTransaction(1, '2330'), throwsException),
        );
        expect(rereads, 0);
      });
    });

    test('股利分析：官方殖利率 × 估值日收盤（不是最新收盤）', () async {
      stubPositions([
        createPosition(id: 1, symbol: '2330', quantity: 1000, avgCost: 500),
      ], close: 1200);
      stubDividendReads(
        valuations: {
          '2330': StockValuationEntry(
            symbol: '2330',
            date: DateTime(2026, 9, 30),
            per: 20,
            pbr: 5,
            dividendYield: 2.0,
          ),
        },
        pricesOnDate: {
          ('2330', DateTime(2026, 9, 30)): createPrice(
            symbol: '2330',
            close: 1000,
          ),
        },
      );

      await container.read(portfolioProvider.notifier).loadPositions();

      final info = container
          .read(portfolioProvider)
          .dividendAnalysis!
          .stockDividends
          .single;
      expect(info.estimatedDividendPerShare, closeTo(20, 1e-9));
    });

    test('股利分析：估值日沒有收盤→改走近一年殖利率 × 最新收盤', () async {
      stubPositions([
        createPosition(id: 1, symbol: '2330', quantity: 1000, avgCost: 500),
      ], close: 1200);
      stubDividendReads(
        listings: fullListings(),
        ledger: fullLedger(),
        distributions: distributions2330,
        valuations: {'2330': valuation2330(date: DateTime(2026, 9, 30))},
      );

      await container.read(portfolioProvider.notifier).loadPositions();

      final info = container
          .read(portfolioProvider)
          .dividendAnalysis!
          .stockDividends
          .single;
      expect(info.estimatedDividendPerShare, closeTo(7 / 2385 * 1200, 1e-9));
    });

    test('股利分析：官方估值的殖利率是空的→改走近一年殖利率', () async {
      stubPositions([
        createPosition(id: 1, symbol: '2330', quantity: 1000, avgCost: 500),
      ], close: 1200);
      stubDividendReads(
        listings: fullListings(),
        ledger: fullLedger(),
        distributions: distributions2330,
        valuations: {
          '2330': valuation2330(
            date: DateTime(2026, 9, 30),
            dividendYield: null,
          ),
        },
        pricesOnDate: {
          ('2330', DateTime(2026, 9, 30)): createPrice(
            symbol: '2330',
            close: 1000,
          ),
        },
      );

      await container.read(portfolioProvider.notifier).loadPositions();

      final info = container
          .read(portfolioProvider)
          .dividendAnalysis!
          .stockDividends
          .single;
      expect(info.estimatedDividendPerShare, closeTo(7 / 2385 * 1200, 1e-9));
    });

    test('🚨 股利分析：過時的官方估值（早於 30 天）不用→改走近一年殖利率', () async {
      // 上櫃估值只同步自選與候選股，持股可能停在很久以前的一筆；中間若有
      // 分割，舊的每股股利 × 現在的股數會放大好幾倍
      stubPositions([
        createPosition(id: 1, symbol: '2330', quantity: 1000, avgCost: 500),
      ], close: 1200);
      stubDividendReads(
        listings: fullListings(),
        ledger: fullLedger(),
        distributions: distributions2330,
        valuations: {'2330': valuation2330(date: DateTime(2026, 8, 1))},
        pricesOnDate: {
          ('2330', DateTime(2026, 8, 1)): createPrice(
            symbol: '2330',
            close: 1000,
          ),
        },
      );

      await container.read(portfolioProvider.notifier).loadPositions();

      final info = container
          .read(portfolioProvider)
          .dividendAnalysis!
          .stockDividends
          .single;
      expect(info.estimatedDividendPerShare, closeTo(7 / 2385 * 1200, 1e-9));
    });

    group('股利分析：估值日之後有股數調整', () {
      /// 估值日 9/30、官方 2% × 1000；回每股預估股利
      Future<double?> perShareAfter(
        String symbol,
        DateTime date, {
        String txType = 'ADJUST',
      }) async {
        stubPositions([
          createPosition(id: 1, symbol: '2330', quantity: 4000, avgCost: 125),
        ], close: 1200);
        when(() => mockDb.getAllPortfolioTransactions()).thenAnswer(
          (_) async => [
            createTestPortfolioTransaction(
              symbol: symbol,
              txType: txType,
              date: date,
              quantity: 4000,
              price: 0,
            ),
          ],
        );
        stubDividendReads(
          listings: fullListings(),
          ledger: fullLedger(),
          distributions: distributions2330,
          valuations: {'2330': valuation2330(date: DateTime(2026, 9, 30))},
          pricesOnDate: {
            ('2330', DateTime(2026, 9, 30)): createPrice(
              symbol: '2330',
              close: 1000,
            ),
          },
        );
        await container.read(portfolioProvider.notifier).loadPositions();
        return container
            .read(portfolioProvider)
            .dividendAnalysis!
            .stockDividends
            .single
            .estimatedDividendPerShare;
      }

      test('估值日早於調整日：不用（每股股利是舊股數的）→改走近一年殖利率', () async {
        expect(
          await perShareAfter('2330', DateTime(2026, 10, 1)),
          closeTo(7 / 2385 * 1200, 1e-9),
        );
      });

      test('估值日就是調整日：照用', () async {
        expect(
          await perShareAfter('2330', DateTime(2026, 9, 30)),
          closeTo(20, 1e-9),
        );
      });

      test('別檔的調整、同一檔的買進：不影響', () async {
        expect(
          await perShareAfter('2317', DateTime(2026, 10, 1)),
          closeTo(20, 1e-9),
        );
        expect(
          await perShareAfter('2330', DateTime(2026, 10, 1), txType: 'BUY'),
          closeTo(20, 1e-9),
        );
      });
    });

    test('股利分析：官方估值的新鮮度下限是 30 天（與個股頁同一個）', () async {
      // _FixedClock＝10/2 21:30，下限＝9/2 21:30：9/3 的估值用、9/2 的不用
      // （常數是 29 天時 9/3 也不用、31 天時 9/2 也會用，兩邊都會紅）
      stubPositions([
        createPosition(id: 1, symbol: '2330', quantity: 1000, avgCost: 500),
        createPosition(id: 2, symbol: '2317', quantity: 1000, avgCost: 100),
      ], close: 1200);
      stubDividendReads(
        listings: fullListings(),
        ledger: fullLedger(),
        distributions: distributions2330,
        valuations: {
          '2330': valuation2330(date: DateTime(2026, 9, 3)),
          '2317': StockValuationEntry(
            symbol: '2317',
            date: DateTime(2026, 9, 2),
            per: 12,
            pbr: 1.5,
            dividendYield: 2.0,
          ),
        },
        pricesOnDate: {
          ('2330', DateTime(2026, 9, 3)): createPrice(
            symbol: '2330',
            close: 1000,
          ),
          ('2317', DateTime(2026, 9, 2)): createPrice(
            symbol: '2317',
            close: 200,
          ),
        },
      );

      await container.read(portfolioProvider.notifier).loadPositions();

      final perShare = {
        for (final s
            in container
                .read(portfolioProvider)
                .dividendAnalysis!
                .stockDividends)
          s.symbol: s.estimatedDividendPerShare,
      };
      // 2330：官方 2% × 1000；2317：過時→近一年殖利率，近 400 天完整且沒有除息＝0
      expect(perShare['2330'], closeTo(20, 1e-9));
      expect(perShare['2317'], 0);
    });

    test('🚨 股利分析：完整度事實全空（新安裝）→走近一年殖利率的持股建置中、合計 null', () async {
      stubPositions([
        createPosition(id: 1, symbol: '0050', quantity: 1000, avgCost: 100),
      ], close: 112.8);
      stubDividendReads();

      await container.read(portfolioProvider.notifier).loadPositions();

      final state = container.read(portfolioProvider);
      expect(state.error, isNull);
      final analysis = state.dividendAnalysis!;
      expect(analysis.stockDividends.single.estimatedDividendPerShare, isNull);
      expect(analysis.totalExpectedDividend, isNull);
    });

    test('股利分析：先讀完整度事實、再讀配發列（與個股頁同一個順序）', () async {
      stubPositions([
        createPosition(id: 1, symbol: '0050', quantity: 1000, avgCost: 100),
      ], close: 112.8);
      stubDividendReads();

      await container.read(portfolioProvider.notifier).loadPositions();

      verifyInOrder([
        () => mockDb.getDividendListings(),
        () => mockDb.getDividendMonthLedgerEntries(),
        () => mockDb.getDividendUnresolved(),
        () => mockDb.getDividendMissingPriceKeys(),
        () => mockDb.getDividendDistributionsBatch(any()),
      ]);
    });

    test('股利分析：ETF 以配發表算近一年殖利率 × 最新收盤', () async {
      stubPositions([
        createPosition(id: 1, symbol: '0050', quantity: 1000, avgCost: 100),
      ], close: 112.8);
      stubDividendReads(
        listings: fullListings(),
        ledger: fullLedger(),
        distributions: {
          '0050': [
            DividendDistributionEntry(
              symbol: '0050',
              exDate: DateTime(2026, 7, 21),
              cashDividend: 0.6,
              stockSharesPerThousand: 0,
              closeBefore: 99.2,
              referencePrice: 98.6,
            ),
            DividendDistributionEntry(
              symbol: '0050',
              exDate: DateTime(2026, 1, 22),
              cashDividend: 1.0,
              stockSharesPerThousand: 0,
              closeBefore: 71.85,
              referencePrice: 70.85,
            ),
          ],
        },
      );

      await container.read(portfolioProvider.notifier).loadPositions();

      final info = container
          .read(portfolioProvider)
          .dividendAnalysis!
          .stockDividends
          .single;
      expect(
        info.estimatedDividendPerShare,
        closeTo((0.6 / 99.2 + 1.0 / 71.85) * 112.8, 1e-9),
      );
    });
  });

  test('positionTransactionsProvider 照計算順序排：同一天的股數調整在買進之前', () async {
    PortfolioTransactionEntry tx(int id, String type) =>
        createTestPortfolioTransaction(
          id: id,
          symbol: '2330',
          txType: type,
          date: DateTime(2026, 11, 2),
          createdAt: DateTime(2026, 11, 2, id),
        );
    when(
      () => mockDb.getTransactionsForSymbol('2330'),
    ).thenAnswer((_) async => [tx(1, 'BUY'), tx(2, 'ADJUST')]);

    final transactions = await container.read(
      positionTransactionsProvider('2330').future,
    );
    expect([for (final tx in transactions) tx.txType], ['ADJUST', 'BUY']);
  });
}
