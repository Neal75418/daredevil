import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:daredevil/core/constants/market_index_names.dart';
import 'package:daredevil/core/l10n/app_strings.dart';
import 'package:daredevil/core/constants/calibrated_scores/horizon.dart';
import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/error_display.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/domain/services/price_calculator.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/institutional_zero_fill.dart';
import 'package:daredevil/data/remote/finmind_client.dart';
import 'package:daredevil/data/repositories/market_data_repository.dart';
import 'package:daredevil/domain/models/market_overview_models.dart';
import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/domain/services/data_sync_service.dart';
import 'package:daredevil/domain/services/analysis_summary_service.dart';
import 'package:daredevil/domain/services/technical_indicator_service.dart';
import 'package:daredevil/presentation/mappers/summary_localizer.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';
import 'package:daredevil/presentation/providers/data_update_epoch_provider.dart';
import 'package:daredevil/presentation/providers/stock_detail_state.dart';
import 'package:daredevil/data/loaders/stock_fundamentals_loader.dart';
import 'package:daredevil/data/loaders/stock_chip_loader.dart';

// Re-export 狀態類別供外部使用
export 'package:daredevil/presentation/providers/stock_detail_state.dart';

/// 大盤位階：只用 [asOf] 那天（含）為止的收盤（[closes] 為 oldest→newest）。
///
/// 個股摘要的訊號是分析那天的；證交所約 14:00 公布收盤後指數就是今天，
/// 個股分析要等每日更新，用到今天的收盤會拿今天的大盤配昨天的個股。
/// [closes] 還沒有 [asOf] 那天（例如那天的加權指數沒寫進 DB）時回 null，
/// 不拿前一天頂替；沒有資料日或不足 MA60 所需天數時也回 null
/// （摘要不顯示位階）。
MarketStage? marketStageAsOf(List<DatedValue>? closes, DateTime? asOf) {
  if (closes == null || asOf == null) return null;
  final day = DateContext.normalize(asOf);
  final upTo = [
    for (final p in closes)
      if (!DateContext.normalize(p.date).isAfter(day)) p,
  ];
  if (upTo.isEmpty || !DateContext.isSameDay(upTo.last.date, day)) return null;
  final stage = TechnicalIndicatorService().calculateMarketStage([
    for (final p in upTo) p.value,
  ]).stage;
  return stage == MarketStage.insufficient ? null : stage;
}

/// 摘要用的價格歷史：[asOf] 那天（含）為止、有收盤價的列（[history] 為
/// oldest→newest）。最後一筆是摘要的收盤價，當日漲跌也從這份歷史算。
///
/// 分析與理由是 [asOf] 那天算的，收盤與漲跌要用同一天的價格：頁面的價格會
/// 為了對齊法人退回前一天，讀完 [asOf] 之後才寫進 DB 的價格則比分析新。
/// [asOf] 那天這檔沒有收盤價（沒成交）時，最後一筆是之前最近一次成交。
List<DailyPriceEntry> _summaryPricesAsOf(
  List<DailyPriceEntry> history,
  DateTime asOf,
) => [
  for (final p in history)
    if (p.close != null && DateContext.isBeforeOrEqual(p.date, asOf)) p,
];

/// 產生摘要用的輸入（營收與估值除外，那兩項由基本面載入帶進來）
typedef _SummaryInputs = ({
  DailyAnalysisEntry? analysis,
  List<DailyReasonEntry> reasons,
  DailyPriceEntry? price,
  double? priceChange,
  List<DailyInstitutionalEntry> institutionalHistory,
  MarketStage? marketStage,
});

/// 一個延遲載入的區塊（基本面、董監、籌碼）：記得讀過沒、保證較新的一輪勝出
class _Section {
  _Section(this._read);

  /// 讀一輪並寫進 state。[background] 時途中不動畫面，結果到了才換；await
  /// 之後 [isLatest] 是 false（被較新一輪取代或作廢）就不寫入
  final Future<void> Function({
    required bool background,
    required bool Function() isLatest,
  })
  _read;

  /// 讀過（不論成敗）：之後資料換新時要跟著重讀
  var _requested = false;

  /// 讀完過一輪：畫面上已經有內容或錯誤訊息
  var _settled = false;

  var _generation = 0;
  late Future<void> _latest;

  /// 讀一輪，途中顯示載入中。回傳的 Future 在最新一輪完成時才完成（同
  /// [StockDetailNotifier.loadData]）
  Future<void> load() => _start(background: false);

  /// 資料換新時重讀；沒讀過的不讀
  void refresh() {
    if (_requested) unawaited(_start(background: _settled));
  }

  /// 頁面狀態釋放或重建：進行中的那一輪作廢
  void cancel() {
    _generation++;
    _settled = false;
  }

  Future<void> _start({required bool background}) async {
    _requested = true;
    final generation = ++_generation;
    bool isLatest() => generation == _generation;
    var run = _latest = _read(background: background, isLatest: isLatest);
    await run;
    if (isLatest()) _settled = true;
    while (!identical(run, _latest)) {
      run = _latest;
      await run;
    }
  }
}

// ==================================================
// 股票詳情 Notifier
// ==================================================

class StockDetailNotifier extends Notifier<StockDetailState> {
  StockDetailNotifier(this._symbol);

  final String _symbol;
  // late(非 final):build() 會因 finMindClientProvider 重建而重跑,
  // late final 會在第二次 build 拋 LateInitializationError(測試實證)
  late StockFundamentalsLoader _fundamentalsLoader;
  late StockChipLoader _chipLoader;
  var _active = true;

  /// 已經呼叫過 [loadData]（不論成敗）。build() 裡兩處據此排自動重載：
  /// 資料更新完成時，以及 build() 因 finMindClientProvider 重建而重跑、
  /// state 被清空時（同一個 instance 重跑，這個欄位保留）。
  var _hasLoadedOnce = false;

  /// 最近一次 [loadData] 產生摘要用的輸入，重產摘要（[_regenerateAiSummary]）
  /// 沿用整份；還沒載入過時為 null。
  ///
  /// 重產不從 state 讀：state 的價格是頁面對齊法人後的那筆（可能是前一天），
  /// 不是分析日那筆
  _SummaryInputs? _summaryInputs;

  /// [loadData] 的世代號：每輪載入遞增，await 之後比對，過期（已有較新的
  /// 一輪）就放棄寫入——最新的請求勝出。build() 重跑時也遞增，讓重建前
  /// 發起的載入作廢：`_active` 會在 build() 被設回 true 擋不住它們，而
  /// build() 排的自動重載是 microtask，舊一輪已排入佇列的續行會先跑。
  var _loadGeneration = 0;

  /// 最新一輪載入的 Future（[_load]，或 build() 排定的自動重載），被取代
  /// 的 [loadData] 呼叫改等它
  Future<void>? _latestLoad;

  late final _fundamentals = _Section(_readFundamentals);
  late final _insider = _Section(_readInsider);
  late final _chip = _Section(_readChip);

  @override
  StockDetailState build() {
    _active = true;
    _loadGeneration++;
    // state 會清空：重建前的個股資料不能再拿來產生摘要
    _summaryInputs = null;
    // 頁面狀態釋放與重建（build() 重跑之前）都會執行
    ref.onDispose(() {
      _active = false;
      for (final section in [_fundamentals, _insider, _chip]) {
        section.cancel();
      }
    });
    // finMindClientProvider 用 watch 而非 read(2026-07-29 審查修正):
    // 使用者更新 token 會讓該 provider 重建(watch finMindTokenProvider),舊 client 的 Dio 隨即被
    // close;read 快照會讓存活頁面(含 3 分鐘 keepAlive 窗)的 API fallback
    // 全打在死連線上、被 loader 的 catch 吞掉,症狀恰為「設了 token 還是
    // 沒資料」。watch 讓 notifier 隨 client 重建,與 repository providers
    // 的訂閱語意一致。databaseProvider/appClockProvider 從不 invalidate,
    // 維持 read。
    final finMind = ref.watch(finMindClientProvider);
    _fundamentalsLoader = StockFundamentalsLoader(
      db: ref.read(databaseProvider),
      finMind: finMind,
      clock: ref.read(appClockProvider),
    );
    _chipLoader = StockChipLoader(
      db: ref.read(databaseProvider),
      finMind: finMind,
      insiderRepo: ref.read(insiderRepositoryProvider),
      clock: ref.read(appClockProvider),
    );

    // 保活機制：3 分鐘內返回同一頁面時使用快取
    final link = ref.keepAlive();
    final timer = Timer(const Duration(minutes: ApiConfig.keepAliveMin), () {
      try {
        link.close();
      } catch (_) {
        // link 可能已在 dispose 時關閉，忽略此例外
      }
    });
    ref.onDispose(() => timer.cancel());

    // 一輪資料更新完成（dataUpdateEpoch 變動）時，載入過的頁面自動重載，
    // 載入過的區塊一起重讀。
    // 不看 state 的內容：多數股票當天沒有分析也沒有理由，價格照樣要換新。
    // 與進行中的載入重疊時由世代號保證較新的一輪勝出。
    ref.listen(dataUpdateEpochProvider, (_, _) {
      if (!_active || !_hasLoadedOnce) return;
      _reloadAll();
    });

    // 非首次 build(token 更換觸發的重建):state 即將被下方回傳值清空,
    // 排 microtask 自動重載——不排的話頁面空白到下一輪資料更新或重新進頁。
    // 登記為最新一輪，重建前發起的 loadData() 呼叫端改等這次重載完成
    if (_hasLoadedOnce) {
      _latestLoad = Future.microtask(() async {
        if (_active) await _reloadAll();
      });
    }

    return const StockDetailState();
  }

  AppDatabase get _db => ref.read(databaseProvider);
  DataSyncService get _dataSyncService => ref.read(dataSyncServiceProvider);
  MarketDataRepository get _marketRepo =>
      ref.read(marketDataRepositoryProvider);

  /// 加權指數長窗口收盤（大盤位階 MA60 用），oldest→newest，窗口以分析日
  /// [asOf] 為終點（DB 落後很久時 MA60 仍有足夠天數）；讀不到時回空（摘要
  /// 不顯示位階行）
  Future<List<DatedValue>> _loadTaiexCloses(DateTime asOf) async {
    try {
      final rows = await _db.getIndexHistoryBatch(
        [MarketIndexNames.taiex],
        days: DataFreshness.marketStageHistoryLookbackDays,
        now: asOf,
      );
      return [
        for (final r in rows[MarketIndexNames.taiex] ?? const [])
          (date: r.date, value: r.close),
      ];
    } catch (e) {
      AppLogger.warning('StockDetailNotifier', '讀取加權指數歷史失敗', e);
      return const [];
    }
  }

  /// 載入股票詳情資料。
  ///
  /// 回傳的 Future 在最新一輪完成時才完成：被較新一輪取代時改等較新那輪，
  /// 呼叫端（巡檢換股 `_swapTo`）據此判斷資料已到位再切換畫面。
  Future<void> loadData() async {
    var run = _latestLoad = _load(++_loadGeneration);
    while (true) {
      await run;
      final latest = _latestLoad;
      // 沒有更新的一輪就結束
      if (latest == null || identical(latest, run)) return;
      run = latest;
    }
  }

  /// 重讀個股資料與載入過的區塊，個股資料完成時完成。籌碼不在這裡：它要用
  /// 新的法人資料算，由 [_load] 寫入法人之後重讀
  Future<void> _reloadAll() {
    _fundamentals.refresh();
    _insider.refresh();
    return loadData();
  }

  Future<void> _load(int generation) async {
    _hasLoadedOnce = true;
    bool isCurrent() => _active && generation == _loadGeneration;
    state = state.copyWith(isLoading: true, error: null);

    try {
      final dateCtx = DateContext.withLookback(RuleParams.lookbackPrice);
      final normalizedToday = dateCtx.today;
      final startDate = dateCtx.historyStart;

      // 決定分析資料的查詢日期
      // 使用資料庫最新價格日期，確保盤前/非交易日也能顯示上次分析結果
      final latestDataDate = await _marketRepo.getLatestDataDate();
      if (!isCurrent()) return;
      final analysisDate = latestDataDate != null
          ? DateContext.normalize(latestDataDate)
          : normalizedToday;
      final instStart = normalizedToday.subtract(
        const Duration(days: InstitutionalParams.institutionalLookbackDays),
      );

      // 使用 Dart 3 Records 進行型別安全的平行載入
      final (
        stock,
        priceHistory,
        recentPrices,
        analysis,
        reasons,
        dbInstHistory,
        instMarketDates,
        isInWatchlist,
        taiexCloses,
      ) = await (
        _db.getStock(_symbol),
        _db.getPriceHistory(
          _symbol,
          startDate: startDate,
          endDate: normalizedToday,
        ),
        _db.getRecentPrices(_symbol, count: 2),
        _db.getAnalysis(_symbol, analysisDate),
        _db.getReasons(_symbol, analysisDate),
        _db.getInstitutionalHistory(
          _symbol,
          startDate: instStart,
          endDate: normalizedToday,
        ),
        _db.getInstitutionalMarketDates(
          startDate: instStart,
          endDate: normalizedToday,
        ),
        _db.isInWatchlist(_symbol),
        _loadTaiexCloses(analysisDate),
      ).wait;
      if (!isCurrent()) return;
      // 沒有列＝那天三方都是 0：這檔有成交、所屬市場當天有法人資料卻沒列的
      // 日子補 0，對齊資料日期之前先補，否則沒進出那天整頁會退回前一個有法人
      // 列的日子
      var instHistory = InstitutionalZeroFill.forSymbol(
        dbInstHistory,
        tradingDays: InstitutionalZeroFill.tradedDates(priceHistory),
        coveredDays: stock == null
            ? const <DateTime>{}
            : instMarketDates[stock.market] ?? const <DateTime>{},
        from: instStart,
        to: normalizedToday,
      );

      // 從最近價格提取最新與前一日（recentPrices 依日期降序排列）
      final latestPrice = recentPrices.isNotEmpty ? recentPrices.first : null;

      AppLogger.debug(
        'StockDetailNotifier',
        'recentPrices count=${recentPrices.length}, '
            'latest=${latestPrice?.close} (${latestPrice?.date})',
      );

      // DB 無法人資料時從 API 取得
      if (instHistory.isEmpty) {
        final apiResult = await _chipLoader.fetchInstitutionalFromApi(_symbol);
        if (!isCurrent()) return;
        instHistory = apiResult.data;
      }

      // 同步資料日期 — 找到共同最新日期
      final syncResult = _dataSyncService.synchronizeDataDates(
        priceHistory,
        instHistory,
      );
      final syncedInstHistory = syncResult.institutionalHistory;
      final dataDate = syncResult.dataDate;
      final hasDataMismatch = syncResult.hasDataMismatch;

      // 使用同步後的價格確保與 dataDate 一致
      final displayPrice = syncResult.latestPrice ?? latestPrice;

      if (hasDataMismatch) {
        AppLogger.debug(
          'StockDetailNotifier',
          'Data mismatch: using synced price '
              '${displayPrice?.close} (${displayPrice?.date}) '
              'instead of ${latestPrice?.close} (${latestPrice?.date})',
        );
      }

      // 生成 AI 智慧分析摘要。收盤與漲跌用分析日的價格，不用 displayPrice
      // （見 [_summaryPricesAsOf]）
      final summaryPrices = _summaryPricesAsOf(priceHistory, analysisDate);
      final summaryPrice = summaryPrices.lastOrNull ?? displayPrice;
      final _SummaryInputs summaryInputs = (
        analysis: analysis,
        reasons: reasons,
        price: summaryPrice,
        priceChange: PriceCalculator.calculatePriceChange(
          summaryPrices,
          summaryPrice,
        ),
        institutionalHistory: syncedInstHistory,
        marketStage: marketStageAsOf(taiexCloses, analysisDate),
      );
      final summary = _summarize(
        summaryInputs,
        revenueHistory: state.fundamentals.revenueHistory,
        latestPER: state.fundamentals.latestPER,
      );
      if (!isCurrent()) return;

      _summaryInputs = summaryInputs;

      state = state.copyWith(
        stock: stock,
        latestPrice: displayPrice,
        priceHistory: priceHistory,
        analysis: analysis,
        reasons: reasons,
        institutionalHistory: syncedInstHistory,
        aiSummary: summary,
        summaryDate: latestDataDate == null ? null : analysisDate,
        isInWatchlist: isInWatchlist,
        isLoading: false,
        dataDate: dataDate,
        hasDataMismatch: hasDataMismatch,
      );

      // 籌碼強度是用法人資料算的：法人換了就重讀重算
      _chip.refresh();
    } catch (e) {
      AppLogger.warning('StockDetailNotifier', '載入股票詳情失敗: $_symbol', e);
      if (!isCurrent()) return;
      state = state.copyWith(isLoading: false, error: ErrorDisplay.message(e));
    }
  }

  /// 關閉已有內容時的重載錯誤 banner
  void clearError() => state = state.copyWith(error: null);

  /// 切換自選股 — 同步更新全域 watchlistProvider
  ///
  /// 失敗時拋出例外（而非寫入 [state.error]，因為該欄位會觸發整頁錯誤狀態）。
  /// 呼叫端應 catch 並以 SnackBar 等輕量方式顯示錯誤。
  Future<void> toggleWatchlist() async {
    final watchlistNotifier = ref.read(watchlistProvider.notifier);
    final wasInWatchlist = state.isInWatchlist;

    if (wasInWatchlist) {
      final success = await watchlistNotifier.removeStock(_symbol);
      if (!success) {
        final msg =
            ref.read(watchlistProvider).error ?? S.watchlistRemoveFailed;
        throw StateError(msg);
      }
    } else {
      final success = await watchlistNotifier.addStock(_symbol);
      if (!success) {
        final msg = ref.read(watchlistProvider).error ?? S.watchlistAddFailed;
        throw StateError(msg);
      }
    }

    // 操作成功才更新本地狀態
    state = state.copyWith(isInWatchlist: !wasInWatchlist);
  }

  /// 載入基本面資料（營收/股利/本益比/EPS）；已經有內容、上次也沒有缺漏時
  /// 不重讀
  Future<void> loadFundamentals() async {
    if (state.loading.isLoadingFundamentals) return;

    // 只有在完全沒有錯誤且已有資料時才跳過
    // 若有 fundamentalsError 表示上次部分失敗，允許重試
    final hasSomeData =
        state.fundamentals.revenueHistory.isNotEmpty ||
        state.fundamentals.dividendSummary != null;
    if (hasSomeData && state.fundamentalsError == null) return;
    await _fundamentals.load();
  }

  Future<void> _readFundamentals({
    required bool background,
    required bool Function() isLatest,
  }) async {
    if (!background) {
      state = state.copyWith(
        isLoadingFundamentals: true,
        fundamentalsError: null,
      );
    }

    try {
      final result = await _fundamentalsLoader.loadAll(_symbol);
      if (!isLatest()) return;

      // 檢查是否所有資料源都有拿到資料
      // loadAll() 只有被限流會拋出，其餘失敗在內部接住，回傳讀得到的部分
      // 或空資料
      // 若有缺漏項目則標記 fundamentalsError 讓下次允許重試
      // 股利資料不完整是摘要裡的「建置中」，不是缺漏：只有讀取失敗（null）
      // 才列入，避免頁首紅字與無效的重試
      //
      // 先前讀到過、這一輪沒讀到的留著先前的：資料更新完成會自動重讀，一時
      // 連不上不能讓畫面上的內容自己消失。訊息寫明哪幾項是先前的
      final previous = state.fundamentals;
      // 只讀到資料庫那幾個月、比先前的短，也算沒讀到
      final revenueRead =
          result.revenueData.isNotEmpty &&
          !(result.revenueIncomplete &&
              result.revenueData.length < previous.revenueHistory.length);
      final quarterRead = result.quarterMetrics.isNotEmpty;
      // 沒讀到的項目 → 先前有沒有讀到過
      final missingParts = {
        if (!revenueRead) '營收': previous.revenueHistory.isNotEmpty,
        if (result.epsData.isEmpty) '每股盈餘': previous.epsHistory.isNotEmpty,
        if (result.dividendSummary == null)
          '股利': previous.dividendSummary != null,
        if (result.latestPER == null) '估值': previous.latestPER != null,
        if (!quarterRead && previous.latestQuarterMetrics.isNotEmpty)
          '獲利能力': true,
      };
      final keptParts = [
        for (final MapEntry(key: name, value: kept) in missingParts.entries)
          if (kept) name,
      ];
      final partialError = missingParts.isEmpty
          ? null
          : '部分基本面資料暫無法取得（${missingParts.keys.join('、')}）'
                '${keptParts.isEmpty ? '' : '，${keptParts.join('、')}顯示的是先前讀到的內容'}';

      final revenueHistory = revenueRead
          ? result.revenueData
          : previous.revenueHistory;
      final latestPER = result.latestPER ?? previous.latestPER;
      state = state.copyWith(
        revenueHistory: revenueHistory,
        dividendSummary: result.dividendSummary ?? previous.dividendSummary,
        latestPER: latestPER,
        epsHistory: result.epsData.isNotEmpty
            ? result.epsData
            : previous.epsHistory,
        // 季度指標與它的兩個季別是同一輪讀到的，一起換或一起留
        latestQuarterMetrics: quarterRead
            ? result.quarterMetrics
            : previous.latestQuarterMetrics,
        latestQuarterDate: quarterRead
            ? result.quarterDate
            : previous.latestQuarterDate,
        roeQuarterDate: quarterRead
            ? result.roeQuarterDate
            : previous.roeQuarterDate,
        isLoadingFundamentals: false,
        fundamentalsError: partialError,
      );

      // 基本面載入後重新生成 AI 摘要（含營收/估值資料）
      _regenerateAiSummary(revenueData: revenueHistory, latestPER: latestPER);
    } catch (e) {
      AppLogger.warning('StockDetailNotifier', '載入基本面資料失敗: $_symbol', e);
      if (!isLatest()) return;
      state = state.copyWith(
        isLoadingFundamentals: false,
        fundamentalsError: ErrorDisplay.message(e),
      );
    }
  }

  /// 載入董監持股資料與內部人轉讓記錄；已經有內容、上次也沒有失敗時不重讀
  Future<void> loadInsiderData() async {
    if (state.loading.isLoadingInsider) return;
    // insiderHistory 只有 [_readInsider] 寫（籌碼分頁那份是
    // recentInsiderHoldings），有內容就是這裡載入過。讀到 0 筆時下次呼叫會
    // 再讀一次
    if (state.chip.insiderHistory.isNotEmpty && state.insiderError == null) {
      return;
    }
    await _insider.load();
  }

  Future<void> _readInsider({
    required bool background,
    required bool Function() isLatest,
  }) async {
    if (!background) {
      state = state.copyWith(isLoadingInsider: true, insiderError: null);
    }
    try {
      final (insiderHistory, transfers) = await (
        _chipLoader.loadInsiderFromDb(_symbol),
        _db.getRecentTransfers(_symbol),
      ).wait;
      if (!isLatest()) return;
      state = state.copyWith(
        insiderHistory: insiderHistory,
        insiderTransfers: transfers,
        isLoadingInsider: false,
        insiderError: null,
      );
    } catch (e) {
      AppLogger.warning('StockDetailNotifier', '載入內部人資料失敗: $_symbol', e);
      if (!isLatest()) return;
      state = state.copyWith(
        isLoadingInsider: false,
        insiderError: ErrorDisplay.message(e),
      );
    }
  }

  /// 載入完整籌碼分析資料；已經有內容、上次也沒有失敗時不重讀
  Future<void> loadChipData() async {
    if (state.loading.isLoadingChip) return;
    if (state.chip.chipStrength != null && state.chipError == null) return;
    await _chip.load();
  }

  /// 籌碼強度用 state 裡的法人資料算
  Future<void> _readChip({
    required bool background,
    required bool Function() isLatest,
  }) async {
    if (!background) {
      state = state.copyWith(isLoadingChip: true, chipError: null);
    }

    try {
      final result = await _chipLoader.loadAllChipData(
        _symbol,
        existingInstitutional: state.chip.institutionalHistory,
      );
      if (!isLatest()) return;

      state = state.copyWith(
        dayTradingHistory: result.dayTrading,
        shareholdingHistory: result.shareholding,
        marginTradingHistory: result.marginTrading,
        holdingDistribution: result.holdingDist,
        recentInsiderHoldings: result.insider,
        chipStrength: result.strength,
        isLoadingChip: false,
        chipError: null,
      );
    } catch (e) {
      AppLogger.warning('StockDetailNotifier', '載入籌碼分析資料失敗: $_symbol', e);
      if (!isLatest()) return;
      state = state.copyWith(
        isLoadingChip: false,
        chipError: ErrorDisplay.message(e),
      );
    }
  }

  /// 重新生成 AI 智慧分析摘要（含營收/估值資料）。個股資料還沒載入過時不產生：
  /// [loadData] 完成時會帶著已載入的營收與估值一起算
  void _regenerateAiSummary({
    required List<FinMindRevenue> revenueData,
    required FinMindPER? latestPER,
  }) {
    final inputs = _summaryInputs;
    if (inputs == null) return;
    state = state.copyWith(
      aiSummary: _summarize(
        inputs,
        revenueHistory: revenueData,
        latestPER: latestPER,
      ),
    );
  }

  /// horizon 固定 short（選擇器已於 2026-06 移除）
  StockSummary _summarize(
    _SummaryInputs inputs, {
    required List<FinMindRevenue> revenueHistory,
    required FinMindPER? latestPER,
  }) => const SummaryLocalizer().localize(
    const AnalysisSummaryService().generate(
      analysis: inputs.analysis,
      reasons: inputs.reasons,
      latestPrice: inputs.price,
      priceChange: inputs.priceChange,
      institutionalHistory: inputs.institutionalHistory,
      revenueHistory: revenueHistory,
      latestPER: latestPER,
      horizon: Horizon.short,
      marketStage: inputs.marketStage,
    ),
  );
}

/// 股票詳情 Provider family
/// 使用 autoDispose + keepAlive 組合：
/// - autoDispose: 無訂閱者時觸發清理
/// - keepAlive: 保留 ApiConfig.keepAliveMin（3 分鐘）快取，改善列表↔詳情
///   切換體驗
final stockDetailProvider = NotifierProvider.autoDispose
    .family<StockDetailNotifier, StockDetailState, String>(
      StockDetailNotifier.new,
    );

/// 主要規則準確度摘要文字 Provider
///
/// 取得股票的主要觸發規則，並返回其準確度摘要文字。
/// 例如：「命中率 65%，平均 5 日報酬 +2.3%」
final primaryRuleAccuracySummaryProvider = FutureProvider.family
    .autoDispose<String?, String>((ref, symbol) async {
      final state = ref.watch(stockDetailProvider(symbol));
      if (state.reasons.isEmpty) return null;

      // 取得主要規則（rank = 1）
      final primaryReason = state.reasons.firstWhere(
        (r) => r.rank == 1,
        orElse: () => state.reasons.first,
      );

      final service = ref.watch(ruleAccuracyServiceProvider);
      return service.getRuleSummaryText(primaryReason.reasonType);
    });
