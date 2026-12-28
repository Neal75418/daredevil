import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/price_repository.dart';
import 'package:daredevil/domain/services/update/historical_price_syncer.dart';
import 'package:daredevil/domain/services/update/history_coverage.dart';
import 'package:daredevil/domain/repositories/price_repository.dart';
import 'package:daredevil/presentation/widgets/api_rate_limit_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockAppDatabase extends Mock implements AppDatabase {}

class MockPriceRepository extends Mock implements PriceRepository {}

MarketDayBackfillResult _backfilled(int rows) =>
    MarketDayBackfillResult(rows: rows, basePrice: BasePriceStatus.skipped);

void main() {
  late MockAppDatabase mockDb;
  late MockPriceRepository mockPriceRepo;
  late HistoricalPriceSyncer syncer;

  final testDate = DateTime(2025, 1, 15);

  /// 建立 N 天的價格資料
  List<DailyPriceEntry> createPrices(
    String symbol,
    int days, {
    DateTime? firstDate,
  }) {
    final start = firstDate ?? testDate.subtract(Duration(days: days));
    return List.generate(
      days,
      (i) => DailyPriceEntry(
        symbol: symbol,
        date: start.add(Duration(days: i)),
        close: 100.0,
      ),
    );
  }

  /// 設定 DB 的 getSymbolsWithSufficientData 回傳值
  void setupSufficientDataSymbols(List<String> symbols) {
    when(
      () => mockDb.getSymbolsWithSufficientData(
        minDays: any(named: 'minDays'),
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) async => symbols);
  }

  /// 設定 DB 的價格覆蓋回傳值（fixtures 仍以 entry list 描述，
  /// 於此導出 PriceCoverage——與 DAO aggregate 同語意，讓既有測試
  /// 全數成為 aggregate 重構的等價證明）
  void setupPriceHistoryBatch(Map<String, List<DailyPriceEntry>> batch) {
    final coverage = <String, PriceCoverage>{};
    for (final entry in batch.entries) {
      final prices = entry.value;
      if (prices.isEmpty) continue;
      var first = prices.first.date;
      var last = prices.first.date;
      final months = <(int, int), int>{};
      for (final p in prices) {
        if (p.date.isBefore(first)) first = p.date;
        if (p.date.isAfter(last)) last = p.date;
        final key = (p.date.year, p.date.month);
        months[key] = (months[key] ?? 0) + 1;
      }
      coverage[entry.key] = PriceCoverage(
        count: prices.length,
        firstDate: first,
        lastDate: last,
        daysByMonth: months,
      );
    }
    when(
      () => mockDb.getPriceCoverageBatch(
        any(),
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) async => coverage);
  }

  /// 設定 PriceRepo 的 syncStockPrices 成功回傳
  void setupSyncSuccess(String symbol, {int count = 10}) {
    when(
      () => mockPriceRepo.syncStockPrices(
        symbol,
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) async => count);
  }

  /// 設定 PriceRepo 的 syncStockPrices 拋出錯誤
  void setupSyncFailure(String symbol) {
    when(
      () => mockPriceRepo.syncStockPrices(
        symbol,
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenThrow(Exception('API Error'));
  }

  setUpAll(() {
    registerFallbackValue(DateTime(2020));
    registerFallbackValue(<String>{});
  });

  setUp(() {
    mockDb = MockAppDatabase();
    mockPriceRepo = MockPriceRepository();
    syncer = HistoricalPriceSyncer(
      database: mockDb,
      priceRepository: mockPriceRepo,
    );
    // 市場日快照回補（phase 0）的良性預設：股票主檔為空 → phase 0
    // 直接跳過（fresh DB 防護），既有 per-symbol 測試行為不變。
    when(() => mockDb.getStocksByMarket(any())).thenAnswer((_) async => []);
    // 市場查詢預設回空：主檔查不到的照上市處理
    when(
      () => mockDb.getMarketsForSymbolsBatch(any()),
    ).thenAnswer((_) async => <String, String>{});
    // 回補退避的良性預設:無標記、寫入不做事
    when(() => mockDb.getSetting(any())).thenAnswer((_) async => null);
    when(() => mockDb.setSetting(any(), any())).thenAnswer((_) async {});
  });

  group('HistoricalPriceSyncer', () {
    group('syncHistoricalPrices', () {
      test('returns zero when all symbols have sufficient data', () async {
        setupSufficientDataSymbols([]);
        setupPriceHistoryBatch({
          '2330': createPrices('2330', 260),
          '2317': createPrices('2317', 260),
        });

        final result = await syncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: ['2330', '2317'],
          popularStocks: [],
          marketCandidates: [],
        );

        expect(result.syncedCount, 0);
        expect(result.symbolsProcessed, 0);
        verifyNever(
          () => mockPriceRepo.syncStockPrices(
            any(),
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        );
      });

      test('syncs symbols with zero price data', () async {
        setupSufficientDataSymbols([]);
        setupPriceHistoryBatch({'2330': []});
        setupSyncSuccess('2330', count: 250);

        final result = await syncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: ['2330'],
          popularStocks: [],
          marketCandidates: [],
        );

        expect(result.syncedCount, 250);
        expect(result.symbolsProcessed, 1);
        expect(result.hasErrors, isFalse);
      });

      test(
        'skips non-priority symbols with near-complete data (>= 180 days)',
        () async {
          // firstDate > 365 days ago ensures _hasEnoughDataForAge won't skip
          final oldFirstDate = testDate.subtract(const Duration(days: 400));

          setupSufficientDataSymbols([]);
          setupPriceHistoryBatch({
            'A330': createPrices('A330', 200), // >= 180, should skip
            'A317': createPrices(
              'A317',
              50,
              firstDate: oldFirstDate,
            ), // < 180, needs sync
          });
          setupSyncSuccess('A317', count: 200);

          // 注意：兩檔都 NOT in watchlist/popular → 走 lenient 路徑
          final result = await syncer.syncHistoricalPrices(
            date: testDate,
            watchlistSymbols: [],
            popularStocks: [],
            marketCandidates: ['A330', 'A317'],
          );

          expect(result.syncedCount, 200);
          expect(result.symbolsProcessed, 1);

          // A330 should not be synced (non-priority, >= 180 → lenient skip)
          verifyNever(
            () => mockPriceRepo.syncStockPrices(
              'A330',
              startDate: any(named: 'startDate'),
              endDate: any(named: 'endDate'),
            ),
          );
        },
      );

      // 2026-06 production regression：watchlist/popular 股卡在 200-240 天
      // 區間時，被 nearThreshold (180) 與 _hasEnoughDataForAge 兩個 lenient
      // 早退濾掉，永遠補不到 250 → 52w high/low rule 永久無法觸發。
      // 修正後 priority 股只認嚴格 250 天門檻，會持續 top-up 到 250。
      test(
        'priority stock (watchlist) with 221/250 days is NOT skipped — keeps topping up to 250',
        () async {
          // 模擬 production：2330 在 watchlist，cache 有 221 天，
          // firstDate 約 250 天前（成熟股，age ratio check 會說「夠了」）。
          final oldFirstDate = testDate.subtract(const Duration(days: 250));

          setupSufficientDataSymbols([]);
          setupPriceHistoryBatch({
            '2330': createPrices('2330', 221, firstDate: oldFirstDate),
          });
          setupSyncSuccess('2330', count: 30);

          final result = await syncer.syncHistoricalPrices(
            date: testDate,
            watchlistSymbols: ['2330'],
            popularStocks: [],
            marketCandidates: [],
          );

          // priority 股應該被同步（追到 250）
          expect(result.symbolsProcessed, 1);
          verify(
            () => mockPriceRepo.syncStockPrices(
              '2330',
              startDate: any(named: 'startDate'),
              endDate: any(named: 'endDate'),
            ),
          ).called(1);
        },
      );

      test(
        'priority stock (popular) overrides _hasEnoughDataForAge ratio skip',
        () async {
          // 2454 in popular，cache 200/250 days，age ratio check 認為夠
          // (200/250 ≈ 80% > 50% threshold)。修正前會被 ratio 跳過。
          final oldFirstDate = testDate.subtract(const Duration(days: 250));

          setupSufficientDataSymbols([]);
          setupPriceHistoryBatch({
            '2454': createPrices('2454', 200, firstDate: oldFirstDate),
          });
          setupSyncSuccess('2454', count: 50);

          final result = await syncer.syncHistoricalPrices(
            date: testDate,
            watchlistSymbols: [],
            popularStocks: ['2454'],
            marketCandidates: [],
          );

          expect(result.symbolsProcessed, 1);
          verify(
            () => mockPriceRepo.syncStockPrices(
              '2454',
              startDate: any(named: 'startDate'),
              endDate: any(named: 'endDate'),
            ),
          ).called(1);
        },
      );

      test(
        'priority stock with >= 250 days IS skipped (truly complete)',
        () async {
          // sanity：priority 股若已達 250 仍應跳過，不應無限制呼叫 API
          setupSufficientDataSymbols([]);
          setupPriceHistoryBatch({'2330': createPrices('2330', 260)});

          final result = await syncer.syncHistoricalPrices(
            date: testDate,
            watchlistSymbols: ['2330'],
            popularStocks: [],
            marketCandidates: [],
          );

          expect(result.symbolsProcessed, 0);
          verifyNever(
            () => mockPriceRepo.syncStockPrices(
              '2330',
              startDate: any(named: 'startDate'),
              endDate: any(named: 'endDate'),
            ),
          );
        },
      );

      test('handles partial failures gracefully', () async {
        setupSufficientDataSymbols([]);
        setupPriceHistoryBatch({'2330': [], '2317': []});
        setupSyncSuccess('2330', count: 250);
        setupSyncFailure('2317');

        final result = await syncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: ['2330', '2317'],
          popularStocks: [],
          marketCandidates: [],
        );

        expect(result.syncedCount, 250);
        expect(result.symbolsProcessed, 1);
        expect(result.hasErrors, isTrue);
        expect(result.failedSymbols, contains('2317'));
      });

      test('deduplicates symbols from multiple sources', () async {
        final oldFirstDate = testDate.subtract(const Duration(days: 400));

        setupSufficientDataSymbols(['2330']);
        setupPriceHistoryBatch({
          '2330': createPrices(
            '2330',
            50,
            firstDate: oldFirstDate,
          ), // needs sync
          '2317': createPrices('2317', 260), // sufficient
        });
        setupSyncSuccess('2330', count: 200);

        final result = await syncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: ['2330'],
          popularStocks: ['2330', '2317'],
          marketCandidates: ['2330'],
        );

        // 2330 should only be synced once
        expect(result.symbolsProcessed, 1);
        verify(
          () => mockPriceRepo.syncStockPrices(
            '2330',
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).called(1);
      });

      test('calls onProgress callback', () async {
        setupSufficientDataSymbols([]);
        setupPriceHistoryBatch({'2330': []});
        setupSyncSuccess('2330', count: 10);

        final progressMessages = <String>[];

        await syncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: ['2330'],
          popularStocks: [],
          marketCandidates: [],
          onProgress: progressMessages.add,
        );

        expect(progressMessages, isNotEmpty);
        expect(progressMessages.any((m) => m.contains('歷史資料')), isTrue);
      });
    });

    group('fresh database scenario', () {
      test('syncs popular stocks with only 1 day of data (fresh DB)', () async {
        // Fresh DB: 每檔股票只有今天 1 天資料
        // _hasEnoughDataForAge 會誤判為「剛上市」，但新增的 swingWindow guard 應觸發同步
        setupSufficientDataSymbols([]);
        setupPriceHistoryBatch({
          '2330': createPrices('2330', 1, firstDate: testDate),
          '2317': createPrices('2317', 1, firstDate: testDate),
        });
        setupSyncSuccess('2330', count: 250);
        setupSyncSuccess('2317', count: 250);

        final result = await syncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: [],
          popularStocks: ['2330', '2317'],
          marketCandidates: [],
        );

        expect(result.syncedCount, 500);
        expect(result.symbolsProcessed, 2);
        verify(
          () => mockPriceRepo.syncStockPrices(
            '2330',
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).called(1);
        verify(
          () => mockPriceRepo.syncStockPrices(
            '2317',
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).called(1);
      });
    });

    group('_hasEnoughDataForAge', () {
      test('skips new stock with proportional data', () async {
        // Stock listed 100 days ago with 50 days of data
        // Expected: ~71 trading days, threshold: ~35 days
        // 50 >= 35, should skip
        final firstDate = testDate.subtract(const Duration(days: 100));

        setupSufficientDataSymbols([]);
        setupPriceHistoryBatch({
          '6547': createPrices('6547', 50, firstDate: firstDate),
        });

        final result = await syncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: ['6547'],
          popularStocks: [],
          marketCandidates: [],
        );

        expect(result.syncedCount, 0);
        expect(result.symbolsProcessed, 0);
      });

      test('syncs new stock with insufficient proportional data', () async {
        // Stock listed 100 days ago with only 10 days of data
        // Expected: ~71 trading days, threshold: ~35 days
        // 10 < 35, should sync
        final firstDate = testDate.subtract(const Duration(days: 100));

        setupSufficientDataSymbols([]);
        setupPriceHistoryBatch({
          '6547': createPrices('6547', 10, firstDate: firstDate),
        });
        setupSyncSuccess('6547', count: 60);

        final result = await syncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: ['6547'],
          popularStocks: [],
          marketCandidates: [],
        );

        expect(result.syncedCount, 60);
        expect(result.symbolsProcessed, 1);
      });
    });

    group('_prioritizeSymbols', () {
      test('prioritizes watchlist over popular over others', () async {
        // Create 205 symbols that all need data
        // All have 0 data → avgMonthsPerSymbol ≈ 14
        // Dynamic maxSyncCount = ceil(300/14) = 22
        final allSymbols = List.generate(
          205,
          (i) => 'S${i.toString().padLeft(3, '0')}',
        );
        final watchlistSymbols = [
          'S200',
          'S201',
          'S202',
        ]; // last 3 are watchlist
        final popularSymbols = ['S203', 'S204']; // and 2 popular

        setupSufficientDataSymbols([]);
        setupPriceHistoryBatch(
          Map.fromEntries(
            allSymbols.map((s) => MapEntry(s, <DailyPriceEntry>[])),
          ),
        );

        // Setup sync for all
        for (final symbol in allSymbols) {
          setupSyncSuccess(symbol, count: 1);
        }

        final result = await syncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: watchlistSymbols,
          popularStocks: popularSymbols,
          marketCandidates: allSymbols,
        );

        // 0-data symbols: dynamic maxSyncCount = ceil(300/14) = 22
        // 5 priority (3 watchlist + 2 popular) + 17 others = 22
        expect(result.symbolsProcessed, 22);
        expect(result.totalSymbolsNeeded, 205);

        // Watchlist symbols should always be synced
        for (final symbol in watchlistSymbols) {
          verify(
            () => mockPriceRepo.syncStockPrices(
              symbol,
              startDate: any(named: 'startDate'),
              endDate: any(named: 'endDate'),
            ),
          ).called(1);
        }

        // Popular symbols should also be synced
        for (final symbol in popularSymbols) {
          verify(
            () => mockPriceRepo.syncStockPrices(
              symbol,
              startDate: any(named: 'startDate'),
              endDate: any(named: 'endDate'),
            ),
          ).called(1);
        }
      });
    });

    // 2026-06 production regression：早期 _estimateAvgMonthsNeeded 對所有
    // 非零 symbol 一律假設 4 月，但 PriceRepository 實際走整個視窗的月份
    // 迴圈，partial-data symbol 若資料分佈零散會打很多 API。低估 budget
    // 讓 maxSyncCount 估高，跑到一半被 TWSE 限流（300 預算實打 1125 次）。
    //
    // 修正後 estimator 鏡像 price_repository 的「< minTradingDaysPerMonth
    // 月份算缺」邏輯，每 symbol 真實計算缺月。
    group('_estimateAvgMonthsNeeded fragmentation regression', () {
      test(
        'fragmented partial data caps syncCount to match real API budget',
        () async {
          // 200 檔每檔在 3 個非連續月各放 3 天 = 9 天總量 + 9 個月缺資料。
          //
          // 視窗 = testDate - historyRequiredDays = 約 400 曆天 (~14 個月)。
          // 9 天遠 < nearThreshold(180) → _findSymbolsNeedingData 不會早退。
          // firstTradeDate 在約 12 個月前 → _hasEnoughDataForAge 期望 ~85 天
          // (300×0.71×0.5)，9 天遠不足 → 進佇列。
          //
          // OLD estimator: 200 檔 × 4 月 = 800 → maxSyncCount = ceil(300/4) = 75
          //   會嘗試同步 75 檔，但真實 calls = 75 × 9 月 ≈ 675 → 超 budget 2.25 倍
          // NEW estimator: 200 檔 × 9 月 = 1800 → maxSyncCount = ceil(300/9) = 34
          //   只同步 ~34 檔，真實 calls ≈ 306 ≈ budget，不超

          final allSymbols = List.generate(
            200,
            (i) => 'F${i.toString().padLeft(3, '0')}',
          );

          // 每 symbol 在 3 個非連續月各放 3 天，oldest-first 排序（DAO 行為）
          List<DailyPriceEntry> fragmentedPrices(String symbol) {
            final out = <DailyPriceEntry>[];
            // 反向：先放最早 → 最新（符合 DAO `OrderingTerm.asc(date)`）
            for (final monthOffset in [10, 6, 2]) {
              // testDate.month - 10 = -9 → Dart 自動 normalize 到前一年
              final monthStart = DateTime(
                testDate.year,
                testDate.month - monthOffset,
                5,
              );
              for (var i = 0; i < 3; i++) {
                out.add(
                  DailyPriceEntry(
                    symbol: symbol,
                    date: monthStart.add(Duration(days: i)),
                    close: 100.0,
                  ),
                );
              }
            }
            return out;
          }

          setupSufficientDataSymbols([]);
          setupPriceHistoryBatch({
            for (final s in allSymbols) s: fragmentedPrices(s),
          });
          for (final s in allSymbols) {
            setupSyncSuccess(s, count: 1);
          }

          final result = await syncer.syncHistoricalPrices(
            date: testDate,
            watchlistSymbols: [],
            popularStocks: [],
            marketCandidates: allSymbols,
          );

          expect(result.totalSymbolsNeeded, 200);

          // 核心斷言：修正後 maxSyncCount 應反映真實 API 成本（~9 月/檔）
          // 預期 symbolsProcessed ~34（300/9 budget），絕不應 ≥ 75（OLD bug 值）。
          // 用寬容區間避免月份邊界數字計算與測試環境差異產生 noise。
          expect(
            result.symbolsProcessed,
            lessThanOrEqualTo(45),
            reason:
                'maxSyncCount should cap to real API budget (~34), '
                'NOT old over-optimistic 75 from constant-4 partialMonths',
          );
          expect(
            result.symbolsProcessed,
            greaterThanOrEqualTo(20),
            reason:
                'cap should not be absurdly low — '
                'budget 300 / max(15) ≥ 20',
          );
        },
      );

      test(
        'zero-data symbol estimates full window (≈14 months) — not constant fallback',
        () async {
          // Fresh DB 場景對照組：完全沒資料的 symbol 應該估算成整個視窗
          // (~14 個月)，而不是被誤判成「partial」(舊 constant 4)。
          // 這個 case 在修法前後行為應一致，作為 sanity check。
          final allSymbols = List.generate(
            100,
            (i) => 'Z${i.toString().padLeft(3, '0')}',
          );
          setupSufficientDataSymbols([]);
          setupPriceHistoryBatch({for (final s in allSymbols) s: []});
          for (final s in allSymbols) {
            setupSyncSuccess(s, count: 1);
          }

          final result = await syncer.syncHistoricalPrices(
            date: testDate,
            watchlistSymbols: [],
            popularStocks: [],
            marketCandidates: allSymbols,
          );

          // 100 檔 × ~14 月 → maxSyncCount = ceil(300/14) = 22。
          // 寬容區間：22 ± 2 涵蓋 9 / 10 月視窗的邊界。
          expect(result.totalSymbolsNeeded, 100);
          expect(
            result.symbolsProcessed,
            inInclusiveRange(18, 28),
            reason:
                'fresh DB: 100 stocks × ~14 months = ~1400 calls, '
                'budget 300 → maxSyncCount around 21-22',
          );
        },
      );
    });

    group('市場日快照回補（phase 0）', () {
      // testDate = 2025-01-15（週三）。窗內鄰近交易日：
      // 1/14（二）、1/13（一）、1/10（五）；1/11-12 為週末。
      final tue = DateTime(2025, 1, 14);
      final mon = DateTime(2025, 1, 13);

      StockMasterEntry stockEntry(String symbol, String market) =>
          StockMasterEntry(
            symbol: symbol,
            name: symbol,
            market: market,
            isActive: true,
            updatedAt: testDate,
          );

      List<StockMasterEntry> twseStocks(int n) =>
          List.generate(n, (i) => stockEntry('11$i', 'TWSE'));
      List<StockMasterEntry> tpexStocks(int n) =>
          List.generate(n, (i) => stockEntry('33$i', 'TPEx'));

      /// 測試用 syncer：市場日回補呼叫間不延遲（避免測試等待真實時間）
      late HistoricalPriceSyncer fastSyncer;

      /// phase 1（per-symbol）快速通過：無任何需求
      void setupEmptyPerSymbolPhase() {
        setupSufficientDataSymbols([]);
        setupPriceHistoryBatch({});
      }

      /// count 回應器：預設每日皆完整，[missingTwseDays]／[missingTpexDays]
      /// 內的日子缺漏
      ///
      /// 以 grouped 語意 stub（market → ymd → count）：缺漏日**不出現**在
      /// Map 中（真實 GROUP BY 只會產生 COUNT>=1 的組），scanner 以 ?? 0
      /// 處理缺鍵。
      void setupDayCounts({
        Set<DateTime> missingTwseDays = const {},
        Set<DateTime> missingTpexDays = const {},
        int twseComplete = 10,
        int tpexComplete = 8,
      }) {
        when(
          () => mockDb.getPriceCountsByDayAndMarket(
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).thenAnswer((inv) async {
          final start = inv.namedArguments[#startDate] as DateTime;
          final end = inv.namedArguments[#endDate] as DateTime;
          final twse = <String, int>{};
          final tpex = <String, int>{};
          for (
            var d = DateTime(start.year, start.month, start.day);
            !d.isAfter(end);
            d = d.add(const Duration(days: 1))
          ) {
            final key = DateContext.formatYmd(d);
            if (!missingTwseDays.contains(d)) twse[key] = twseComplete;
            if (!missingTpexDays.contains(d)) tpex[key] = tpexComplete;
          }
          return {'TWSE': twse, 'TPEx': tpex};
        });
      }

      void setupTwseBackfill(int rowsPerDay) {
        when(
          () => mockPriceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        ).thenAnswer((_) async => _backfilled(rowsPerDay));
      }

      setUp(() {
        fastSyncer = HistoricalPriceSyncer(
          database: mockDb,
          priceRepository: mockPriceRepo,
          marketDayCallDelay: Duration.zero,
        );
        when(
          () => mockDb.getStocksByMarket('TWSE'),
        ).thenAnswer((_) async => twseStocks(10));
        when(
          () => mockDb.getStocksByMarket('TPEx'),
        ).thenAnswer((_) async => tpexStocks(8));
        setupEmptyPerSymbolPhase();
      });

      test('缺漏市場日觸發整市場回補（新→舊、只補缺的市場）', () async {
        setupDayCounts(missingTwseDays: {tue, mon});
        setupTwseBackfill(800);

        final result = await fastSyncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: [],
          popularStocks: [],
          marketCandidates: [],
        );

        final captured = verify(
          () => mockPriceRepo.backfillTwsePricesByDate(
            date: captureAny(named: 'date'),
            targetSymbols: captureAny(named: 'targetSymbols'),
          ),
        ).captured;
        // 兩次呼叫、新→舊
        expect(captured[0], tue);
        expect(captured[2], mon);
        // targetSymbols = 該市場全部股票
        expect(captured[1], twseStocks(10).map((s) => s.symbol).toSet());
        // TPEx 每日完整 → 不呼叫
        verifyNever(
          () => mockPriceRepo.backfillTpexPricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        );
        // 週末不列入缺漏檢查——上方 captured 斷言已證明只回補 tue/mon
        // （grouped 掃描下不再有 per-day 查詢可供 verifyNever）
        // 回補列數進 result（含 phase 1 early-return 路徑）
        expect(result.marketDayRows, 1600);
      });

      test('單次更新的回補呼叫數受上限保護、且由最近日開始', () async {
        setupDayCounts(
          missingTwseDays: {
            // 窗內全部日子都缺（用寬鬆 750 天涵蓋整個 lookback 窗）
            for (var i = 1; i <= 750; i++) testDate.subtract(Duration(days: i)),
          },
        );
        setupTwseBackfill(5);

        await fastSyncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: [],
          popularStocks: [],
          marketCandidates: [],
        );

        final captured = verify(
          () => mockPriceRepo.backfillTwsePricesByDate(
            date: captureAny(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        ).captured;
        expect(
          captured.length,
          ApiConfig.historicalMarketDayMaxCallsPerRun,
          reason: '上限保護：單次更新最多補 N 個市場日',
        );
        expect(captured.first, tue, reason: '最近的缺漏交易日優先');
      });

      test('上櫃已經齊、上市每天都回空 → 三天就停，且 phase 1 照常執行', () async {
        setupDayCounts(
          missingTwseDays: {
            for (var i = 1; i <= 750; i++) testDate.subtract(Duration(days: i)),
          },
        );
        setupTwseBackfill(0);

        final result = await fastSyncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: [],
          popularStocks: [],
          marketCandidates: [],
        );

        verify(
          () => mockPriceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        ).called(ApiConfig.historicalMarketDayMaxConsecutiveZeroDays);
        expect(result.marketDayRows, 0);
        expect(
          result.marketDayError,
          isA<ParseException>().having(
            (e) => e.message,
            'message',
            contains('上市'),
          ),
        );
        // phase 1 未被 phase 0 中止
        verify(
          () => mockDb.getSymbolsWithSufficientData(
            minDays: any(named: 'minDays'),
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).called(1);
      });

      /// 照 [fetch] 回列數（null＝拋 DatabaseException），記下每次呼叫的日子
      Map<String, List<DateTime>> recordBackfills(
        int? Function(String market, DateTime day) fetch,
      ) {
        final called = <String, List<DateTime>>{'TWSE': [], 'TPEx': []};
        Future<MarketDayBackfillResult> run(
          String market,
          Invocation inv,
        ) async {
          final day = inv.namedArguments[#date] as DateTime;
          called[market]!.add(day);
          final rows = fetch(market, day);
          if (rows == null) throw const DatabaseException('單日失敗');
          return _backfilled(rows);
        }

        when(
          () => mockPriceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        ).thenAnswer((inv) => run('TWSE', inv));
        when(
          () => mockPriceRepo.backfillTpexPricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        ).thenAnswer((inv) => run('TPEx', inv));
        return called;
      }

      Future<HistoricalPriceSyncResult> run() =>
          fastSyncer.syncHistoricalPrices(
            date: testDate,
            watchlistSymbols: [],
            popularStocks: [],
            marketCandidates: [],
          );

      /// testDate 前 [n] 個日曆天
      Set<DateTime> daysBefore(int n) => {
        for (var i = 1; i <= n; i++) DateTime(2025, 1, 15 - i),
      };

      // 上市與上櫃是兩個不同的主機，一邊被擋或連不上不代表另一邊也不行
      for (final (error, label) in const [
        (RateLimitException('r'), '限流'),
        (NetworkException('n'), '連不上'),
      ]) {
        test('上市$label → 只停上市、上櫃照補，phase 1 照常執行', () async {
          setupDayCounts(
            missingTwseDays: {tue, mon},
            missingTpexDays: {tue, mon},
          );
          final called = recordBackfills(
            (market, _) => market == 'TWSE' ? throw error : 10,
          );

          final result = await run();

          expect(called['TWSE'], [tue]);
          expect(called['TPEx'], [tue, mon]);
          expect(result.marketDayRows, 20);
          expect(result.marketDayError.runtimeType, error.runtimeType);
          final message = (result.marketDayError! as AppException).message;
          expect(message, allOf(contains('上市'), contains(label)));
          expect(message, isNot(contains('上櫃')));
          expect(isRateLimitError(message), error is RateLimitException);
          // 不混進逐檔那段的限流：那會讓呼叫端中止整輪
          expect(result.rateLimited, isFalse);
          verify(
            () => mockDb.getSymbolsWithSufficientData(
              minDays: any(named: 'minDays'),
              startDate: any(named: 'startDate'),
              endDate: any(named: 'endDate'),
            ),
          ).called(1);
        });

        test('兩個市場都$label → 各問一次就停', () async {
          setupDayCounts(
            missingTwseDays: daysBefore(20),
            missingTpexDays: daysBefore(20),
          );
          final called = recordBackfills((_, _) => throw error);

          final result = await run();

          expect(called['TWSE'], [tue]);
          expect(called['TPEx'], [tue]);
          expect(
            (result.marketDayError! as AppException).message,
            allOf(contains('上市'), contains('上櫃')),
          );
        });
      }

      test('兩個市場停的原因不同 → 都寫進訊息，有限流就算限流、其次連不上', () async {
        setupDayCounts(
          missingTwseDays: daysBefore(20),
          missingTpexDays: daysBefore(20),
        );

        recordBackfills(
          (market, _) => throw market == 'TWSE'
              ? const NetworkException('n')
              : const RateLimitException('r'),
        );
        expect(
          (await run()).marketDayError,
          isA<RateLimitException>().having(
            (e) => e.message,
            'message',
            allOf(contains('上市連不上'), contains('上櫃被限流')),
          ),
        );

        recordBackfills(
          (market, _) =>
              market == 'TWSE' ? null : throw const NetworkException('n'),
        );
        expect(
          (await run()).marketDayError,
          isA<NetworkException>().having(
            (e) => e.message,
            'message',
            allOf(contains('上市連續 3 天'), contains('上櫃連不上')),
          ),
        );
      });

      test('上櫃每天都回空、上市正常 → 只停上櫃，並帶出原因', () async {
        setupDayCounts(
          missingTwseDays: daysBefore(20),
          missingTpexDays: daysBefore(20),
        );
        final called = recordBackfills(
          (market, _) => market == 'TWSE' ? 10 : 0,
        );

        final result = await run();

        expect(
          called['TPEx'],
          hasLength(ApiConfig.historicalMarketDayMaxConsecutiveZeroDays),
        );
        expect(
          called['TWSE'],
          daysBefore(20).where(TaiwanCalendar.isTradingDay),
          reason: '上市要補到完',
        );
        final message = (result.marketDayError! as ParseException).message;
        expect(message, contains('上櫃'));
        expect(message, isNot(contains('上市')));
        expect(isRateLimitError(message), isFalse);
      });

      test('上櫃已經齊、上市每天都拋錯 → 三天就停，並帶出原因', () async {
        setupDayCounts(missingTwseDays: daysBefore(20));
        final called = recordBackfills((_, _) => null);

        final result = await run();

        expect(
          called['TWSE'],
          hasLength(ApiConfig.historicalMarketDayMaxConsecutiveZeroDays),
        );
        expect(
          result.marketDayError,
          isA<ParseException>().having(
            (e) => e.message,
            'message',
            contains('上市'),
          ),
        );
      });

      test('上櫃空兩天、有一天補到、又空兩天 → 沒有連續三天，不停', () async {
        setupDayCounts(
          missingTwseDays: daysBefore(7),
          missingTpexDays: daysBefore(7),
        );
        final called = recordBackfills(
          (market, day) => market == 'TPEx' && day.day != 10 ? 0 : 10,
        );

        final result = await run();

        // 1/14、1/13、1/10、1/9、1/8
        expect(called['TPEx'], hasLength(5));
        expect(result.marketDayError, isNull);
      });

      test('上櫃停掉之後上市被限流 → 帶出的是限流', () async {
        setupDayCounts(
          missingTwseDays: daysBefore(20),
          missingTpexDays: daysBefore(20),
        );
        var twseCalls = 0;
        final called = recordBackfills((market, _) {
          if (market == 'TPEx') return 0;
          if (++twseCalls > 4) throw const RateLimitException('限流');
          return 10;
        });

        final result = await run();

        expect(called['TPEx'], hasLength(3));
        expect(called['TWSE'], hasLength(5));
        expect(
          result.marketDayError,
          isA<RateLimitException>().having(
            (e) => e.message,
            'message',
            allOf(contains('上市'), contains('上櫃')),
          ),
        );
      });

      group('上市已經停掉、上櫃又每天回空', () {
        int? fetch(String market, DateTime _) =>
            market == 'TWSE' ? throw const RateLimitException('r') : 0;

        test('那天只缺上櫃 → 照樣算上櫃失敗，三天就停', () async {
          setupDayCounts(
            missingTwseDays: {tue},
            missingTpexDays: daysBefore(20),
          );
          final called = recordBackfills(fetch);

          final result = await run();

          // 1/14 兩個市場都缺，看不出有沒有開盤、不算
          expect(called['TPEx'], hasLength(4));
          expect(
            (result.marketDayError! as AppException).message,
            allOf(contains('上市被限流'), contains('上櫃連續 3 天')),
          );
        });

        test('每天都缺兩個市場 → 看不出有沒有開盤，到上限才停', () async {
          setupDayCounts(
            missingTwseDays: daysBefore(60),
            missingTpexDays: daysBefore(60),
          );
          final called = recordBackfills(fetch);

          await run();

          expect(
            called['TPEx'],
            hasLength(ApiConfig.historicalMarketDayMaxClosedDays),
          );
        });
      });

      // 日曆漏標的休市日（颱風停市）兩個市場都沒有資料、每輪都會重試：不能擋住
      // 更舊的缺漏，也不能記錯（每輪都會是部分失敗）
      group('日曆漏標的休市日', () {
        final unlisted = {
          tue,
          mon,
          DateTime(2025, 1, 8),
          DateTime(2024, 12, 18),
          DateTime(2024, 11, 20),
        };

        test('都試過、不記錯', () async {
          setupDayCounts(missingTwseDays: unlisted, missingTpexDays: unlisted);
          final called = recordBackfills((_, _) => 0);

          final result = await run();

          expect(called['TWSE'], unlisted);
          expect(called['TPEx'], unlisted);
          expect(result.marketDayError, isNull);
        });

        test('全新安裝 → 一輪一輪補到只剩漏標的日子', () async {
          final counts = <String, Map<String, int>>{'TWSE': {}, 'TPEx': {}};
          when(
            () => mockDb.getPriceCountsByDayAndMarket(
              startDate: any(named: 'startDate'),
              endDate: any(named: 'endDate'),
            ),
          ).thenAnswer((_) async => counts);
          recordBackfills((market, day) {
            if (unlisted.contains(day)) return 0;
            return counts[market]![DateContext.formatYmd(day)] = 10;
          });
          List<(DateTime, String)> missing() => findMissingMarketDays(
            endDay: testDate,
            thresholds: const {'TWSE': 5, 'TPEx': 4},
            dayCounts: counts,
          );

          var runs = 0;
          while (missing().length > unlisted.length * 2 && runs < 40) {
            final before = missing().length;
            expect((await run()).marketDayError, isNull);
            expect(missing().length, lessThan(before), reason: '第 ${++runs} 輪');
          }

          expect(missing().map((m) => m.$1).toSet(), unlisted);
        });

        test('上櫃端點壞掉 → 只有上櫃算失敗，漏標的日子不算上市的', () async {
          setupDayCounts(
            // 上櫃停掉之後還有三個漏標的日子，只剩上市可以問
            missingTwseDays: {...unlisted, DateTime(2024, 12, 4)},
            missingTpexDays: daysBefore(60),
          );
          recordBackfills((_, _) => 0);

          final message =
              ((await run()).marketDayError! as ParseException).message;

          expect(message, contains('上櫃'));
          expect(message, isNot(contains('上市')));
        });

        test('兩個市場都空太多天 → 停下並記錯（兩邊的端點都壞了）', () async {
          setupDayCounts(
            missingTwseDays: daysBefore(60),
            missingTpexDays: daysBefore(60),
          );
          final called = recordBackfills((_, _) => 0);

          final result = await run();

          expect(
            called['TWSE'],
            hasLength(ApiConfig.historicalMarketDayMaxClosedDays),
          );
          // 日曆整年沒更新時也會到這裡
          expect(
            result.marketDayError,
            isA<ParseException>().having(
              (e) => e.message,
              'message',
              allOf(contains('端點'), contains('交易日曆')),
            ),
          );
        });
      });

      test('剩下的次數不夠問完一天 → 那天整天留給下一輪', () async {
        setupDayCounts(
          missingTwseDays: daysBefore(60),
          missingTpexDays: daysBefore(60)..remove(tue),
        );
        final called = recordBackfills((_, _) => 10);

        await run();

        // 1/14 只缺上市，之後每天兩個
        expect(called['TWSE'], hasLength(15));
        expect(called['TPEx'], hasLength(14));
        expect(called['TWSE']!.skip(1), called['TPEx']);
      });

      group('一次抓完（syncMissingMarketDays 不照每輪上限）', () {
        test('給多少次就補多少次；逐筆回報補到第幾個、總共幾個、補的是哪一天', () async {
          setupDayCounts(
            missingTwseDays: daysBefore(60),
            missingTpexDays: daysBefore(60),
          );
          final called = recordBackfills((_, _) => 10);
          final reports = <(int, int, DateTime)>[];

          final result = await fastSyncer.syncMissingMarketDays(
            date: testDate,
            maxCalls: 1000,
            onProgress: (done, total, day) => reports.add((done, total, day)),
          );

          final total = called['TWSE']!.length + called['TPEx']!.length;
          expect(
            total,
            greaterThan(ApiConfig.historicalMarketDayMaxCallsPerRun),
          );
          expect(result.rows, total * 10);
          expect(result.error, isNull);
          expect(reports.map((r) => r.$1), [
            for (var i = 1; i <= total; i++) i,
          ]);
          expect(reports.map((r) => r.$2).toSet(), {total});
          expect(reports.first.$3, tue);
          expect(reports.last.$3, called['TWSE']!.last);
        });

        test('回報做完才送出那次請求（補行情途中會停下來評分）', () async {
          setupDayCounts(missingTwseDays: {tue}, missingTpexDays: {tue});
          final log = <String>[];
          recordBackfills((market, _) {
            log.add(market);
            return 10;
          });

          await fastSyncer.syncMissingMarketDays(
            date: testDate,
            maxCalls: 1000,
            onProgress: (done, _, _) async {
              log.add('$done 開始');
              await Future<void>.delayed(const Duration(milliseconds: 5));
              log.add('$done 做完');
            },
          );

          expect(log, ['1 開始', '1 做完', 'TWSE', '2 開始', '2 做完', 'TPEx']);
        });

        test('中途喊停 → 補完手上這一天就停，不算出錯', () async {
          setupDayCounts(
            missingTwseDays: daysBefore(60),
            missingTpexDays: daysBefore(60),
          );
          var stop = false;
          final called = recordBackfills((market, day) {
            if (day == mon) stop = true;
            return 10;
          });

          final result = await fastSyncer.syncMissingMarketDays(
            date: testDate,
            maxCalls: 1000,
            shouldStop: () => stop,
          );

          expect(called['TWSE'], [tue, mon]);
          expect(called['TPEx'], [tue, mon]);
          expect(result.rows, 40);
          expect(result.error, isNull);
        });
      });

      test('上市連不上、phase 1 有檔要補 → 兩段的結果都帶出', () async {
        setupDayCounts(missingTwseDays: {tue});
        setupPriceHistoryBatch({'2330': createPrices('2330', 5)});
        setupSyncSuccess('2330', count: 9);
        when(
          () => mockPriceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        ).thenAnswer((_) async => throw const NetworkException('斷線'));

        final result = await fastSyncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: ['2330'],
          popularStocks: [],
          marketCandidates: [],
        );

        expect(result.syncedCount, 9);
        expect(result.marketDayError, isA<NetworkException>());
      });

      test('股票主檔為空（fresh DB）→ phase 0 全跳過', () async {
        when(() => mockDb.getStocksByMarket(any())).thenAnswer((_) async => []);

        final result = await fastSyncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: [],
          popularStocks: [],
          marketCandidates: [],
        );

        verifyNever(
          () => mockDb.getPriceCountsByDayAndMarket(
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        );
        verifyNever(
          () => mockPriceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        );
        expect(result.marketDayRows, 0);
      });

      test('Phase 0：平盤價缺 → 不中止、不進 rateLimitError、列數照常累計', () async {
        setupDayCounts(missingTwseDays: {tue, mon});
        when(
          () => mockPriceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        ).thenAnswer(
          (_) async => const MarketDayBackfillResult(
            rows: 700,
            basePrice: BasePriceStatus(
              fetch: BasePriceFetch.failed,
              missing: 3,
              withheld: true,
              reason: '網路錯誤',
            ),
          ),
        );

        final result = await fastSyncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: [],
          popularStocks: [],
          marketCandidates: [],
        );

        verify(
          () => mockPriceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        ).called(2);
        expect(result.marketDayRows, 1400);
        expect(result.rateLimitError, isNull);
        expect(result.marketDayError, isNull);
      });

      test('Phase 0：平盤價限流 → 只停那個市場、不外拋、phase 1 照常', () async {
        setupDayCounts(
          missingTwseDays: {tue, mon},
          missingTpexDays: {tue, mon},
        );
        when(
          () => mockPriceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        ).thenAnswer(
          (_) async => const MarketDayBackfillResult(
            rows: 700,
            basePrice: BasePriceStatus(
              fetch: BasePriceFetch.rateLimited,
              missing: 1,
              withheld: true,
              reason: '限流',
              error: RateLimitException('r'),
            ),
          ),
        );
        when(
          () => mockPriceRepo.backfillTpexPricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        ).thenAnswer((_) async => _backfilled(10));

        final result = await fastSyncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: [],
          popularStocks: [],
          marketCandidates: [],
        );

        verify(
          () => mockPriceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        ).called(1);
        verify(
          () => mockPriceRepo.backfillTpexPricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        ).called(2);
        expect(result.marketDayRows, 720);
        expect(result.marketDayError, isA<RateLimitException>());
        verify(
          () => mockDb.getSymbolsWithSufficientData(
            minDays: any(named: 'minDays'),
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).called(1);
      });

      test('單日失敗（DatabaseException）不中斷後續日子', () async {
        setupDayCounts(missingTwseDays: {tue, mon});
        var call = 0;
        when(
          () => mockPriceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        ).thenAnswer((_) async {
          call++;
          if (call == 1) throw const DatabaseException('單日失敗');
          return _backfilled(700);
        });

        final result = await fastSyncer.syncHistoricalPrices(
          date: testDate,
          watchlistSymbols: [],
          popularStocks: [],
          marketCandidates: [],
        );

        verify(
          () => mockPriceRepo.backfillTwsePricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
          ),
        ).called(2);
        expect(result.marketDayRows, 700);
      });
    });
  });

  // 上櫃沒有逐檔的歷史來源：缺漏的日子由 phase 0 一次補整個市場。逐檔只剩
  // 上市（逐月打 TWSE）
  group('逐檔回補只做上市', () {
    test('上櫃股不查覆蓋、不同步，也不算進需要的檔數', () async {
      setupSufficientDataSymbols(['6488']);
      setupPriceHistoryBatch({});
      when(() => mockDb.getMarketsForSymbolsBatch(any())).thenAnswer(
        (_) async => {
          '2330': MarketCode.twse,
          '5347': MarketCode.tpex,
          '8069': MarketCode.tpex,
          '3105': MarketCode.tpex,
          '6488': MarketCode.tpex,
        },
      );
      setupSyncSuccess('2330');
      setupSyncSuccess('9999');

      final result = await syncer.syncHistoricalPrices(
        date: testDate,
        watchlistSymbols: ['2330', '5347'],
        popularStocks: ['8069'],
        // 9999 主檔查不到市場
        marketCandidates: ['3105', '9999'],
      );

      expect(
        verify(
          () => mockPriceRepo.syncStockPrices(
            captureAny(),
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).captured,
        ['2330', '9999'],
      );
      expect(result.totalSymbolsNeeded, 2);
      expect(
        verify(
          () => mockDb.getPriceCoverageBatch(
            captureAny(),
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).captured.first,
        ['2330', '9999'],
      );
    });

    test('市場未知時按上市（逐月）計價', () async {
      final symbols = [for (var i = 0; i < 60; i++) '9${100 + i}'];
      setupSufficientDataSymbols([]);
      setupPriceHistoryBatch({});
      // DAO 查不到這些 symbol（主檔尚未同步 / 已下市）
      when(
        () => mockDb.getMarketsForSymbolsBatch(any()),
      ).thenAnswer((_) async => <String, String>{});
      for (final sym in symbols) {
        setupSyncSuccess(sym);
      }

      await syncer.syncHistoricalPrices(
        date: testDate,
        watchlistSymbols: symbols,
        popularStocks: [],
        marketCandidates: [],
      );

      final synced = verify(
        () => mockPriceRepo.syncStockPrices(
          captureAny(),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).captured.length;

      expect(
        synced,
        lessThan(symbols.length),
        reason:
            '整個視窗（historyRequiredDays）跨約 14 個月 → '
            'maxSyncCount ≈ 300/14 ≈ 22 < 60',
      );
    });

    test('上市股按逐月計價', () async {
      final symbols = [for (var i = 0; i < 60; i++) '2${400 + i}'];
      setupSufficientDataSymbols([]);
      setupPriceHistoryBatch({});
      when(
        () => mockDb.getMarketsForSymbolsBatch(any()),
      ).thenAnswer((_) async => {for (final s in symbols) s: MarketCode.twse});
      for (final sym in symbols) {
        setupSyncSuccess(sym);
      }

      await syncer.syncHistoricalPrices(
        date: testDate,
        watchlistSymbols: symbols,
        popularStocks: [],
        marketCandidates: [],
      );

      final synced = verify(
        () => mockPriceRepo.syncStockPrices(
          captureAny(),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).captured.length;

      expect(synced, lessThan(symbols.length), reason: '60 檔應被節流');
    });
  });

  // 撞限流時，coordinator 無從得知 —— 止血旗標翻不起來
  //
  // 修正前，phase 1 的 per-symbol 迴圈捕捉 RateLimitException，設**區域變數**
  // `rateLimited` 中止迴圈，但既不 rethrow、也不放進 [HistoricalPriceSyncResult]
  // （現已由 `HistoricalPriceSyncResult.rateLimitError` 帶出）。
  //
  // 於是當時 update_service.dart 的 `_syncHistoricalData`：
  //   - `on RateLimitException` 永遠不觸發 → ctx.rateLimitedAbort 恆 false
  //   - 失敗只走 `ctx.result.errors.add(...)`（**不是 recordError**）
  //     → UpdateResult.hasRateLimitError 也恆 false
  // 兩者都是「限流被降級成一般失敗」，與 1bf5040 修掉的 ParallelWaitError
  // 是同一個 bug class 的另一處。
  //
  // **不 rethrow 是對的**：整段歷史回補不該因為配額用完就算全失敗，
  // 已抓到的資料要保留。缺的是把「為什麼中止」帶出去。
  group('限流中止必須讓 caller 分辨得出來', () {
    test('🚨 撞限流時 result 要帶出原始例外，不能只當成「N 檔失敗」', () async {
      setupSufficientDataSymbols([]);
      setupPriceHistoryBatch({'2330': createPrices('2330', 5)});
      when(
        () => mockPriceRepo.syncStockPrices(
          any(),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenThrow(const RateLimitException());

      final result = await syncer.syncHistoricalPrices(
        date: testDate,
        watchlistSymbols: ['2330'],
        popularStocks: [],
        marketCandidates: [],
      );

      expect(
        result.rateLimitError,
        isA<RateLimitException>(),
        reason:
            'coordinator 要靠這個設 rateLimitedAbort 並走 recordError；'
            '只有 failedSymbols 的話「限流」與「個股資料異常」無法分辨',
      );
      expect(result.rateLimited, isTrue);
      expect(result.failedSymbols, isNotEmpty, reason: '既有語意不變：限流中止的檔仍算失敗');
    });

    test('對照組：一般失敗不得被誤標成限流', () async {
      setupSufficientDataSymbols([]);
      setupPriceHistoryBatch({'2330': createPrices('2330', 5)});
      setupSyncFailure('2330');

      final result = await syncer.syncHistoricalPrices(
        date: testDate,
        watchlistSymbols: ['2330'],
        popularStocks: [],
        marketCandidates: [],
      );

      expect(result.failedSymbols, isNotEmpty);
      expect(
        result.rateLimited,
        isFalse,
        reason: 'DatabaseException / 格式錯誤不該讓整條更新進入止血模式',
      );
      expect(result.rateLimitError, isNull);
    });

    test('對照組：全部成功時不得誤報限流', () async {
      setupSufficientDataSymbols([]);
      setupPriceHistoryBatch({'2330': createPrices('2330', 5)});
      setupSyncSuccess('2330');

      final result = await syncer.syncHistoricalPrices(
        date: testDate,
        watchlistSymbols: ['2330'],
        popularStocks: [],
        marketCandidates: [],
      );

      expect(result.rateLimited, isFalse);
      expect(result.rateLimitError, isNull);
    });
  });

  group('回補退避(2026-08-14 假進度收斂:8291 連日重打實錄)', () {
    // 窗內密度 48.6% 永遠低於 50% 門檻,來源已無更多資料,沒有退避會每輪
    // 都被重打。設計=時間退避:成功抓取但覆蓋無成長 → 記日期,退避期內
    // 跳過,期滿重試(自癒,浪費有上界)。
    List<DailyPriceEntry> thinStock() => createPrices(
      '8291',
      139,
      firstDate: testDate.subtract(const Duration(days: 400)),
    );

    test('🚨 成功抓取但覆蓋無成長 → 寫入退避標記', () async {
      setupSufficientDataSymbols([]);
      setupPriceHistoryBatch({'8291': thinStock()});
      setupSyncSuccess('8291', count: 124); // 假進度:有寫入但全是重寫既有列

      await syncer.syncHistoricalPrices(
        date: testDate,
        watchlistSymbols: [],
        popularStocks: [],
        marketCandidates: ['8291'],
      );

      final captured = verify(
        () => mockDb.setSetting(
          DataFreshness.historicalBackfillBackoffKey,
          captureAny(),
        ),
      ).captured;
      expect(captured, isNotEmpty, reason: '無成長必須留下退避標記');
      expect(captured.last as String, contains('8291'));
    });

    test('🚨 退避期內 → 跳過不打 API', () async {
      when(
        () => mockDb.getSetting(DataFreshness.historicalBackfillBackoffKey),
      ).thenAnswer((_) async => '{"8291":"2025-01-10"}'); // 5 天前,期內
      setupSufficientDataSymbols([]);
      setupPriceHistoryBatch({'8291': thinStock()});

      await syncer.syncHistoricalPrices(
        date: testDate,
        watchlistSymbols: [],
        popularStocks: [],
        marketCandidates: ['8291'],
      );

      verifyNever(
        () => mockPriceRepo.syncStockPrices(
          '8291',
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      );
    });

    test('🚨 標記日在未來(時鐘回撥)→ 視同無標記重試,不得永久封鎖', () async {
      // date.difference(未來標記) 為負 → 永遠 < 30 → 若不防護該股被鎖到未來
      when(
        () => mockDb.getSetting(DataFreshness.historicalBackfillBackoffKey),
      ).thenAnswer((_) async => '{"8291":"2025-06-01"}'); // testDate 之後
      setupSufficientDataSymbols([]);
      setupPriceHistoryBatch({'8291': thinStock()});
      setupSyncSuccess('8291', count: 124);

      await syncer.syncHistoricalPrices(
        date: testDate,
        watchlistSymbols: [],
        popularStocks: [],
        marketCandidates: ['8291'],
      );

      verify(
        () => mockPriceRepo.syncStockPrices(
          '8291',
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).called(1);
    });

    test('寫回時 prune 已過期標記(下市股不會在表裡永久殘留)', () async {
      // 9999 的標記早已期滿且本輪不在候選內(如已下市)——過期標記與
      // 不存在行為等價,寫回時順手清掉,表大小以「近 30 天內停滯股」為界
      when(
        () => mockDb.getSetting(DataFreshness.historicalBackfillBackoffKey),
      ).thenAnswer((_) async => '{"9999":"2024-01-01"}');
      setupSufficientDataSymbols([]);
      setupPriceHistoryBatch({'8291': thinStock()});
      setupSyncSuccess('8291', count: 124);

      await syncer.syncHistoricalPrices(
        date: testDate,
        watchlistSymbols: [],
        popularStocks: [],
        marketCandidates: ['8291'],
      );

      final captured = verify(
        () => mockDb.setSetting(
          DataFreshness.historicalBackfillBackoffKey,
          captureAny(),
        ),
      ).captured;
      expect(captured.last as String, contains('8291'));
      expect(
        captured.last as String,
        isNot(contains('9999')),
        reason: '過期標記必須被 prune,否則表只增不減',
      );
    });

    test('🚨 退避表讀取失敗 → 本輪不寫回(不得把整表洗成空)', () async {
      // fail-open 回空表只該影響「跳過」判斷;若接著整表覆寫,一次讀取
      // 故障就會抹掉全部既有標記,配額洩漏全面回歸
      when(
        () => mockDb.getSetting(DataFreshness.historicalBackfillBackoffKey),
      ).thenThrow(Exception('模擬 settings 讀取故障'));
      setupSufficientDataSymbols([]);
      setupPriceHistoryBatch({'8291': thinStock()});
      setupSyncSuccess('8291', count: 124);

      final result = await syncer.syncHistoricalPrices(
        date: testDate,
        watchlistSymbols: [],
        popularStocks: [],
        marketCandidates: ['8291'],
      );

      expect(result.succeededSymbols, ['8291'], reason: '同步本體不得受退避故障影響');
      verifyNever(
        () => mockDb.setSetting(
          DataFreshness.historicalBackfillBackoffKey,
          any(),
        ),
      );
    });

    test('退避期滿 → 重試一次(來源可能有新資料)', () async {
      when(
        () => mockDb.getSetting(DataFreshness.historicalBackfillBackoffKey),
      ).thenAnswer((_) async => '{"8291":"2024-11-01"}'); // 75 天前,期滿
      setupSufficientDataSymbols([]);
      setupPriceHistoryBatch({'8291': thinStock()});
      setupSyncSuccess('8291', count: 124);

      await syncer.syncHistoricalPrices(
        date: testDate,
        watchlistSymbols: [],
        popularStocks: [],
        marketCandidates: ['8291'],
      );

      verify(
        () => mockPriceRepo.syncStockPrices(
          '8291',
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).called(1);
    });

    test('🚨 覆蓋有成長 → 清除既有標記(自癒,不會永久封鎖)', () async {
      when(
        () => mockDb.getSetting(DataFreshness.historicalBackfillBackoffKey),
      ).thenAnswer((_) async => '{"8291":"2024-11-01"}'); // 期滿重試
      setupSufficientDataSymbols([]);
      // 兩段式覆蓋:需求掃描時 139,同步後重查 150(有成長)
      var calls = 0;
      final pre = {'8291': thinStock()};
      final post = {
        '8291': createPrices(
          '8291',
          150,
          firstDate: testDate.subtract(const Duration(days: 400)),
        ),
      };
      when(
        () => mockDb.getPriceCoverageBatch(
          any(),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async {
        calls++;
        final src = calls == 1 ? pre : post;
        final out = <String, PriceCoverage>{};
        for (final e in src.entries) {
          final months = <(int, int), int>{};
          for (final p in e.value) {
            final k = (p.date.year, p.date.month);
            months[k] = (months[k] ?? 0) + 1;
          }
          out[e.key] = PriceCoverage(
            count: e.value.length,
            firstDate: e.value.first.date,
            lastDate: e.value.last.date,
            daysByMonth: months,
          );
        }
        return out;
      });
      setupSyncSuccess('8291', count: 150);

      await syncer.syncHistoricalPrices(
        date: testDate,
        watchlistSymbols: [],
        popularStocks: [],
        marketCandidates: ['8291'],
      );

      final captured = verify(
        () => mockDb.setSetting(
          DataFreshness.historicalBackfillBackoffKey,
          captureAny(),
        ),
      ).captured;
      expect(captured, isNotEmpty);
      expect(
        captured.last as String,
        isNot(contains('8291')),
        reason: '成長後標記必須清除——退避不可變成永久封鎖',
      );
    });
  });
}
