import 'dart:async';
import 'package:daredevil/core/constants/default_stocks.dart';
import 'package:daredevil/core/constants/market_dataset.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/core/constants/rule_enums.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/exceptions/error_kind.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/tdcc_client.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/data/repositories/event_repository.dart';
import 'package:daredevil/data/repositories/analysis_repository.dart';
import 'package:daredevil/data/repositories/fundamental_repository.dart';
import 'package:daredevil/data/repositories/insider_repository.dart';
import 'package:daredevil/data/repositories/institutional_repository.dart';
import 'package:daredevil/data/repositories/market_data_repository.dart';
import 'package:daredevil/data/repositories/market_day_fetch_ledger.dart';
import 'package:daredevil/data/repositories/shareholding_repository.dart';
import 'package:daredevil/data/repositories/trading_repository.dart';
import 'package:daredevil/data/repositories/warning_repository.dart';
import 'package:daredevil/data/repositories/news_repository.dart';
import 'package:daredevil/data/repositories/price_repository.dart';
import 'package:daredevil/data/repositories/stock_repository.dart';
import 'package:daredevil/domain/models/scoring_batch_data.dart';
import 'package:daredevil/domain/repositories/news_repository.dart'
    show NewsSyncResult;
import 'package:daredevil/domain/repositories/price_repository.dart'
    show BasePriceFetch, BasePriceStatus, MarketSyncResult;
import 'package:daredevil/domain/services/scoring_service.dart';
import 'package:daredevil/domain/services/update/financial_statement_syncer.dart';
import 'package:daredevil/domain/services/update/market_day_refetcher.dart';
import 'package:daredevil/domain/services/update/dividend_backfiller.dart';
import 'package:daredevil/domain/services/update/dividend_coverage.dart';
import 'package:daredevil/domain/services/update/news_mention_snapshot_service.dart';
import 'package:daredevil/domain/services/thesis/thesis_monitor_service.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/domain/services/update_service.dart';
import 'package:daredevil/domain/services/update_service_deps.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockAppDatabase extends Mock implements AppDatabase {}

class MockStockRepository extends Mock implements StockRepository {}

class MockPriceRepository extends Mock implements PriceRepository {}

class MockNewsRepository extends Mock implements NewsRepository {}

class MockAnalysisRepository extends Mock implements AnalysisRepository {}

class MockTdccClient extends Mock implements TdccClient {}

class MockTwseClient extends Mock implements TwseClient {}

class MockTpexClient extends Mock implements TpexClient {}

class MockFundamentalRepository extends Mock implements FundamentalRepository {}

class MockMarketDataRepository extends Mock implements MarketDataRepository {}

class MockFinancialStatementSyncer extends Mock
    implements FinancialStatementSyncer {}

class MockScoringService extends Mock implements ScoringService {}

class MockNewsMentionSnapshotService extends Mock
    implements NewsMentionSnapshotService {}

class MockThesisMonitorService extends Mock implements ThesisMonitorService {}

class MockTradingRepository extends Mock implements TradingRepository {}

class MockShareholdingRepository extends Mock
    implements ShareholdingRepository {}

class MockWarningRepository extends Mock implements WarningRepository {}

class MockInstitutionalRepository extends Mock
    implements InstitutionalRepository {}

class MockInsiderRepository extends Mock implements InsiderRepository {}

class MockMarketDayRefetcher extends Mock implements MarketDayRefetcher {}

class MockDividendBackfiller extends Mock implements DividendBackfiller {}

class MockEventRepository extends Mock implements EventRepository {}

DividendBackfillSummary _backfillSummary(
  DateTime now, {
  RateLimitException? rateLimitError,
  Map<String, String> marketStops = const {},
}) => DividendBackfillSummary(
  calls: 0,
  maxCalls: 0,
  completed: const [],
  failures: const [],
  marketStops: marketStops,
  rateLimitError: rateLimitError,
  stoppedAt: null,
  coverage: DividendCoverage.compute(
    now: now,
    ledger: const [],
    failures: const [],
    knownSymbols: const {},
  ),
);

class _FakeLedger extends Fake implements MarketDayFetchLedger {}

/// 估值與營收五個來源都回 0 筆
MockFundamentalRepository stubFundamentalSources(
  MockFundamentalRepository mock,
) {
  for (final source in [
    () => mock.syncAllMarketValuation(),
    () => mock.syncOtcValuation(any()),
    () => mock.syncRevenueFiles(),
    () => mock.syncAllMarketRevenue(),
    () => mock.syncOtcRevenue(),
  ]) {
    when(source).thenAnswer((_) async => 0);
  }
  return mock;
}

void main() {
  late MockAppDatabase mockDb;
  late MockStockRepository mockStockRepo;
  late MockPriceRepository mockPriceRepo;
  late MockNewsRepository mockNewsRepo;
  late MockAnalysisRepository mockAnalysisRepo;
  late MockTdccClient mockTdcc;
  late MockScoringService mockScoring;

  // 2026-07-06 為週一交易日
  final tradingDay = DateTime(2026, 7, 6);
  // 交易日曆沒有涵蓋的年份：日曆提醒一定出現，日曆逐年更新後這個日期不用改
  final calendarUncoveredNow = DateTime(2099, 12, 2, 15, 30);

  late MockMarketDayRefetcher mockRefetcher;
  late MockDividendBackfiller mockBackfiller;
  late MockEventRepository mockEvents;

  setUpAll(() {
    registerFallbackValue(DateTime(2026, 7, 6));
    registerFallbackValue(
      ScoringBatchData(
        pricesMap: const {},
        newsMap: const {},
        dividendContexts: {},
      ),
    );
    registerFallbackValue(_FakeLedger());
    registerFallbackValue(const DividendBackfillScope());
    registerFallbackValue(<DividendDistributionCompanion>[]);
    registerFallbackValue(<DividendListedPrice>[]);
    registerFallbackValue(<(String, DateTime)>{});
    registerFallbackValue(<(String, DateTime), DividendUnresolvedReason>{});
  });

  setUp(() {
    mockDb = MockAppDatabase();
    mockStockRepo = MockStockRepository();
    mockPriceRepo = MockPriceRepository();
    mockNewsRepo = MockNewsRepository();
    mockAnalysisRepo = MockAnalysisRepository();
    mockTdcc = MockTdccClient();
    mockScoring = MockScoringService();

    // --- 主流程 happy-path stubs（candidates 為空，聚焦輔助資料步驟）---
    when(() => mockDb.createUpdateRun(any(), any())).thenAnswer((_) async => 1);
    when(
      () => mockDb.updateDividendDistributionPrices(any()),
    ).thenAnswer((_) async {});
    when(
      () => mockDb.recordDividendListing(
        market: any(named: 'market'),
        from: any(named: 'from'),
        to: any(named: 'to'),
        listedThrough: any(named: 'listedThrough'),
        listedKnownKeys: any(named: 'listedKnownKeys'),
        notInMasterKeys: any(named: 'notInMasterKeys'),
        reasons: any(named: 'reasons'),
        recordedAt: any(named: 'recordedAt'),
      ),
    ).thenAnswer((_) async {});
    when(
      () =>
          mockDb.finishUpdateRun(any(), any(), message: any(named: 'message')),
    ).thenAnswer((_) async {});
    // 股票清單：空 DB → needsInit → syncStockList
    when(() => mockStockRepo.getAllStocks()).thenAnswer((_) async => []);
    when(() => mockStockRepo.syncStockList()).thenAnswer((_) async => 1000);
    // 價格：dataDate 與目標日一致 → 不觸發日期校正
    when(
      () => mockPriceRepo.syncAllPricesForDate(
        any(),
        force: any(named: 'force'),
        ledger: any(named: 'ledger'),
      ),
    ).thenAnswer(
      (_) async => MarketSyncResult(
        count: 100,
        candidates: const [],
        dataDate: tradingDay,
      ),
    );
    // 歷史資料 / 候選篩選：無符合股票
    when(
      () => mockDb.getSymbolsWithSufficientData(
        minDays: any(named: 'minDays'),
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) async => []);
    // 流動性下限：無成交值資料 → 全部 permissive 放行
    when(
      () => mockDb.getMedianTurnoverBatch(
        endDate: any(named: 'endDate'),
        windowDays: any(named: 'windowDays'),
        minDataDays: any(named: 'minDataDays'),
      ),
    ).thenAnswer((_) async => {});
    when(() => mockDb.getStocksBatch(any())).thenAnswer((_) async => {});
    when(
      () => mockPriceRepo.syncStockPrices(
        any(),
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) async => 10);
    // 新聞
    when(
      () => mockNewsRepo.syncNews(sources: any(named: 'sources')),
    ).thenAnswer((_) async => const NewsSyncResult(itemsAdded: 0, errors: []));
    when(
      () => mockNewsRepo.cleanupOldNews(
        olderThanDays: any(named: 'olderThanDays'),
      ),
    ).thenAnswer((_) async => 0);
    // BatchDataLoader 的空批次查詢
    when(
      () => mockDb.getPriceHistoryBatch(
        any(),
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) async => {});
    when(
      () => mockNewsRepo.getNewsForStocksBatch(any(), days: any(named: 'days')),
    ).thenAnswer((_) async => {});
    when(
      () =>
          mockDb.getLatestMonthlyRevenuesBatch(any(), asOf: any(named: 'asOf')),
    ).thenAnswer((_) async => {});
    when(
      () => mockDb.getLatestValuationsBatch(any(), asOf: any(named: 'asOf')),
    ).thenAnswer((_) async => {});
    when(
      () => mockDb.getRecentMonthlyRevenueBatch(
        any(),
        months: any(named: 'months'),
      ),
    ).thenAnswer((_) async => {});
    when(
      () => mockDb.getDayTradingMapForDate(any()),
    ).thenAnswer((_) async => {});
    when(
      () => mockDb.getLatestShareholdingsBatch(any(), asOf: any(named: 'asOf')),
    ).thenAnswer((_) async => {});
    when(
      () => mockDb.getShareholdingsBeforeDateBatch(
        any(),
        beforeDate: any(named: 'beforeDate'),
      ),
    ).thenAnswer((_) async => {});
    when(
      () => mockDb.getActiveWarningsMapBatch(any()),
    ).thenAnswer((_) async => {});
    when(
      () => mockDb.getMarketsForSymbolsBatch(any()),
    ).thenAnswer((_) async => <String, String>{});
    when(
      () =>
          mockDb.getLatestInsiderHoldingsBatch(any(), asOf: any(named: 'asOf')),
    ).thenAnswer((_) async => {});
    when(() => mockDb.getEPSHistoryBatch(any())).thenAnswer((_) async => {});
    when(() => mockDb.getROEHistoryBatch(any())).thenAnswer((_) async => {});
    when(
      () => mockDb.getDividendEventsBatch(
        any(),
        from: any(named: 'from'),
        to: any(named: 'to'),
      ),
    ).thenAnswer((_) async => {});
    when(() => mockDb.getDividendListings()).thenAnswer((_) async => []);
    when(
      () => mockDb.getDividendMonthLedgerEntries(),
    ).thenAnswer((_) async => []);
    when(() => mockDb.getDividendUnresolved()).thenAnswer((_) async => []);
    when(
      () => mockDb.getDividendMissingPriceKeys(),
    ).thenAnswer((_) async => {});
    when(() => mockDb.getMaxRevenueBatch(any())).thenAnswer((_) async => {});
    // 評分（空結果）；當日清除已移入 ScoringService 的寫入 transaction，
    // 此處 scoring 為 mock 故不需 stub clear
    when(
      () => mockScoring.scoreStocksInIsolate(
        candidates: any(named: 'candidates'),
        date: any(named: 'date'),
        batchData: any(named: 'batchData'),
        // 自選股零訊號仍落庫(2026-08-16)——漏了這個 matcher 會讓整個 stub
        // 不匹配、回傳 null,失敗訊息是無關的 'Null is not a subtype'
        watchlistSymbols: any(named: 'watchlistSymbols'),
      ),
    ).thenAnswer((_) async => []);
    // 完成階段：警示價格
    when(() => mockDb.getActiveAlerts()).thenAnswer((_) async => []);
    when(() => mockDb.getWatchlist()).thenAnswer((_) async => []);
    when(() => mockDb.getLatestPricesBatch(any())).thenAnswer((_) async => {});
    // TDCC 新鮮度檢查：DB 尚無資料 → 一律抓
    when(
      () => mockDb.getLatestHoldingDistributionDate(any()),
    ).thenAnswer((_) async => null);

    mockRefetcher = MockMarketDayRefetcher();
    when(
      () => mockRefetcher.refetchPending(
        today: any(named: 'today'),
        ledger: any(named: 'ledger'),
      ),
    ).thenAnswer((_) async => RefetchSummary());

    mockBackfiller = MockDividendBackfiller();
    when(
      () => mockBackfiller.backfill(
        now: any(named: 'now'),
        maxCalls: any(named: 'maxCalls'),
        scope: any(named: 'scope'),
      ),
    ).thenAnswer(
      (inv) async => _backfillSummary(inv.namedArguments[#now] as DateTime),
    );

    mockEvents = MockEventRepository();
    when(
      () => mockEvents.syncDividendEvents(),
    ).thenAnswer((_) async => (exDividend: 0, exRights: 0, total: 0));
    when(() => mockEvents.syncDisposalEndEvents()).thenAnswer((_) async => 0);
    when(
      () => mockEvents.syncShortSuspensionEvents(),
    ).thenAnswer((_) async => 0);
    when(
      () => mockEvents.syncInvestorConferenceEvents(),
    ).thenAnswer((_) async => 0);
  });

  /// 建立最小依賴的 UpdateService：
  /// 預設只提供 tdcc client（twse/tpex 為 null → 對應 syncer 不建立），
  /// 只提供 required repositories（institutional 等為 null → 對應 syncer 不建立）。
  /// 各測試可額外注入 tpex / fundamental 以啟用對應 syncer。
  UpdateService buildService({
    TwseClient? twse,
    TpexClient? tpex,
    FundamentalRepository? fundamental,
    MarketDataRepository? marketData,
    FinancialStatementSyncer? financials,
    NewsMentionSnapshotService? newsMentionSnapshot,
    TradingRepository? trading,
    ShareholdingRepository? shareholding,
    WarningRepository? warning,
    InsiderRepository? insider,
    InstitutionalRepository? institutional,
    ThesisMonitorService? thesisMonitor,
    MarketDayRefetcher? refetcher,
    AppClock? clock,
    bool realDividendBackfiller = false,
    bool realEvents = false,
  }) {
    return UpdateService(
      // 固定在非 12 月：預設用系統時鐘時，12 月起交易日曆提醒會附在
      // message 上，整份測試的結果隨執行日期改變
      clock: clock ?? _Clock(DateTime(2026, 7, 6, 15, 30)),
      database: mockDb,
      repositories: UpdateRepositories(
        stock: mockStockRepo,
        price: mockPriceRepo,
        news: mockNewsRepo,
        analysis: mockAnalysisRepo,
        fundamental: fundamental,
        marketData: marketData,
        trading: trading,
        shareholding: shareholding,
        warning: warning,
        insider: insider,
        institutional: institutional,
        event: realEvents ? null : mockEvents,
      ),
      clients: UpdateClients(tdcc: mockTdcc, twse: twse, tpex: tpex),
      services: UpdateServices(
        scoring: mockScoring,
        newsMentionSnapshot: newsMentionSnapshot,
        thesisMonitor: thesisMonitor,
        marketDayRefetcher: refetcher ?? mockRefetcher,
        dividendBackfiller: realDividendBackfiller ? null : mockBackfiller,
        financialStatements: financials,
      ),
    );
  }

  group('只重新評分（補進歷史之後）', () {
    void stubCandidates() => when(
      () => mockDb.getSymbolsWithSufficientData(
        minDays: any(named: 'minDays'),
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) async => ['2330']);

    test('用指定的資料日評分，不抓資料、不留更新紀錄', () async {
      stubCandidates();

      expect(await buildService().rescore(tradingDay), isTrue);

      final captured = verify(
        () => mockScoring.scoreStocksInIsolate(
          candidates: captureAny(named: 'candidates'),
          date: captureAny(named: 'date'),
          batchData: any(named: 'batchData'),
          watchlistSymbols: any(named: 'watchlistSymbols'),
        ),
      ).captured;
      expect(captured, [
        ['2330'],
        tradingDay,
      ]);
      verifyNever(() => mockDb.createUpdateRun(any(), any()));
      verifyZeroInteractions(mockPriceRepo);
    });

    test('有更新在跑 → 不評分，留給那一輪', () async {
      stubCandidates();
      final service = buildService();
      final update = service.runDailyUpdate(forDate: tradingDay);

      expect(await service.rescore(tradingDay), isFalse);

      await update;
      verify(
        () => mockScoring.scoreStocksInIsolate(
          candidates: any(named: 'candidates'),
          date: any(named: 'date'),
          batchData: any(named: 'batchData'),
          watchlistSymbols: any(named: 'watchlistSymbols'),
        ),
      ).called(1);
    });
  });

  // 日曆過期影響的是正在跑的更新，提醒放在每日更新的摘要（不改程式碼的
  // 期間 CI 不會跑）；不算失敗，否則 launchd 每天都回報失敗
  group('交易日曆到期提醒', () {
    test('交易日曆需要更新：摘要附提醒、不算失敗', () async {
      final result = await buildService(
        clock: _Clock(calendarUncoveredNow),
      ).runDailyUpdate(forDate: tradingDay);

      expect(result.calendarNotice, contains('${calendarUncoveredNow.year}'));
      expect(result.summary, contains('交易日曆待更新'));
      expect(result.errors.where((e) => e.contains('交易日曆')), isEmpty);
      // App 內更新紀錄與 CLI 印的都是這份 message（狀態見 runOutcome 測試）
      expect(result.message, contains('交易日曆待更新'));
      final written =
          verify(
                () => mockDb.finishUpdateRun(
                  any(),
                  any(),
                  message: captureAny(named: 'message'),
                ),
              ).captured.single
              as String?;
      expect(written, contains('交易日曆待更新'));
    });

    test('有警告又需更新日曆：摘要兩者都呈現', () {
      final result = UpdateResult(date: tradingDay)
        ..success = true
        ..stocksAnalyzed = 3
        ..calendarNotice = '交易日曆 2027 年尚未依證交所公告更新';
      result.recordError('TDCC 失敗');
      expect(result.summary, '分析 3 檔（1 項警告）；交易日曆待更新');
    });

    // 狀態只看錯誤：日曆提醒不算失敗（否則 launchd 每天回報失敗）
    group('runOutcome', () {
      test('沒有錯誤、需更新日曆：狀態仍是成功，訊息附提醒', () {
        final o = UpdateService.runOutcome(const [], calendarStale: true);
        expect(o.status, UpdateStatus.success.code);
        expect(o.message, '更新完成；交易日曆待更新');
      });

      test('沒有錯誤、日曆正常：更新完成', () {
        final o = UpdateService.runOutcome(const [], calendarStale: false);
        expect(o.status, UpdateStatus.success.code);
        expect(o.message, '更新完成');
      });

      test('有錯誤：部分成功，提醒不影響狀態', () {
        for (final stale in [false, true]) {
          final o = UpdateService.runOutcome(const [
            'TDCC 失敗',
          ], calendarStale: stale);
          expect(o.status, UpdateStatus.partial.code, reason: '$stale');
        }
      });
    });

    test('日曆涵蓋且已確認：不提醒', () async {
      final result = await buildService(
        clock: _Clock(DateTime(2026, 10, 1, 15, 30)),
      ).runDailyUpdate(forDate: tradingDay);

      expect(result.calendarNotice, isNull);
      expect(result.summary, isNot(contains('交易日曆')));
    });
  });

  group('async 錯誤衛生(2026-07-30 審查)', () {
    test('run 起手狀態是 RUNNING(孤兒 sweep 才能區分中斷 vs 部分失敗)', () async {
      final service = buildService();
      await service.runDailyUpdate(forDate: DateTime(2026, 7, 28));
      verify(
        () => mockDb.createUpdateRun(any(), UpdateStatus.running.code),
      ).called(1);
    });

    test(
      'createUpdateRun 拋錯:rethrow 給 caller 且零 unhandled(孤兒 Completer)',
      () async {
        when(
          () => mockDb.createUpdateRun(any(), any()),
        ).thenAnswer((_) async => throw StateError('disk full'));

        final unhandled = <Object>[];
        Object? thrown;
        await runZonedGuarded(() async {
          try {
            await buildService().runDailyUpdate(forDate: tradingDay);
          } catch (e) {
            thrown = e;
          }
          await Future<void>.delayed(Duration.zero);
          await Future<void>.delayed(Duration.zero);
        }, (e, st) => unhandled.add(e));

        expect(thrown, isA<StateError>());
        expect(
          unhandled,
          isEmpty,
          reason:
              '無併發等待者時 completer.future 沒有 listener,completeError '
              '會讓同一錯誤再以 unhandled async error 打進 zone(需 .ignore())',
        );
      },
    );

    test('getWatchlist 拋錯:降級續跑,不得以 ParallelWaitError 收場', () async {
      when(
        () => mockDb.getWatchlist(),
      ).thenAnswer((_) async => throw StateError('db corrupt'));

      final result = await buildService().runDailyUpdate(forDate: tradingDay);

      // 步驟 4(record .wait 分支)裡補歷史價格也讀自選,必須記錄而非裸拋;
      // 全域 stub 也會讓步驟 6(candidate_selector,順序路徑)拋錯終止 run,
      // 那是頂層 catch 的正常職責——重點是訊息要說得出原本的錯誤、不得是
      // ParallelWaitError 包裝(修復前步驟 4 會先以 ParallelWaitError 收場)
      expect(result.errors, anyElement(startsWith('歷史資料更新失敗')));
      expect(
        result.message ?? '',
        isNot(contains('ParallelWaitError')),
        reason: '裸拋穿進步驟 4 的 record .wait 會被包成不可讀的 ParallelWaitError',
      );
      expect(
        result.message ?? '',
        '更新失敗: 未預期的錯誤（StateError）',
        reason: '說得出是哪一種錯誤;原文與 stack trace 在日誌',
      );
    });
  });

  group('部分失敗的對外可見性(2026-08-15 稽核)', () {
    // 稽核發現:result.success 無條件為 true(它的語意是「主流程完成」,
    // 這點正確且被 TDCC 測試釘住),但 result.message 也無條件是「更新完成」
    // ——CLI 只印 message 與 exit code,於是 20 個 recordError 呼叫點的內容
    // 對維運完全不可見。專案有「自動更新靜默斷 13 天」的前科。
    test('🚨 有 errors 時 message 必須反映 partial,不得謊報「更新完成」', () async {
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenThrow(Exception('unexpected payload'));

      final result = await buildService().runDailyUpdate(forDate: tradingDay);

      expect(result.errors, isNotEmpty, reason: '前提:確實有記錄到錯誤');
      expect(
        result.message ?? '',
        isNot('更新完成'),
        reason: '有失敗項卻說「更新完成」= 維運看不到問題',
      );
      expect(
        result.message ?? '',
        contains('集保'),
        reason: 'message 應帶出實際失敗內容供 CLI 直接輸出',
      );
    });

    test('🚨 hasErrors 提供 CLI 判斷 exit code 的依據', () async {
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenThrow(Exception('unexpected payload'));

      final result = await buildService().runDailyUpdate(forDate: tradingDay);
      expect(result.hasErrors, isTrue);
      expect(result.success, isTrue, reason: '主流程仍完成——兩者語意不同');
    });

    test('全數成功時 message 維持「更新完成」、hasErrors 為 false', () async {
      final result = await buildService().runDailyUpdate(forDate: tradingDay);
      if (result.errors.isEmpty) {
        expect(result.message, '更新完成');
        expect(result.hasErrors, isFalse);
      }
    });
  });

  group('UpdateService 輔助資料同步失敗的可見性', () {
    test('TDCC generic 同步失敗應記錄到 result.errors（partial 警告可見）', () async {
      // TDCC client 拋出 generic exception（模擬 API 格式變更等非限流故障）
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenThrow(Exception('unexpected payload'));

      final service = buildService();
      final result = await service.runDailyUpdate(forDate: tradingDay);

      // 主流程不受輔助資料失敗影響
      expect(result.success, isTrue);
      // 失敗必須可見：TDCC 失敗應進 errors 使 status 成為 partial
      expect(
        result.errors,
        anyElement(contains('集保')),
        reason: 'TDCC generic 失敗被靜默吞掉，使用者無從得知資料 stale',
      );
      expect(result.hasWarnings, isTrue);
    });

    test('🚨 PARTIAL run 的 message 必須含錯誤細節（事後可重建故障現場）', () async {
      // 2026-07-29 審查:PARTIAL 只寫死「部分更新成功」,update_run 表事後
      // 看不出哪一步敗——7/28「誤判更新掛死」事件的直接成因之一。
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenThrow(Exception('unexpected payload'));

      final service = buildService();
      await service.runDailyUpdate(forDate: tradingDay);

      final captured =
          verify(
                () => mockDb.finishUpdateRun(
                  any(),
                  UpdateStatus.partial.code,
                  message: captureAny(named: 'message'),
                ),
              ).captured.single
              as String?;
      expect(
        captured,
        contains('集保'),
        reason: 'message 不含失敗步驟細節,故障現場無法從 update_run 重建',
      );
    });

    test('PARTIAL message 超長錯誤必須截斷至 500 字(含省略號)', () async {
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenThrow(ParseException('資料列數不對${'，' * 700}'));

      final service = buildService();
      await service.runDailyUpdate(forDate: tradingDay);

      final captured =
          verify(
                () => mockDb.finishUpdateRun(
                  any(),
                  UpdateStatus.partial.code,
                  message: captureAny(named: 'message'),
                ),
              ).captured.single
              as String?;
      expect(captured, isNotNull);
      expect(
        captured!.length,
        lessThanOrEqualTo(500),
        reason: 'update_run.message 不設限會無界成長',
      );
      expect(captured, endsWith('…'));
      expect(captured, startsWith('部分更新成功'));
    });

    test('超長錯誤又需更新交易日曆：仍在 500 字內、提醒保留在結尾', () async {
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenThrow(ParseException('資料列數不對${'，' * 700}'));

      await buildService(
        clock: _Clock(calendarUncoveredNow),
      ).runDailyUpdate(forDate: tradingDay);

      final captured =
          verify(
                () => mockDb.finishUpdateRun(
                  any(),
                  UpdateStatus.partial.code,
                  message: captureAny(named: 'message'),
                ),
              ).captured.single
              as String;
      expect(captured.length, lessThanOrEqualTo(500));
      expect(captured, contains('…'));
      expect(captured, endsWith('交易日曆待更新'));
    });

    test('半個市場價格零筆必須可見（TWSE 空、TPEx 有資料）', () async {
      // 只有上市零筆時流程照常走完 → 用半個市場的資料照常評分且無人知曉。
      when(
        () => mockPriceRepo.syncAllPricesForDate(
          any(),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer(
        (_) async => MarketSyncResult(
          count: 900,
          candidates: const [],
          dataDate: tradingDay,
          emptyMarkets: const ['TWSE'],
        ),
      );

      final service = buildService();
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(
        result.errors,
        anyElement(contains('上市')),
        reason: '缺半個市場卻回報成功，等於讓使用者用殘缺資料下單',
      );
      expect(result.hasWarnings, isTrue);
    });

    test('🚨 日期回滾時不得誤報缺市場（早盤假 partial）', () async {
      // 交易日盤前/盤中：TPEx 當日行情檔未發布 → 空；TWSE 端點自動回上一交易日
      // → dataDate 早於 targetDate、觸發回滾。此時「TPEx 今日零筆」是預期的，
      // 而回滾後那一天的資料 DB 早已完整，記 error 會讓每個交易日早盤都假 partial。
      final prevDay = tradingDay.subtract(const Duration(days: 1));
      when(
        () => mockPriceRepo.syncAllPricesForDate(
          any(),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer(
        (_) async => MarketSyncResult(
          count: 1200,
          candidates: const [],
          dataDate: prevDay,
          emptyMarkets: const ['TPEx'],
        ),
      );

      final service = buildService();
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(
        result.errors.where((e) => e.contains('上櫃')),
        isEmpty,
        reason: '日期已回滾到有完整資料的那天，不該報缺市場',
      );
    });

    test('單一市場網路錯誤必須記錯：訊息帶市場與原因，不印英文原文', () async {
      // 上櫃行情斷線時 repository 不再整個拋出（上市照寫），改把錯誤放在
      // marketErrors；呼叫端不轉發就等於斷線無聲。
      when(
        () => mockPriceRepo.syncAllPricesForDate(
          any(),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer(
        (_) async => MarketSyncResult(
          count: 1200,
          candidates: const [],
          dataDate: tradingDay,
          marketErrors: const {
            'TPEx': NetworkException('TPEX request failed after 2 retries'),
          },
        ),
      );

      final service = buildService();
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(result.errors, contains('上櫃價格取得失敗: 網路連線失敗'));
    });

    test('🚨 日期回滾時單一市場網路錯誤仍要記錯', () async {
      // 「日期回滾不報缺市場」只適用於零筆（預期的未發布），網路錯誤是真的失敗
      final prevDay = tradingDay.subtract(const Duration(days: 1));
      when(() => mockDb.updateRunDate(any(), any())).thenAnswer((_) async {});
      when(
        () => mockPriceRepo.syncAllPricesForDate(
          any(),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer(
        (_) async => MarketSyncResult(
          count: 1200,
          candidates: const [],
          dataDate: prevDay,
          marketErrors: const {
            'TPEx': NetworkException('TPEX request failed after 2 retries'),
          },
        ),
      );

      final service = buildService();
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(result.errors, contains('上櫃價格取得失敗: 網路連線失敗'));
    });

    test('兩個市場都有資料時不得誤報錯誤', () async {
      final service = buildService();
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(
        result.errors.where((e) => e.contains('價格')),
        isEmpty,
        reason: '正常路徑不得產生假警告',
      );
    });

    /// 外資持股：兩市場都安靜通過；[tpex] 給了就換掉上櫃當天的結果
    void stubShareholding(
      MockShareholdingRepository shareholding, {
      Future<int> Function()? tpex,
    }) {
      when(
        () => shareholding.syncAllMarketShareholding(
          market: any(named: 'market'),
          date: any(named: 'date'),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer(
        (inv) => inv.namedArguments[#market] == MarketCode.tpex && tpex != null
            ? tpex()
            : Future.value(0),
      );
      when(
        () => shareholding.backfillForeignShareholding(
          market: any(named: 'market'),
          asOf: any(named: 'asOf'),
          days: any(named: 'days'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async => 0);
    }

    test('籌碼來源內部收集的失敗：每一個都轉發到 result.errors', () async {
      final trading = MockTradingRepository();
      final shareholding = MockShareholdingRepository();
      stubShareholding(shareholding);
      const gone = DatabaseException('x', ApiException('資料來源的網址已失效', 404));
      when(
        () => trading.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async => throw gone);
      when(
        () => trading.syncAllDayTradingFromTpex(
          date: any(named: 'date'),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async => 0);
      when(
        () => trading.syncAllMarginTrading(
          date: any(named: 'date'),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async => throw gone);
      when(() => mockDb.countStocksByMarket(any())).thenAnswer((_) async => 0);

      final result = await buildService(
        trading: trading,
        shareholding: shareholding,
        warning: MockWarningRepository(),
        insider: MockInsiderRepository(),
      ).runDailyUpdate(forDate: tradingDay);

      expect(result.errors.where((e) => e.startsWith('籌碼資料同步失敗: ')), [
        allOf(contains('上市當沖'), contains('資料來源的網址已失效')),
        allOf(contains('融資融券'), contains('資料來源的網址已失效')),
      ]);
      expect(result.hasRateLimitError, isFalse);
    });

    group('法人資料內部收集的失敗', () {
      late MockInstitutionalRepository institutional;
      const gone = DatabaseException('x', ApiException('資料來源的網址已失效', 404));

      /// [incomplete] 個回補日缺資料；抓取一律 [error]
      Future<Iterable<String>> errorsWith({
        required int incomplete,
        Object? error = gone,
      }) async {
        institutional = MockInstitutionalRepository();
        when(
          () => institutional.ensureDataVersion(),
        ).thenAnswer((_) async => false);
        when(
          () => institutional.isDeepBackfillPending(),
        ).thenAnswer((_) async => false);
        when(
          () => institutional.isDayFinal(any()),
        ).thenAnswer((_) async => false);
        var asked = 0;
        when(
          () => institutional.isDayComplete(any()),
        ).thenAnswer((_) async => asked++ >= incomplete);
        when(
          () => institutional.syncAllMarketInstitutional(
            any(),
            force: any(named: 'force'),
            ledger: any(named: 'ledger'),
          ),
        ).thenAnswer((_) async => error == null ? 1 : throw error);
        final result = await buildService(
          institutional: institutional,
        ).runDailyUpdate(forDate: tradingDay);
        return result.errors.where((e) => e.contains('法人'));
      }

      test('一天失敗：帶原因', () async {
        expect(await errorsWith(incomplete: 0), [
          allOf(contains('資料來源的網址已失效'), isNot(contains('也失敗'))),
        ]);
      });

      test('多天失敗：合成一則，寫明還有幾天', () async {
        expect(await errorsWith(incomplete: 2), [
          allOf(contains('資料來源的網址已失效'), contains('另有 2 天也失敗')),
        ]);
      });

      test('沒有失敗：不記', () async {
        expect(await errorsWith(incomplete: 0, error: null), isEmpty);
      });
    });

    group('上櫃外資持股', () {
      late MockTradingRepository trading;
      late MockShareholdingRepository shareholding;
      late MockWarningRepository warning;
      late UpdateService service;

      /// 籌碼段第一個來源（上市當沖）的結果
      void stubTwseDayTrading(Object error) => when(
        () => trading.syncAllDayTradingFromTwse(
          date: any(named: 'date'),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async => throw error);

      setUp(() {
        trading = MockTradingRepository();
        shareholding = MockShareholdingRepository();
        warning = MockWarningRepository();
        stubTwseDayTrading(const NetworkException('斷線'));
        service = buildService(
          trading: trading,
          shareholding: shareholding,
          warning: warning,
          insider: MockInsiderRepository(),
        );
      });

      test('上市籌碼段限流：不再打上櫃外資持股', () async {
        stubTwseDayTrading(const RateLimitException());
        stubShareholding(shareholding);
        final result = await service.runDailyUpdate(forDate: tradingDay);

        expect(result.hasRateLimitError, isTrue);
        verifyNever(
          () => shareholding.syncAllMarketShareholding(
            market: any(named: 'market'),
            date: any(named: 'date'),
            force: any(named: 'force'),
            ledger: any(named: 'ledger'),
          ),
        );
      });

      test('上市籌碼段斷線：上櫃外資持股照抓', () async {
        stubShareholding(shareholding);
        final result = await service.runDailyUpdate(forDate: tradingDay);

        expect(result.errors, anyElement(contains('籌碼資料更新失敗')));
        verify(
          () => shareholding.syncAllMarketShareholding(
            market: MarketCode.tpex,
            date: tradingDay,
            force: true,
            ledger: any(named: 'ledger', that: isNotNull),
          ),
        ).called(1);
        expect(result.errors.where((e) => e.contains('上櫃外資持股')), isEmpty);
      });

      test('斷線要進 errors、不當成限流，後面的步驟照跑', () async {
        stubShareholding(
          shareholding,
          tpex: () async => throw const NetworkException('斷線'),
        );
        final result = await service.runDailyUpdate(forDate: tradingDay);

        expect(result.errors, anyElement(contains('上櫃外資持股更新失敗')));
        expect(result.hasRateLimitError, isFalse);
        verify(
          () => warning.syncAllMarketWarnings(force: any(named: 'force')),
        ).called(1);
      });

      test('限流要進 errors 並標記限流，後面的步驟不跑', () async {
        stubShareholding(
          shareholding,
          tpex: () async => throw const RateLimitException(),
        );
        final result = await service.runDailyUpdate(forDate: tradingDay);

        expect(
          result.errors,
          contains('上櫃外資持股更新失敗: ${ErrorKind.rateLimit.label}'),
        );
        expect(result.hasRateLimitError, isTrue);
        verifyNever(
          () => warning.syncAllMarketWarnings(force: any(named: 'force')),
        );
      });
    });

    test('🚨 警示同步失敗必須轉發到 errors（處置股是硬排除、非額外功能）', () async {
      // KillerFeaturesSyncResult 的 warningError/insiderError 過去零消費點，
      // 且裸 catch 明寫「額外功能不影響主流程」。但處置股是三模式榜的硬性
      // 宇宙排除（-50 分 + droppedDisposal），缺名單是 fail-open：危險股照常
      // 上榜、風險徽章不亮，而使用者看到綠燈。
      final trading = MockTradingRepository();
      final shareholding = MockShareholdingRepository();
      final warningRepo = MockWarningRepository();
      final insider = MockInsiderRepository();

      // 步驟 4.5 籌碼鏈：讓它安靜通過
      when(
        () => trading.syncAllDayTradingFromTwse(date: any(named: 'date')),
      ).thenAnswer((_) async => 0);
      when(
        () => trading.syncAllMarginTrading(date: any(named: 'date')),
      ).thenAnswer((_) async => 0);
      stubShareholding(shareholding);
      when(
        () => mockDb.getDayTradingCountForDate(any()),
      ).thenAnswer((_) async => 1);
      when(
        () => mockDb.countStocksByMarket(any()),
      ).thenAnswer((_) async => 100);
      when(
        () => mockDb.countPricesByDateAndMarket(any(), any()),
      ).thenAnswer((_) async => 100);
      when(
        () => mockDb.countMarginTradingByDateAndMarket(any(), any()),
      ).thenAnswer((_) async => 100);
      when(() => mockDb.getStocksByMarket(any())).thenAnswer((_) async => []);

      // 步驟 4.8：警示同步失敗（generic，非 rate limit）
      when(
        () => warningRepo.syncAllMarketWarnings(force: any(named: 'force')),
      ).thenThrow(Exception('TWSE announcement 500'));
      when(
        () => insider.syncAllInsiderHoldings(force: any(named: 'force')),
      ).thenAnswer((_) async => 0);

      final service = buildService(
        trading: trading,
        shareholding: shareholding,
        warning: warningRepo,
        insider: insider,
      );
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(
        result.errors,
        anyElement(contains('警示')),
        reason: '缺處置股名單會讓危險股照常上榜，必須進 errors 讓 run 降級',
      );
      // 不斷言 hasWarnings：它是 `errors.isNotEmpty && success`，而本測試的
      // 精簡 harness 未 stub 全部步驟、success 未必為 true。要釘的契約是
      // 「警示失敗有沒有進 errors」，那才是本次修復的內容。
    });

    test('內部人轉讓 generic 同步失敗應記錄到 result.errors', () async {
      final mockTpex = MockTpexClient();
      // TDCC 成功（回空資料 → 跳過寫入）
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});
      // 股利路徑成功（回空清單）
      when(() => mockDb.getAllActiveStocks()).thenAnswer((_) async => []);
      when(() => mockTpex.getShareholderMeetings()).thenAnswer((_) async => []);
      when(
        () => mockTpex.getExRightResults(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => []);
      // 內部人轉讓：generic exception
      when(
        () => mockTpex.getInsiderTransfers(),
      ).thenThrow(Exception('schema changed'));

      final service = buildService(tpex: mockTpex);
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(result.success, isTrue);
      expect(result.errors, anyElement(contains('內部人轉讓')));
    });

    test('股東會同步內部收集的錯誤應轉發到 result.errors', () async {
      final mockTpex = MockTpexClient();
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});
      when(() => mockDb.getAllActiveStocks()).thenAnswer((_) async => []);
      // 股東會來源 generic 失敗 → DividendSyncer 收進自身 result.errors（不 throw）
      when(
        () => mockTpex.getShareholderMeetings(),
      ).thenThrow(Exception('payload broken'));
      when(() => mockTpex.getInsiderTransfers()).thenAnswer((_) async => []);
      when(
        () => mockTpex.getExRightResults(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => []);

      final service = buildService(tpex: mockTpex);
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(result.success, isTrue);
      // ShareholderMeetingSyncResult.errors 必須被 caller 讀取並轉發，否則靜默。
      // 要帶 syncer 的來源標籤：syncer 若改成往外拋，UpdateService 的 catch
      // 也會記「股東會同步失敗」，但沒有「上櫃股東會」
      expect(result.errors, anyElement(startsWith('股東會同步失敗: 上櫃股東會')));
    });

    test('除權除息同步內部收集的錯誤應轉發到 result.errors', () async {
      final mockTpex = MockTpexClient();
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});
      when(() => mockDb.getAllActiveStocks()).thenAnswer((_) async => []);
      when(() => mockTpex.getShareholderMeetings()).thenAnswer((_) async => []);
      when(() => mockTpex.getInsiderTransfers()).thenAnswer((_) async => []);
      // 除權除息來源 generic 失敗 → syncDistributions 收進自身 errors（不 throw）
      when(
        () => mockTpex.getExRightResults(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenThrow(Exception('exDailyQ payload broken'));

      final service = buildService(tpex: mockTpex);
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(result.success, isTrue);
      expect(result.errors.where((e) => e.contains('除權除息')), hasLength(1));
      // 範圍取自 UpdateService 的時鐘（7/6）：7 天前 6/29 早於月初 7/1
      verify(
        () => mockTpex.getExRightResults(
          startDate: DateTime(2026, 6, 29),
          endDate: DateTime(2026, 7, 6),
        ),
      ).called(1);
    });

    test('除權除息拋網路錯誤：記錯誤、不標記限流，本輪照常完成', () async {
      final mockTpex = MockTpexClient();
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});
      when(() => mockDb.getAllActiveStocks()).thenAnswer((_) async => []);
      when(() => mockTpex.getShareholderMeetings()).thenAnswer((_) async => []);
      when(() => mockTpex.getInsiderTransfers()).thenAnswer((_) async => []);
      when(
        () => mockTpex.getExRightResults(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenThrow(const NetworkException('exDailyQ timeout'));

      final service = buildService(tpex: mockTpex);
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(result.success, isTrue);
      expect(result.hasRateLimitError, isFalse);
      expect(result.errors, anyElement(contains('除權除息同步失敗')));
    });

    test('股東會撞到限流：不再打除權除息', () async {
      final mockTpex = MockTpexClient();
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});
      when(() => mockDb.getAllActiveStocks()).thenAnswer((_) async => []);
      when(
        () => mockTpex.getShareholderMeetings(),
      ).thenThrow(const RateLimitException('redirect loop'));

      final service = buildService(tpex: mockTpex);
      await service.runDailyUpdate(forDate: tradingDay);

      verifyNever(
        () => mockTpex.getExRightResults(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      );
    });

    test('除權除息撞到限流：本輪標記限流', () async {
      final mockTpex = MockTpexClient();
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});
      when(() => mockDb.getAllActiveStocks()).thenAnswer((_) async => []);
      when(() => mockTpex.getShareholderMeetings()).thenAnswer((_) async => []);
      when(
        () => mockTpex.getExRightResults(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenThrow(const RateLimitException('redirect loop'));

      final service = buildService(tpex: mockTpex);
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(result.hasRateLimitError, isTrue);
      expect(result.errors, anyElement(contains('除權除息同步中止')));
    });

    test('股東會拋網路錯誤：除權除息仍照常同步（兩者分開 try）', () async {
      final mockTpex = MockTpexClient();
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});
      when(() => mockDb.getAllActiveStocks()).thenAnswer((_) async => []);
      // syncShareholderMeetings() 對 NetworkException rethrow → UpdateService
      // 記錯誤後繼續
      when(
        () => mockTpex.getShareholderMeetings(),
      ).thenThrow(const NetworkException('ap41 timeout'));
      when(() => mockTpex.getInsiderTransfers()).thenAnswer((_) async => []);
      when(
        () => mockTpex.getExRightResults(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => []);

      final service = buildService(tpex: mockTpex);
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(result.errors, anyElement(startsWith('股東會同步失敗')));
      verify(
        () => mockTpex.getExRightResults(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).called(1);
    });

    MockFundamentalRepository fundamental() {
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});
      return stubFundamentalSources(MockFundamentalRepository());
    }

    test('估值與營收的來源失敗（FundamentalSyncer 內部收集）：每一個都轉發到 result.errors', () async {
      final repo = fundamental();
      when(
        () => repo.syncOtcValuation(any()),
      ).thenThrow(const NetworkException('斷線'));
      when(
        () => repo.syncRevenueFiles(),
      ).thenThrow(const NetworkException('月營收來源連不上'));

      final result = await buildService(
        fundamental: repo,
      ).runDailyUpdate(forDate: tradingDay);

      expect(result.success, isTrue);
      expect(result.hasRateLimitError, isFalse);
      expect(result.errors.where((e) => e.startsWith('基本面同步失敗: ')), [
        contains('上櫃估值'),
        contains('月營收檔案'),
      ]);
    });

    test('估值來源被限流：中止整輪並標記限流', () async {
      final repo = fundamental();
      when(
        () => repo.syncAllMarketValuation(),
      ).thenThrow(const RateLimitException('429'));
      final marketData = MockMarketDataRepository();

      final result = await buildService(
        fundamental: repo,
        marketData: marketData,
      ).runDailyUpdate(forDate: tradingDay);

      expect(result.hasRateLimitError, isTrue);
      verifyNever(() => marketData.syncMarketWideBalanceSheets());
    });

    test('上櫃估值拿到這輪的資料日', () async {
      final repo = fundamental();
      await buildService(fundamental: repo).runDailyUpdate(forDate: tradingDay);
      verify(() => repo.syncOtcValuation(tradingDay)).called(1);
    });
  });

  group('UpdateService 新聞提及快照 fail-safe', () {
    test('新聞提及快照拋例外時更新流程照常完成', () async {
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});

      final mockSnapshotService = MockNewsMentionSnapshotService();
      when(
        () => mockSnapshotService.snapshotRecentDays(),
      ).thenThrow(Exception('snapshot boom'));

      final service = buildService(newsMentionSnapshot: mockSnapshotService);
      final result = await service.runDailyUpdate(forDate: tradingDay);

      // 快照失敗不應中斷或拖垮整體更新結果（fail-safe：只 log，不 rethrow）
      expect(result.success, isTrue);
      verify(() => mockSnapshotService.snapshotRecentDays()).called(1);
    });

    // ====================================================================
    // 步驟 10+ 的失敗必須可見（finding #23）
    //
    // 三個 fail-safe（規則準確度統計、新聞提及快照、釘選論點失效檢查）原本
    // 跑在 `_finishUpdate` **之後**，且只 AppLogger、不碰 result.errors。
    // 而 `_finishUpdate` 依 result.errors 決定 update_run 狀態並設
    // `result.success = true` —— 於是這三步整個沒跑，畫面仍是乾淨的
    // 「更新完成」、update_run 仍是 SUCCESS。
    //
    // 影響最重的是釘選論點檢查：那是**出場層**。它靜默沒跑代表該失效的
    // 論點不會被標記，使用者會抱著一個已達出場條件的部位而毫不知情。
    // 新聞提及快照失敗則是永久損失——news_mention_daily 在 wipe 白名單內
    // 正因為「歷史不可重建」。
    //
    // fail-safe 的語意是「不中斷流程」，不是「不留下痕跡」。
    // ====================================================================

    test('🚨 快照失敗必須進 result.errors（fail-safe ≠ 無痕）', () async {
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});

      final mockSnapshotService = MockNewsMentionSnapshotService();
      when(
        () => mockSnapshotService.snapshotRecentDays(),
      ).thenThrow(Exception('snapshot boom'));

      final service = buildService(newsMentionSnapshot: mockSnapshotService);
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(result.success, isTrue, reason: 'fail-safe 仍不得中斷流程');
      expect(
        result.errors,
        anyElement(contains('新聞提及快照')),
        reason: '失敗必須留下痕跡，否則使用者看到的是乾淨的「更新完成」',
      );
    });

    test('🚨 釘選論點檢查失敗必須進 result.errors（出場層靜默沒跑最危險）', () async {
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});

      final mockThesis = MockThesisMonitorService();
      when(
        () => mockThesis.checkActiveTheses(asOf: any(named: 'asOf')),
      ).thenThrow(Exception('thesis boom'));

      final service = buildService(thesisMonitor: mockThesis);
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(result.success, isTrue);
      expect(result.errors, anyElement(contains('釘選論點')));
    });
  });

  // 步驟 3.5：歷史價格撞限流時，止血旗標與錯誤分類雙雙失效
  //
  // 修正前，syncer 內部捕捉 RateLimitException 後只設區域旗標中止迴圈、不
  // rethrow（這是對的——已抓到的歷史資料要保留），但沒把「為什麼中止」帶出去
  // （現已由 HistoricalPriceSyncResult.rateLimitError 帶出，詳見
  // historical_price_syncer_test 的「撞限流時，coordinator 無從得知」段落）：
  //   - update_service.dart 的 `on RateLimitException` 接不到 → rateLimitedAbort 恆 false
  //   - 失敗只走 `ctx.result.errors.add(...)`（不是 recordError）
  //     → UpdateResult.hasRateLimitError 恆 false
  //
  // 與 1bf5040 修掉的 ParallelWaitError 是同一個 bug class 的另一處：
  // **限流被降級成一般失敗**。
  group('步驟 3.5：歷史價格限流的分類', () {
    test('🚨 歷史價格撞限流時 hasRateLimitError 必須為 true', () async {
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});
      when(
        () => mockPriceRepo.syncAllPricesForDate(
          any(),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer(
        (_) async => MarketSyncResult(
          count: 3,
          candidates: const ['2330'],
          dataDate: tradingDay,
        ),
      );
      // 讓 2330 被判定為需要歷史資料，然後同步時撞限流
      when(
        () => mockDb.getSymbolsWithSufficientData(
          minDays: any(named: 'minDays'),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => []);
      // phase 0（市場日快照回補）的 fresh-DB 防護：股票主檔空 → 直接跳過。
      // 不 stub 的話 phase 0 會先拋 TypeError，整個 _syncHistoricalData 走
      // generic catch，根本到不了要測的 phase 1。
      when(() => mockDb.getStocksByMarket(any())).thenAnswer((_) async => []);
      when(
        () => mockDb.getPriceCoverageBatch(
          any(),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => const <String, PriceCoverage>{});
      when(
        () => mockPriceRepo.syncStockPrices(
          any(),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenThrow(const RateLimitException());

      final service = buildService();
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(
        result.hasRateLimitError,
        isTrue,
        reason:
            'syncer 不 rethrow（正確），但 coordinator 必須從 result.rateLimited '
            '判讀出來，否則限流被記成一般失敗、UI 的限流提示永遠不亮',
      );
      expect(
        result.errors.any((e) => e.contains(ErrorKind.rateLimit.label)),
        isTrue,
        reason: '錯誤訊息要標明限流，否則事後追查配額問題時語意消失',
      );
    });

    test('對照組：一般失敗不得被誤標成限流', () async {
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});
      when(
        () => mockPriceRepo.syncAllPricesForDate(
          any(),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer(
        (_) async => MarketSyncResult(
          count: 3,
          candidates: const ['2330'],
          dataDate: tradingDay,
        ),
      );
      when(
        () => mockDb.getSymbolsWithSufficientData(
          minDays: any(named: 'minDays'),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => []);
      // phase 0（市場日快照回補）的 fresh-DB 防護：股票主檔空 → 直接跳過。
      // 不 stub 的話 phase 0 會先拋 TypeError，整個 _syncHistoricalData 走
      // generic catch，根本到不了要測的 phase 1。
      when(() => mockDb.getStocksByMarket(any())).thenAnswer((_) async => []);
      when(
        () => mockDb.getPriceCoverageBatch(
          any(),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => const <String, PriceCoverage>{});
      when(
        () => mockPriceRepo.syncStockPrices(
          any(),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenThrow(Exception('parser 掛了'));

      final service = buildService();
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(result.hasRateLimitError, isFalse, reason: '個股資料異常不該讓整條更新進入止血模式');
    });
  });

  // 上櫃的歷史只有整市場回補這一條路：不記錯就沒有任何訊號
  group('步驟 3.5：整市場的歷史行情沒補齊', () {
    for (final (error, reason, isRateLimit) in const [
      (NetworkException('TPEX receive timeout'), '上櫃連不上', false),
      (RateLimitException(), '上櫃被限流', true),
    ]) {
      test('${error.runtimeType}：記錯、後面的步驟照跑', () async {
        when(
          () => mockTdcc.getAllHoldingDistribution(),
        ).thenAnswer((_) async => {});
        when(() => mockDb.getStocksByMarket(any())).thenAnswer((_) async => []);
        when(() => mockDb.getStocksByMarket(MarketCode.tpex)).thenAnswer(
          (_) async => [
            StockMasterEntry(
              symbol: '9901',
              name: '測試',
              market: MarketCode.tpex,
              isActive: true,
              updatedAt: tradingDay,
            ),
          ],
        );
        when(
          () => mockDb.getPriceCountsByDayAndMarket(
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).thenAnswer((_) async => const {});
        when(
          () => mockDb.getPriceCoverageBatch(
            any(),
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).thenAnswer((_) async => const <String, PriceCoverage>{});
        when(
          () => mockPriceRepo.backfillTpexPricesByDate(
            date: any(named: 'date'),
            targetSymbols: any(named: 'targetSymbols'),
            ledger: any(named: 'ledger'),
          ),
        ).thenAnswer((_) async => throw error);

        final result = await buildService().runDailyUpdate(forDate: tradingDay);

        expect(result.errors, contains('歷史行情沒補齊: $reason'));
        expect(result.hasRateLimitError, isRateLimit);
        verify(() => mockTdcc.getAllHoldingDistribution()).called(1);
      });
    }
  });

  group('步驟 2：股票清單抓不到', () {
    // 每個步驟共同的契約（StockRepository 會把限流改拋 NetworkException，
    // 所以實際上走下面那兩條）
    test('🚨 收到限流：不得未捕捉炸整輪，須標 hasRateLimitError', () async {
      when(
        () => mockStockRepo.syncStockList(),
      ).thenAnswer((_) async => throw const RateLimitException('600/600'));

      final service = buildService();
      final result = await service.runDailyUpdate(forDate: tradingDay);

      expect(result.hasRateLimitError, isTrue);
      expect(result.errors, anyElement(contains('股票清單')));
    });

    // 名冊一週才更新一次、既有的清單還能用：抓不到不能中止整輪，但要記錯
    for (final error in const [
      NetworkException('上市公司名冊抓取失敗'),
      ParseException('上櫃公司名冊不完整'),
    ]) {
      test('${error.runtimeType}：記錯、每日價格照抓', () async {
        when(
          () => mockStockRepo.syncStockList(),
        ).thenAnswer((_) async => throw error);

        final service = buildService();
        final result = await service.runDailyUpdate(forDate: tradingDay);

        expect(result.errors.where((e) => e.contains(error.message)), [
          matches('^股票清單.*失敗: ${error.message}\$'),
        ]);
        expect(result.hasRateLimitError, isFalse);
        verify(
          () => mockPriceRepo.syncAllPricesForDate(
            any(),
            force: any(named: 'force'),
            ledger: any(named: 'ledger'),
          ),
        ).called(1);
      });
    }
  });

  // 當季資產負債表的來源是證交所 openapi，跟每日行情同一家：被限流要止血；
  // 其他失敗沒有別的來源可退，必須記進 errors
  group('步驟 4.7：全市場資產負債表', () {
    late MockMarketDataRepository marketData;

    setUp(() {
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});
      when(() => mockDb.getStocksByMarket(any())).thenAnswer((_) async => []);
      marketData = MockMarketDataRepository();
    });

    Future<UpdateResult> run() => buildService(
      fundamental: stubFundamentalSources(MockFundamentalRepository()),
      marketData: marketData,
    ).runDailyUpdate(forDate: tradingDay);

    test('失敗要記進 errors，不中止整輪', () async {
      when(
        () => marketData.syncMarketWideBalanceSheets(),
      ).thenAnswer((_) async => throw Exception('t187ap07 改版'));
      final result = await run();
      expect(result.success, isTrue);
      expect(result.errors, anyElement(startsWith('資產負債表同步失敗')));
      expect(result.hasRateLimitError, isFalse);
    });

    test('撞限流：標限流', () async {
      when(
        () => marketData.syncMarketWideBalanceSheets(),
      ).thenAnswer((_) async => throw const RateLimitException());
      final result = await run();
      expect(result.hasRateLimitError, isTrue);
    });
  });

  group('步驟 5.6：單季財報與過去的權益總計', () {
    late MockFinancialStatementSyncer financials;

    setUp(() {
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});
      financials = MockFinancialStatementSyncer();
      when(
        () => financials.syncMissingIncome(
          date: any(named: 'date'),
          priority: any(named: 'priority'),
        ),
      ).thenAnswer((_) async => 0);
      when(
        () => financials.syncEquityHistory(date: any(named: 'date')),
      ).thenAnswer((_) async => 0);
    });

    Future<UpdateResult> run() => buildService(
      financials: financials,
    ).runDailyUpdate(forDate: tradingDay);

    test('自選與熱門優先，排在當日資料之後、評分之前', () async {
      when(() => mockDb.getWatchlist()).thenAnswer(
        (_) async => [WatchlistEntry(symbol: '5471', createdAt: tradingDay)],
      );
      final result = await run();
      expect(result.errors, isNot(anyElement(contains('單季財報'))));

      final captured = verifyInOrder([
        () => mockRefetcher.refetchPending(
          today: any(named: 'today'),
          ledger: any(named: 'ledger'),
        ),
        () => financials.syncMissingIncome(
          date: tradingDay,
          priority: captureAny(named: 'priority'),
        ),
        () => financials.syncEquityHistory(date: tradingDay),
        () => mockScoring.scoreStocksInIsolate(
          candidates: any(named: 'candidates'),
          date: any(named: 'date'),
          batchData: any(named: 'batchData'),
          watchlistSymbols: any(named: 'watchlistSymbols'),
        ),
      ]).captured;
      expect(captured[1].single, {'5471', ...DefaultStocks.popularStocks});
    });

    test('單季財報失敗：記錯，權益總計照抓、照常評分', () async {
      when(
        () => financials.syncMissingIncome(
          date: any(named: 'date'),
          priority: any(named: 'priority'),
        ),
      ).thenAnswer((_) async => throw const NetworkException('逾時'));
      final result = await run();

      expect(result.success, isTrue);
      expect(result.errors, anyElement(startsWith('單季財報同步失敗')));
      expect(result.hasRateLimitError, isFalse);
      verify(
        () => financials.syncEquityHistory(date: any(named: 'date')),
      ).called(1);
      verify(
        () => mockScoring.scoreStocksInIsolate(
          candidates: any(named: 'candidates'),
          date: any(named: 'date'),
          batchData: any(named: 'batchData'),
          watchlistSymbols: any(named: 'watchlistSymbols'),
        ),
      ).called(1);
    });

    test('過去的權益總計失敗：記錯', () async {
      when(
        () => financials.syncEquityHistory(date: any(named: 'date')),
      ).thenAnswer((_) async => throw const NetworkException('逾時'));
      final result = await run();
      expect(result.success, isTrue);
      expect(result.errors, anyElement(startsWith('過去的權益總計同步失敗')));
    });

    test('本輪已被限流：不再發請求', () async {
      when(
        () => mockStockRepo.syncStockList(),
      ).thenThrow(const RateLimitException());
      await run();
      verifyNever(
        () => financials.syncMissingIncome(
          date: any(named: 'date'),
          priority: any(named: 'priority'),
        ),
      );
    });
  });

  // 步驟 6.6 的歷史回補：用本月同步剩下的份額、同一個 now；本月同步失敗時
  // 不回補；回補的失敗只記 log，不進 errors（收斂期每輪都會有，進 errors 會
  // 讓每一輪都 PARTIAL、launchd exit 1）
  group('步驟 6.6 歷史回補', () {
    MockTpexClient healthyTpex() {
      final tpex = MockTpexClient();
      when(
        () => mockTdcc.getAllHoldingDistribution(),
      ).thenAnswer((_) async => {});
      when(() => mockDb.getAllActiveStocks()).thenAnswer((_) async => []);
      when(
        () => mockDb.upsertDividendDistributions(any()),
      ).thenAnswer((_) async {});
      when(
        () => mockDb.getDividendDistributionKeys(
          from: any(named: 'from'),
          to: any(named: 'to'),
        ),
      ).thenAnswer((_) async => {});
      when(() => tpex.getShareholderMeetings()).thenAnswer((_) async => []);
      when(() => tpex.getInsiderTransfers()).thenAnswer((_) async => []);
      when(
        () => tpex.getExRightResults(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => []);
      return tpex;
    }

    Future<List<dynamic>> capturedBackfill() async => verify(
      () => mockBackfiller.backfill(
        now: captureAny(named: 'now'),
        maxCalls: captureAny(named: 'maxCalls'),
        scope: any(named: 'scope'),
      ),
    ).captured;

    test('本月同步的列表日記資料日，不是牆鐘（凌晨補跑）', () async {
      await buildService(
        tpex: healthyTpex(),
        clock: _Clock(DateTime(2026, 7, 7, 1, 0)),
      ).runDailyUpdate(forDate: tradingDay);

      final listedThrough =
          verify(
                () => mockDb.recordDividendListing(
                  market: 'TPEx',
                  from: any(named: 'from'),
                  to: any(named: 'to'),
                  listedThrough: captureAny(named: 'listedThrough'),
                  listedKnownKeys: any(named: 'listedKnownKeys'),
                  notInMasterKeys: any(named: 'notInMasterKeys'),
                  reasons: any(named: 'reasons'),
                  recordedAt: any(named: 'recordedAt'),
                ),
              ).captured.single
              as DateTime;
      expect(listedThrough, DateTime(2026, 7, 6));
    });

    test('回補拿到本月同步剩下的份額（只有上櫃：30 − 1）', () async {
      await buildService(
        tpex: healthyTpex(),
      ).runDailyUpdate(forDate: tradingDay);

      final captured = await capturedBackfill();
      expect(captured[1], 29);
    });

    test('本月同步與回補用同一個 now（只取一次時鐘）', () async {
      final tpex = healthyTpex();
      await buildService(
        tpex: tpex,
        clock: _IncrementingClock(DateTime(2026, 7, 6, 15, 30)),
      ).runDailyUpdate(forDate: tradingDay);

      final now = (await capturedBackfill())[0] as DateTime;
      final syncEnd =
          verify(
                () => tpex.getExRightResults(
                  startDate: any(named: 'startDate'),
                  endDate: captureAny(named: 'endDate'),
                ),
              ).captured.single
              as DateTime;
      expect(syncEnd, DateTime(now.year, now.month, now.day));
      expect(now, isNot(DateTime(2026, 7, 6, 15, 30)), reason: '時鐘遞增有效');
    });

    for (final (name, error) in [
      ('限流', const RateLimitException('redirect loop') as Object),
      ('網路錯誤', const NetworkException('timeout')),
    ]) {
      test('本月同步$name：不回補', () async {
        final tpex = healthyTpex();
        when(
          () => tpex.getExRightResults(
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).thenThrow(error);

        await buildService(tpex: tpex).runDailyUpdate(forDate: tradingDay);

        verifyNever(
          () => mockBackfiller.backfill(
            now: any(named: 'now'),
            maxCalls: any(named: 'maxCalls'),
            scope: any(named: 'scope'),
          ),
        );
      });
    }

    test('本月同步有 per-source 錯誤：回補照常，errors 只有那一條', () async {
      final tpex = healthyTpex();
      when(
        () => tpex.getExRightResults(
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenThrow(Exception('exDailyQ payload broken'));

      final result = await buildService(
        tpex: tpex,
      ).runDailyUpdate(forDate: tradingDay);

      await capturedBackfill();
      expect(result.errors.where((e) => e.contains('除權除息')), hasLength(1));
    });

    test('回補整體拋錯：本輪仍成功、不進 errors、不標限流；記 error 送 Sentry', () async {
      final captured = <String>[];
      AppLogger.setSentryDelegates(
        capture: (error, _, tag, message) =>
            captured.add('$tag $message $error'),
      );
      addTearDown(AppLogger.setSentryDelegates);
      when(
        () => mockBackfiller.backfill(
          now: any(named: 'now'),
          maxCalls: any(named: 'maxCalls'),
          scope: any(named: 'scope'),
        ),
      ).thenThrow(Exception('disk I/O error'));

      final result = await buildService(
        tpex: healthyTpex(),
      ).runDailyUpdate(forDate: tradingDay);

      expect(result.success, isTrue);
      // mock 環境下其他步驟本來就有無關的 errors，只看回補相關的
      expect(
        result.errors.where((e) => e.contains('回補') || e.contains('disk I/O')),
        isEmpty,
      );
      expect(result.hasRateLimitError, isFalse);
      expect(captured.where((c) => c.contains('除權除息回補失敗（系統性）')), [
        contains('disk I/O error'),
      ]);
    });

    test('回補有市場被停掉：警示行記成 warning（Sentry breadcrumb）、不進 errors', () async {
      final warnings = <String>[];
      AppLogger.setSentryDelegates(
        breadcrumb: (message, _, level, _) {
          if (level == 'warning') warnings.add(message);
        },
      );
      addTearDown(AppLogger.setSentryDelegates);
      when(
        () => mockBackfiller.backfill(
          now: any(named: 'now'),
          maxCalls: any(named: 'maxCalls'),
          scope: any(named: 'scope'),
        ),
      ).thenAnswer(
        (inv) async => _backfillSummary(
          inv.namedArguments[#now] as DateTime,
          marketStops: {'TWSE': 'TWSE 網路錯誤，本輪停止'},
        ),
      );

      final result = await buildService(
        tpex: healthyTpex(),
      ).runDailyUpdate(forDate: tradingDay);

      expect(result.errors.where((e) => e.contains('除權除息')), isEmpty);
      expect(
        warnings.where((w) => w.contains('停掉的市場：TWSE 網路錯誤')),
        hasLength(1),
      );
    });

    // 中止旗標翻起來由 update_service_contract_guard_test 靜態守住：6.6 之後
    // 沒有步驟讀它，這裡從行為上觀察不到
    test('回補撞到限流：不進 errors、不標限流錯誤', () async {
      when(
        () => mockBackfiller.backfill(
          now: any(named: 'now'),
          maxCalls: any(named: 'maxCalls'),
          scope: any(named: 'scope'),
        ),
      ).thenAnswer(
        (inv) async => _backfillSummary(
          inv.namedArguments[#now] as DateTime,
          rateLimitError: const RateLimitException('redirect loop'),
        ),
      );

      final result = await buildService(
        tpex: healthyTpex(),
      ).runDailyUpdate(forDate: tradingDay);

      expect(result.errors.where((e) => e.contains('除權除息')), isEmpty);
      expect(result.hasRateLimitError, isFalse);
    });

    test('進度訊息：同步除權息資料', () async {
      final messages = <String>[];
      await buildService(tpex: healthyTpex()).runDailyUpdate(
        forDate: tradingDay,
        onProgress: (_, _, m) => messages.add(m),
      );

      expect(messages, contains('同步除權息資料'));
    });

    test('真實接線：回補由新到舊打到上個月的上櫃列表；限流不進 errors', () async {
      final tpex = healthyTpex();
      when(() => mockDb.getAllActiveStocks()).thenAnswer(
        (_) async => [
          for (var i = 0; i < 500; i++)
            StockMasterEntry(
              symbol: 'T$i',
              name: 'T$i',
              market: 'TPEx',
              isActive: true,
              updatedAt: DateTime(2026, 7, 1),
            ),
        ],
      );
      when(
        () => mockDb.getDividendMonthLedgerEntries(),
      ).thenAnswer((_) async => []);
      when(() => mockDb.getDividendMonthFailures()).thenAnswer((_) async => []);
      when(
        () => tpex.getExRightResults(
          startDate: DateTime(2026, 6, 1),
          endDate: DateTime(2026, 6, 30),
        ),
      ).thenThrow(const RateLimitException('redirect loop'));

      final result = await buildService(
        tpex: tpex,
        realDividendBackfiller: true,
      ).runDailyUpdate(forDate: tradingDay);

      verify(
        () => tpex.getExRightResults(
          startDate: DateTime(2026, 6, 1),
          endDate: DateTime(2026, 6, 30),
        ),
      ).called(1);
      expect(result.hasRateLimitError, isFalse);
      expect(result.errors.where((e) => e.contains('回補')), isEmpty);
    });
  });

  // 步驟 6.6 除權除息排在 5.5 未定案重抓與 5.6 財報之後、評分之前：前兩步抓
  // 的是本輪評分要用的資料，不能被除權除息的限流擋掉；5.5 撞到限流時 6.6
  // 不再打 TWSE。
  group('步驟 6.6 的位置', () {
    void stubDividendDb() {
      when(
        () => mockDb.getDividendDistributionKeys(
          from: any(named: 'from'),
          to: any(named: 'to'),
        ),
      ).thenAnswer((_) async => {});
      when(
        () => mockDb.upsertDividendDistributions(any()),
      ).thenAnswer((_) async {});
    }

    test('5.5 同一個來源好幾天失敗：合成一則；不同來源各自一則', () async {
      const twse = (dataset: MarketDataset.margin, market: MarketCode.twse);
      const tpex = (dataset: MarketDataset.margin, market: MarketCode.tpex);
      final summary = RefetchSummary();
      summary.errorsByGroup[twse] = ['第一天: 壞了', '第二天: 壞了', '第三天: 壞了'];
      summary.errorsByGroup[tpex] = ['上櫃: 壞了'];
      when(
        () => mockRefetcher.refetchPending(
          today: any(named: 'today'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async => summary);

      final result = await buildService().runDailyUpdate(forDate: tradingDay);

      expect(result.errors.where((e) => e.startsWith('未定案重抓')), [
        '未定案重抓失敗: 第一天: 壞了（另有 2 天也失敗）',
        '未定案重抓失敗: 上櫃: 壞了',
      ]);
    });

    // 對照組放一列要查明細的上市資料：每輪上限的接線要夠打兩個列表＋查明細
    // （這條會真的等一次 2 秒明細間隔，UpdateService 層無法注入）
    for (final refetchLimited in [false, true]) {
      test('5.5 ${refetchLimited ? '限流' : '正常'}：6.6 除權除息'
          '${refetchLimited ? '不執行' : '兩市場列表與明細都照常執行'}', () async {
        final summary = RefetchSummary();
        if (refetchLimited) {
          summary.rateLimitError = const RateLimitException('429');
        }
        when(
          () => mockRefetcher.refetchPending(
            today: any(named: 'today'),
            ledger: any(named: 'ledger'),
          ),
        ).thenAnswer((_) async => summary);
        // 少這行 syncer 會在打列表前拋錯，verifyNever 空轉成假綠
        when(() => mockDb.getAllActiveStocks()).thenAnswer(
          (_) async => [
            StockMasterEntry(
              symbol: '2836',
              name: '高雄銀',
              market: 'TWSE',
              isActive: true,
              updatedAt: DateTime(2026, 7, 1),
            ),
          ],
        );
        stubDividendDb();
        final twse = MockTwseClient();
        final tpex = MockTpexClient();
        when(
          () => twse.getExRightResults(
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).thenAnswer(
          (_) async => [
            ExRightResult(
              symbol: '2836',
              exDate: DateTime(2026, 7, 3),
              cashDividend: null,
              stockSharesPerThousand: null,
            ),
          ],
        );
        when(() => twse.getExRightDetail('2836', any())).thenAnswer(
          (_) async => const ExRightDetail(
            symbol: '2836',
            cashDividend: 0.15,
            stockSharesPerThousand: 45,
          ),
        );
        when(
          () => tpex.getExRightResults(
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
        ).thenAnswer((_) async => []);

        await buildService(
          twse: twse,
          tpex: tpex,
        ).runDailyUpdate(forDate: tradingDay);

        for (final call in [
          () => twse.getExRightResults(
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
          () => tpex.getExRightResults(
            startDate: any(named: 'startDate'),
            endDate: any(named: 'endDate'),
          ),
          () => twse.getExRightDetail('2836', DateTime(2026, 7, 3)),
        ]) {
          if (refetchLimited) {
            verifyNever(call);
          } else {
            verify(call).called(1);
          }
        }
      });
    }
  });

  group('行事曆的自動事件', () {
    final sources = <(String, Future<Object> Function())>[
      ('處置出關', () => mockEvents.syncDisposalEndEvents()),
      ('法說會', () => mockEvents.syncInvestorConferenceEvents()),
      ('除權息', () => mockEvents.syncDividendEvents()),
      ('停券', () => mockEvents.syncShortSuspensionEvents()),
    ];

    // 骨架沒有 stub 均線階梯提醒，那一步每次都記一則錯
    List<String> calendarErrors(UpdateResult result) => [
      for (final e in result.errors)
        if (e.startsWith('行事曆')) e,
    ];

    test('每輪都同步：在評分之後、寫入更新狀態之前', () async {
      final result = await buildService().runDailyUpdate(forDate: tradingDay);

      expect(calendarErrors(result), isEmpty);
      verifyInOrder([
        () => mockScoring.scoreStocksInIsolate(
          candidates: any(named: 'candidates'),
          date: any(named: 'date'),
          batchData: any(named: 'batchData'),
          watchlistSymbols: any(named: 'watchlistSymbols'),
        ),
        for (final (_, sync) in sources) sync,
        () => mockDb.finishUpdateRun(
          any(),
          any(),
          message: any(named: 'message'),
        ),
      ]);
    });

    for (var i = 0; i < 4; i++) {
      final name = const ['處置出關', '法說會', '除權息', '停券'][i];
      test('$name失敗：記錯，其餘照跑', () async {
        when(
          sources[i].$2,
        ).thenAnswer((_) async => throw const NetworkException('連不上'));

        final result = await buildService().runDailyUpdate(forDate: tradingDay);

        expect(result.success, isTrue);
        expect(calendarErrors(result).single, startsWith('行事曆$name同步失敗'));
        expect(result.hasRateLimitError, isFalse);
        for (final (_, sync) in sources) {
          verify(sync).called(1);
        }
      });
    }

    test('被限流：後面的來源不再打，記成限流', () async {
      when(
        () => mockEvents.syncDividendEvents(),
      ).thenAnswer((_) async => throw const RateLimitException('429'));

      final result = await buildService().runDailyUpdate(forDate: tradingDay);

      expect(result.hasRateLimitError, isTrue);
      expect(calendarErrors(result).single, startsWith('行事曆除權息同步失敗'));
      verifyNever(() => mockEvents.syncShortSuspensionEvents());
    });

    test('前面的步驟已被限流：不連網的兩類照跑，連網的不打', () async {
      when(
        () => mockRefetcher.refetchPending(
          today: any(named: 'today'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer(
        (_) async =>
            RefetchSummary()..rateLimitError = const RateLimitException('429'),
      );

      await buildService().runDailyUpdate(forDate: tradingDay);

      verify(() => mockEvents.syncDisposalEndEvents()).called(1);
      verify(() => mockEvents.syncInvestorConferenceEvents()).called(1);
      verifyNever(() => mockEvents.syncDividendEvents());
      verifyNever(() => mockEvents.syncShortSuspensionEvents());
    });

    test('沒有另外注入時，用兩個市場的 client 建立（正式環境的接法）', () async {
      final twse = MockTwseClient();
      final tpex = MockTpexClient();
      when(() => mockDb.getExDatesUntil(any())).thenAnswer((_) async => []);
      when(
        () => mockDb.getAutoGeneratedEventsByType(any()),
      ).thenAnswer((_) async => []);
      when(() => mockDb.deleteStockEvents(any())).thenAnswer((_) async {});
      when(() => mockDb.insertStockEvents(any())).thenAnswer((_) async {});
      when(() => mockDb.lockStockEventsForWrite()).thenAnswer((_) async {});
      when(() => mockDb.transaction<int>(any())).thenAnswer(
        (inv) => (inv.positionalArguments[0] as Future<int> Function())(),
      );
      when(() => mockDb.getAllActiveStocks()).thenAnswer((_) async => []);
      when(
        () => twse.getExRightPreannouncements(),
      ).thenAnswer((_) async => throw const NetworkException('連不上'));

      final result = await buildService(
        twse: twse,
        tpex: tpex,
        realEvents: true,
        clock: _Clock(DateTime(2026, 7, 7, 1)),
      ).runDailyUpdate(forDate: tradingDay);

      expect(
        calendarErrors(result),
        contains(allOf(startsWith('行事曆除權息同步失敗'), contains('連不上'))),
      );
      // 「今天」用注入的時鐘
      verify(() => mockDb.getExDatesUntil(DateTime(2026, 7, 7))).called(1);
    });
  });

  group('盤後資料定案接線（2026-09-26）', () {
    test('每輪開始清兩個 client 的快取', () async {
      final twse = MockTwseClient();
      final tpex = MockTpexClient();
      await buildService(
        twse: twse,
        tpex: tpex,
      ).runDailyUpdate(forDate: tradingDay);
      verify(() => twse.clearCache()).called(1);
      verify(() => tpex.clearCache()).called(1);
    });

    test('清快取發生在第一次抓取之前', () async {
      final twse = MockTwseClient();
      final tpex = MockTpexClient();
      await buildService(
        twse: twse,
        tpex: tpex,
      ).runDailyUpdate(forDate: tradingDay);
      verifyInOrder([
        () => twse.clearCache(),
        () => tpex.clearCache(),
        () => mockPriceRepo.syncAllPricesForDate(
          any(),
          force: any(named: 'force'),
          ledger: any(named: 'ledger'),
        ),
      ]);
    });

    test('價格同步收到 ledger，時間＝本輪開始的時鐘值（第一次 now() 呼叫，不是後面某次）', () async {
      // 🚨 M2：固定時鐘（_Clock）不管呼叫幾次都回同一個值，測不出「用的是
      // 不是第一次呼叫」。改用遞增時鐘，若實作在建立 ledger 之後又多呼叫一次
      // `_clock.now()` 才拿去用，這裡就會抓到（fetchedAt 會變成之後的值）。
      final clock = _IncrementingClock(DateTime(2026, 7, 6, 15, 30));
      await buildService(clock: clock).runDailyUpdate(forDate: tradingDay);

      final priceLedgerCaptured = verify(
        () => mockPriceRepo.syncAllPricesForDate(
          any(),
          force: any(named: 'force'),
          ledger: captureAny(named: 'ledger'),
        ),
      ).captured;
      final priceLedger = priceLedgerCaptured.single as MarketDayFetchLedger;
      expect(priceLedger.fetchedAt, clock.firstValue);

      // 同一個 ledger 實例貫穿全程：refetcher 收到的必須與價格同步收到的是
      // 同一個物件（不是另一個 fetchedAt 恰好相等的新實例）
      final refetcherLedgerCaptured = verify(
        () => mockRefetcher.refetchPending(
          today: any(named: 'today'),
          ledger: captureAny(named: 'ledger'),
        ),
      ).captured;
      final refetcherLedger =
          refetcherLedgerCaptured.single as MarketDayFetchLedger;
      expect(identical(refetcherLedger, priceLedger), isTrue);
    });

    test('重抓被呼叫；限流時結果帶限流錯誤', () async {
      final summary = RefetchSummary()
        ..rateLimitError = const RateLimitException('429');
      when(
        () => mockRefetcher.refetchPending(
          today: any(named: 'today'),
          ledger: any(named: 'ledger'),
        ),
      ).thenAnswer((_) async => summary);
      final result = await buildService().runDailyUpdate(forDate: tradingDay);
      verify(
        () => mockRefetcher.refetchPending(
          today: any(named: 'today'),
          ledger: any(named: 'ledger'),
        ),
      ).called(1);
      expect(result.hasRateLimitError, isTrue);
    });

    test('非交易日提早結束：不清快取、不重抓', () async {
      final twse = MockTwseClient();
      await buildService(twse: twse).runDailyUpdate(
        forDate: DateTime(2026, 7, 11), // 週六
      );
      verifyNever(() => twse.clearCache());
      verifyNever(
        () => mockRefetcher.refetchPending(
          today: any(named: 'today'),
          ledger: any(named: 'ledger'),
        ),
      );
    });
  });
  group('平盤價狀態（除權息漲跌修正，spec 呼叫端表）', () {
    MarketSyncResult withTwse(BasePriceStatus s) => MarketSyncResult(
      count: 2,
      candidates: const ['2330'],
      dataDate: tradingDay,
      basePrices: {
        MarketCode.twse: s,
        MarketCode.tpex: BasePriceStatus.notNeeded,
      },
    );
    void stubSync(MarketSyncResult r) => when(
      () => mockPriceRepo.syncAllPricesForDate(
        any(),
        force: any(named: 'force'),
        ledger: any(named: 'ledger'),
      ),
    ).thenAnswer((_) async => r);

    // 歷史價格同步（步驟 3.5）是 rateLimitedAbort 之後第一個被跳過的
    // API-heavy 步驟：它一進來就查各市場的股票清單，用它當「有沒有跳過」的訊號
    setUp(() {
      when(() => mockDb.getStocksByMarket(any())).thenAnswer((_) async => []);
      when(
        () => mockDb.getPriceCoverageBatch(
          any(),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => const <String, PriceCoverage>{});
    });

    test(
      '🚨 缺 → 先照常處理回傳值再 recordError、本輪 PARTIAL、不設 rateLimitedAbort',
      () async {
        stubSync(
          withTwse(
            const BasePriceStatus(
              fetch: BasePriceFetch.failed,
              missing: 3,
              withheld: true,
              reason: '網路錯誤',
            ),
          ),
        );
        final result = await buildService().runDailyUpdate(forDate: tradingDay);
        expect(
          result.pricesUpdated,
          greaterThanOrEqualTo(2),
          reason: '回傳值照常處理（count 之外還會加上歷史同步的列數）',
        );
        expect(result.errors, anyElement(startsWith('上市平盤價缺 3 列')));
        expect(result.hasRateLimitError, isFalse);
        expect(result.hasWarnings, isTrue);
        verify(() => mockDb.getStocksByMarket(any())).called(greaterThan(0));
      },
    );

    test(
      '🚨 限流（Review Focus 4：上市 fetched、上櫃 exDailyQ 限流）→ 照常處理回傳值後設 rateLimitedAbort；後續 API 步驟跳過',
      () async {
        stubSync(
          MarketSyncResult(
            count: 2,
            candidates: const ['2330'],
            dataDate: tradingDay,
            basePrices: const {
              MarketCode.twse: BasePriceStatus(fetch: BasePriceFetch.fetched),
              MarketCode.tpex: BasePriceStatus(
                fetch: BasePriceFetch.rateLimited,
                missing: 1,
                withheld: true,
                reason: '限流',
                error: RateLimitException('r'),
              ),
            },
          ),
        );
        final result = await buildService().runDailyUpdate(forDate: tradingDay);
        expect(result.pricesUpdated, 2, reason: '回傳值照常處理；限流後歷史同步跳過，列數固定');
        expect(result.hasRateLimitError, isTrue);
        expect(
          result.errors,
          contains('上櫃平盤價抓取失敗: ${ErrorKind.rateLimit.label}'),
        );
        expect(result.errors.where((e) => e.contains('上市平盤價')), isEmpty);
        verifyNever(() => mockDb.getStocksByMarket(any()));
      },
    );

    test('fetched／N>0 不 withheld、failed／N=0 → 不記 errors', () async {
      for (final s in const [
        BasePriceStatus(fetch: BasePriceFetch.fetched, missing: 2),
        BasePriceStatus(fetch: BasePriceFetch.failed),
      ]) {
        stubSync(withTwse(s));
        final result = await buildService().runDailyUpdate(forDate: tradingDay);
        expect(
          result.errors.where((e) => e.contains('平盤價')),
          isEmpty,
          reason: '$s',
        );
      }
    });
  });

  group('每輪摘要計數（缺平盤價的列；除權息漲跌修正 spec 第 3 節）', () {
    test('runOutcome：有缺時訊息尾巴接在交易日曆提醒之後；沒缺不附', () {
      final both = UpdateService.runOutcome(
        const [],
        calendarStale: true,
        basePriceNotice: '上市 4 列、上櫃 1256 列漲跌缺平盤價（最早 2025-06-10、最近 2026-10-22）',
      );
      expect(
        both.message,
        '更新完成；交易日曆待更新；上市 4 列、上櫃 1256 列漲跌缺平盤價（最早 2025-06-10、最近 2026-10-22）',
      );
      expect(both.status, UpdateStatus.success.code, reason: '不算錯誤');
      final none = UpdateService.runOutcome(const [], calendarStale: false);
      expect(none.message, '更新完成');
      final errorsOnly = UpdateService.runOutcome(
        const ['x'],
        calendarStale: false,
        basePriceNotice: 'n',
      );
      expect(errorsOnly.message, endsWith('x；n'));
      expect(errorsOnly.status, UpdateStatus.partial.code);
    });

    test('summary 附完整句；不進 errors、不影響 hasErrors', () {
      final result = UpdateResult(date: tradingDay)
        ..success = true
        ..stocksAnalyzed = 3
        ..basePriceNotice =
            '上市 4 列、上櫃 1256 列漲跌缺平盤價（最早 2025-06-10、最近 2026-10-22）';
      expect(
        result.summary,
        '分析 3 檔；上市 4 列、上櫃 1256 列漲跌缺平盤價（最早 2025-06-10、最近 2026-10-22）',
      );
      expect(result.hasErrors, isFalse);
      final withCalendar = UpdateResult(date: tradingDay)
        ..success = true
        ..stocksAnalyzed = 3
        ..calendarNotice = 'c'
        ..basePriceNotice = 'b';
      expect(withCalendar.summary, '分析 3 檔；交易日曆待更新；b');
    });

    test('🚨 每輪從 DB 算：有缺 → basePriceNotice 與列數；全 0 → null', () async {
      when(() => mockDb.getBasePriceGap()).thenAnswer(
        (_) async => (
          twseRows: 4,
          tpexRows: 1256,
          earliest: DateTime(2025, 6, 10),
          latest: DateTime(2026, 10, 22),
        ),
      );
      var result = await buildService().runDailyUpdate(forDate: tradingDay);
      const notice = '上市 4 列、上櫃 1256 列漲跌缺平盤價（最早 2025-06-10、最近 2026-10-22）';
      expect(result.basePriceNotice, notice);
      expect(result.basePriceGapRows, 1260);
      expect(result.errors.where((e) => e.contains('平盤價')), isEmpty);
      // update_run 那一面：訊息尾巴與寫進 DB 的訊息都要有（接線在
      // _finishUpdate 之前算、runOutcome 帶 basePriceNotice）
      expect(result.message, endsWith('；$notice'));
      final written =
          verify(
                () => mockDb.finishUpdateRun(
                  any(),
                  any(),
                  message: captureAny(named: 'message'),
                ),
              ).captured.single
              as String?;
      expect(written, endsWith('；$notice'));

      when(() => mockDb.getBasePriceGap()).thenAnswer(
        (_) async => (twseRows: 0, tpexRows: 0, earliest: null, latest: null),
      );
      result = await buildService().runDailyUpdate(forDate: tradingDay);
      expect(result.basePriceNotice, isNull);
      expect(result.basePriceGapRows, 0);
    });

    test('計數查詢失敗 → 只記 warning、不影響更新結果（fail-safe，同其他 Post-Update）', () async {
      when(() => mockDb.getBasePriceGap()).thenThrow(StateError('db corrupt'));
      final result = await buildService().runDailyUpdate(forDate: tradingDay);
      expect(result.success, isTrue);
      expect(result.basePriceNotice, isNull);
      expect(result.errors.where((e) => e.contains('平盤價')), isEmpty);
    });
  });

  group('漲跌幅提醒用漲跌價差（除權息漲跌修正 spec 第 5 節）', () {
    final prevDay = tradingDay.subtract(const Duration(days: 1));
    DailyPriceEntry entry(DateTime date, double close, {double? change}) =>
        DailyPriceEntry(
          symbol: '9901',
          date: date,
          close: close,
          priceChange: change,
        );
    void stubAlert(double? change) {
      when(() => mockDb.getActiveAlerts()).thenAnswer(
        (_) async => [
          PriceAlertEntry(
            id: 1,
            symbol: '9901',
            alertType: 'above',
            targetValue: 30,
            isActive: true,
            createdAt: tradingDay,
          ),
        ],
      );
      when(() => mockDb.getLatestPricesBatch(any())).thenAnswer(
        (_) async => {'9901': entry(tradingDay, 32.12, change: change)},
      );
      when(
        () => mockDb.getPriceHistoryBatch(
          any(),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer(
        (_) async => {
          '9901': [
            entry(prevDay, 33.94),
            entry(tradingDay, 32.12, change: change),
          ],
        },
      );
    }

    test(
      '🚨 除權息日：priceChange −0.32、收盤 32.12 → −0.986%，不是前後收盤的 −5.36%',
      () async {
        stubAlert(-0.32);
        final result = await buildService().runDailyUpdate(forDate: tradingDay);
        expect(result.currentPrices['9901'], 32.12);
        expect(result.priceChanges['9901'], closeTo(-0.986, 0.001));
      },
    );

    test('🚨 讀價格失敗 → 更新照樣完成，但這輪記錯、更新紀錄是部分成功', () async {
      stubAlert(null);
      when(
        () => mockDb.getLatestPricesBatch(any()),
      ).thenThrow(StateError('db corrupt'));

      final result = await buildService().runDailyUpdate(forDate: tradingDay);

      expect(result.success, isTrue);
      expect(result.currentPrices, isEmpty);
      expect(result.errors, contains(contains('讀取提醒要用的價格失敗')));
      // 更新紀錄的狀態與訊息由同一份錯誤清單決定，寫進去之前就要記錯
      final written = verify(
        () => mockDb.finishUpdateRun(
          any(),
          captureAny(),
          message: captureAny(named: 'message'),
        ),
      ).captured;
      expect(written, [UpdateStatus.partial.code, contains('讀取提醒要用的價格失敗')]);
    });

    test('priceChange 空值時退回前後收盤（行為同 PriceCalculator）', () async {
      stubAlert(null);
      final result = await buildService().runDailyUpdate(forDate: tradingDay);
      expect(result.priceChanges['9901'], closeTo(-5.362, 0.001));
    });
  });
}

class _Clock implements AppClock {
  const _Clock(this._now);
  final DateTime _now;

  @override
  DateTime now() => _now;
}

/// M2：每次呼叫回傳遞增的時間，讓「用第一次呼叫還是後面某次」可被測出來
/// （固定時鐘 [_Clock] 不管呼叫幾次都回同一個值，測不出這件事）。
class _IncrementingClock implements AppClock {
  _IncrementingClock(this.firstValue);

  final DateTime firstValue;
  int _calls = 0;

  @override
  DateTime now() {
    final value = firstValue.add(Duration(seconds: _calls));
    _calls++;
    return value;
  }
}
