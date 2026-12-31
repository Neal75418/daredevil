import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:daredevil/core/constants/calibrated_scores/horizon.dart';
import 'package:daredevil/core/l10n/app_strings.dart';
import 'package:daredevil/core/constants/pagination.dart';
import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/error_display.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/domain/services/price_calculator.dart';
import 'package:daredevil/core/utils/sentinel.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/cached_accessor.dart';
import 'package:daredevil/data/repositories/analysis_repository.dart';
import 'package:daredevil/data/repositories/market_data_repository.dart';
import 'package:daredevil/domain/models/scan_models.dart';
import 'package:daredevil/domain/services/data_sync_service.dart';
import 'package:daredevil/domain/services/scan_filter_service.dart';
import 'package:daredevil/presentation/providers/data_update_epoch_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';
import 'package:daredevil/core/utils/device_time.dart';

// Re-export（向後相容）
export 'package:daredevil/domain/models/scan_models.dart';

// ==================================================
// 掃描狀態
// ==================================================

/// 掃描畫面狀態
class ScanState {
  const ScanState({
    /// 篩選/排序後的顯示清單
    this.stocks = const [],
    this.filter = ScanFilter.all,
    this.sort = ScanSort.rs60Desc,
    this.industryFilter,
    this.industries = const [],
    this.dataDate,
    this.isLoading = false,
    this.isFiltering = false,
    this.isLoadingMore = false,
    this.hasMore = true,
    this.totalCount = 0,
    this.totalAnalyzedCount = 0,
    this.tradeableUniverseCount = 0,
    this.observations = const [],
    this.institutionalPendingMarkets = const {},
    this.error,
  });

  final List<ScanStockItem> stocks;
  final ScanFilter filter;
  final ScanSort sort;

  /// 目前選擇的產業篩選（null 表示不限產業）
  final String? industryFilter;

  /// 所有可選產業列表
  final List<String> industries;

  /// 目前顯示的資料實際日期
  final DateTime? dataDate;

  /// 首次載入或 pull-to-refresh
  final bool isLoading;

  /// 篩選器/排序切換中（輕量 loading，不顯示全骨架）
  final bool isFiltering;

  /// 是否正在載入更多項目（無限捲動）
  final bool isLoadingMore;

  /// 是否還有更多項目可載入
  final bool hasMore;

  /// 有沒有套用訊號或產業篩選
  bool get hasActiveFilter =>
      filter != ScanFilter.all || industryFilter != null;

  /// 符合目前篩選條件的項目總數
  final int totalCount;

  /// 今日已掃描（分析）的項目總數
  final int totalAnalyzedCount;

  /// 今日「可交易池」股數（過流動性門檻）。供覆蓋透明度 funnel：
  /// 「自 [tradeableUniverseCount] 檔可交易股篩出 [totalAnalyzedCount] 檔有訊號」，
  /// 讓使用者知道清單是訊號子集、非全市場。
  final int tradeableUniverseCount;

  /// 「觀察區」（接近觸發、score 落在 [observation, signal) 區間）裡符合目前篩選
  /// 條件的全部，排序同 [stocks]。
  final List<ScanStockItem> observations;

  /// 清單的分析日裡，法人還沒到的市場（`MarketCode`）；那些市場的法人買賣
  /// 訊號還不完整。沒有任何分析時為空集合
  final Set<String> institutionalPendingMarkets;

  final String? error;

  ScanState copyWith({
    List<ScanStockItem>? stocks,
    ScanFilter? filter,
    ScanSort? sort,
    String? industryFilter,
    bool clearIndustryFilter = false,
    List<String>? industries,
    DateTime? dataDate,
    bool? isLoading,
    bool? isFiltering,
    bool? isLoadingMore,
    bool? hasMore,
    int? totalCount,
    int? totalAnalyzedCount,
    int? tradeableUniverseCount,
    List<ScanStockItem>? observations,
    Set<String>? institutionalPendingMarkets,
    Object? error = sentinel,
  }) {
    return ScanState(
      stocks: stocks ?? this.stocks,
      filter: filter ?? this.filter,
      sort: sort ?? this.sort,
      industryFilter: clearIndustryFilter
          ? null
          : (industryFilter ?? this.industryFilter),
      industries: industries ?? this.industries,
      dataDate: dataDate ?? this.dataDate,
      isLoading: isLoading ?? this.isLoading,
      isFiltering: isFiltering ?? this.isFiltering,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      hasMore: hasMore ?? this.hasMore,
      totalCount: totalCount ?? this.totalCount,
      totalAnalyzedCount: totalAnalyzedCount ?? this.totalAnalyzedCount,
      tradeableUniverseCount:
          tradeableUniverseCount ?? this.tradeableUniverseCount,
      observations: observations ?? this.observations,
      institutionalPendingMarkets:
          institutionalPendingMarkets ?? this.institutionalPendingMarkets,
      error: error == sentinel ? this.error : error as String?,
    );
  }
}

/// 一次整頁載入讀到的全部資料。整份讀完才換上，之後不改——除了 [reasons] 與
/// [symbolsByIndustry]：切換條件時才讀、記在自己這一份裡，所以晚回來的不會混進
/// 後來那一份
class _ScanData {
  _ScanData({
    required this.dateCtx,
    required this.signals,
    required this.ret60,
    required this.priceChanges,
    required this.watchlistSymbols,
    required this.dataDate,
    required this.industries,
    required this.tradeableUniverseCount,
    required this.institutionalPendingMarkets,
    required this.observations,
    required this.observationItems,
  });

  final DateContext dateCtx;

  /// 主清單、觀察區的全部（還沒篩選、排序）
  final List<DailyAnalysisEntry> signals;
  final List<DailyAnalysisEntry> observations;

  /// 觀察區每一檔的卡片內容。檔數少（量過最多 53）、不分頁，整批先讀好
  final Map<String, ScanStockItem> observationItems;

  /// 排序用：60 日報酬、漲跌幅
  final Map<String, double> ret60;
  final Map<String, double> priceChanges;

  /// 讀取當下的自選
  final Set<String> watchlistSymbols;

  // 以下同 [ScanState] 的同名欄位
  final DateTime? dataDate;
  final List<String> industries;
  final int tradeableUniverseCount;
  final Set<String> institutionalPendingMarkets;

  /// [signals] 與 [observations] 的訊號原因；null＝還沒讀
  Map<String, List<DailyReasonEntry>>? reasons;

  /// 產業 → 代號
  final symbolsByIndustry = <String, Set<String>>{};
}

// ==================================================
// 掃描 Notifier
// ==================================================

/// 三樣東西分開放，各自整份換掉，不在讀取途中改：
///
/// - 選的條件（篩選、排序、產業）只在 [state]，一按就換
/// - 讀到的資料 [_data]：整頁載入讀完才換
/// - 畫面上的清單 [_view]：跟第一頁與標頭同時換，只在 [_showFirstPage]；
///   切換條件時先清空
///
/// 整頁載入途中切換條件不會作廢那次載入：先用手上的資料排，讀完再用新的資料照
/// 當下的條件排。
class ScanNotifier extends Notifier<ScanState> {
  var _active = true;

  @override
  ScanState build() {
    _active = true;
    ref.onDispose(() => _active = false);

    // 監聽 watchlistProvider 變更，同步自選狀態
    ref.listen(
      watchlistProvider.select((s) => s.watchedSymbols),
      (prev, next) => _syncWatchlistSymbols(next),
    );

    // M6 fix：runUpdate 完成後會 bump dataUpdateEpoch；scan 畫面開著時
    // 自動 reload 拿到新 analysis / reason，否則使用者需要手動關閉再開
    // 才能看到新資料（背景 BackgroundUpdateService 觸發更新時尤其無感）。
    ref.listen(dataUpdateEpochProvider, (_, _) {
      if (!_active) return;
      loadData();
    });

    return const ScanState();
  }

  AppDatabase get _db => ref.read(databaseProvider);
  CachedDatabaseAccessor get _cachedDb => ref.read(cachedDbProvider);
  DataSyncService get _dataSyncService => ref.read(dataSyncServiceProvider);
  AnalysisRepository get _analysisRepo => ref.read(analysisRepositoryProvider);
  MarketDataRepository get _marketRepo =>
      ref.read(marketDataRepositoryProvider);

  static const _service = ScanFilterService();

  /// 產業列表跨 instance 快取（極少變動，僅 stock_master 更新時改變）。
  ///
  /// ## 已知限制（架構 review LOW state）
  ///
  /// 用 static 跨 ProviderContainer instance 共享，hermetic widget test
  /// 容易看到上次 test 殘留（test 用獨立 container 但 static 不歸零）。
  /// 解法：test 在 `setUp` 呼叫 [resetStaticIndustryCacheForTesting]。
  ///
  /// 對 production 行為無影響，只在 test 並行/順序敏感時需要注意。
  static List<String>? _staticCachedIndustries;
  static DateTime? _industryCacheTime;
  static const _industryCacheTtl = Duration(minutes: 5);

  /// Test helper：重置跨 instance 的產業列表 cache。
  @visibleForTesting
  static void resetStaticIndustryCacheForTesting() {
    _staticCachedIndustries = null;
    _industryCacheTime = null;
  }

  /// 最近一次讀完的資料；null＝還沒讀成功過
  _ScanData? _data;

  /// 畫面上這份清單的完整結果（已篩選、排序）與它來自哪一份資料；null＝切換中，
  /// 或還沒有清單
  ({_ScanData data, List<DailyAnalysisEntry> entries})? _view;

  /// 整頁載入、換清單各自的序號：後來的開始之後，先前的回來就丟掉
  int _loadSeq = 0;
  int _viewSeq = 0;

  /// 最近一次整頁載入還在讀資料
  bool _isReadingData = false;

  Set<String> _watchlistSymbols = {};

  /// [_watchlistSymbols] 每改一次就加一
  int _watchlistRevision = 0;

  /// 掃描頁固定用長線（60D）鏡頭：scoreLong 過濾 / 排序 / 顯示。
  ///
  /// 為什麼定死 long：實證 edge 在 60D（高分→報酬 spread +6.3% 單調），5D 接近
  /// 雜訊（+0.8%）；且設 horizon 的全域開關已於 2026-06-19 被 3-tab Mode UI 取代、
  /// 無 UI 可切 → 掃描頁直接用有 edge 的 60D。
  static const Horizon _horizon = Horizon.long;

  /// 清除錯誤狀態
  void clearError() => state = state.copyWith(error: null);

  /// 整頁載入：讀資料，再照目前的條件顯示第一頁
  Future<void> loadData() async {
    final seq = ++_loadSeq;
    final watchlistRevision = _watchlistRevision;
    _isReadingData = true;
    state = state.copyWith(isLoading: true, error: null);

    final _ScanData data;
    try {
      data = await _readData();
    } catch (e, s) {
      if (!_active) return;
      AppLogger.error('ScanNotifier', '載入資料失敗', e, s);
      if (seq != _loadSeq) return;
      _isReadingData = false;
      state = state.copyWith(isLoading: false, error: ErrorDisplay.message(e));
      return;
    }
    if (!_active || seq != _loadSeq) return;

    _isReadingData = false;
    _data = data;
    // 讀取期間按過星號的話，以按過的為準
    if (watchlistRevision == _watchlistRevision) {
      _watchlistSymbols = {...data.watchlistSymbols};
    }
    await _showFirstPage(data);
  }

  /// 讀一整份資料。只回傳、不改任何欄位：讀到一半可能已經有後來的載入
  Future<_ScanData> _readData() async {
    // 智慧回退：找到最近有資料的日期（統一由 Repository 處理日期正規化）
    final (:targetDate, :analyses) = await _analysisRepo.findLatestAnalyses(
      horizon: _horizon,
    );
    final dateCtx = DateContext.forDate(targetDate);

    // 掃描頁固定長線。daily_analysis 持久化門檻已降到 observationScoreThreshold
    // 供「觀察區」用，故 scoreLong>0 不再等於「訊號」。依持久化分層：
    // - 主清單（訊號）：scoreLong>0 且 max(short,long) ≥ minScoreThreshold
    //   （= 門檻調整前的 universe，主清單行為不變）
    // - 觀察區（接近觸發）：scoreLong>0 且 max(short,long) 落在 [observation, signal)
    // 風控可見層(2026-08-05 更名):雙 0 落庫股=純空方+MA 穿越豁免
    // 兩族群(語意見 isScanRiskVisible),都須進主池供 BREAK_*/
    // RECLAIM_* 篩選器發現。
    final signals = analyses
        .where(
          (a) => (a.scoreLong > 0 && isScanSignal(a)) || isScanRiskVisible(a),
        )
        .toList();
    final observations = analyses
        .where((a) => a.scoreLong > 0 && isScanObservation(a))
        .toList();

    // 取得實際資料日期供顯示
    final latestPriceDate = await _marketRepo.getLatestDataDate();
    final latestInstDate = await _marketRepo.getLatestInstitutionalDate();
    final dataDate = _dataSyncService.getDisplayDataDate(
      latestPriceDate,
      latestInstDate,
    );

    // 覆蓋透明度 funnel 的分母：當日「可交易池」股數（過流動性門檻）
    final tradeableUniverse = await _db.getTradeableUniverseCount(targetDate);

    // 看清單的分析日，不是上面的 dataDate（價格可能已經到隔天）。沒有任何
    // 分析時不查：全新安裝的空狀態不該說法人未到
    final institutionalPending = analyses.isEmpty
        ? const <String>{}
        : await _db.getInstitutionalPendingMarkets(targetDate);

    // 載入產業列表（使用 static 快取 + TTL）
    final now = DeviceTime.now();
    final cacheExpired =
        _industryCacheTime == null ||
        now.difference(_industryCacheTime!) > _industryCacheTtl;
    final industries = (!cacheExpired && _staticCachedIndustries != null)
        ? _staticCachedIndustries!
        : await _db.getDistinctIndustries();
    _staticCachedIndustries = industries;
    _industryCacheTime = now;

    // 排序 metrics：60D RS（rs60Desc 預設排序）與漲跌幅（priceChange 排序）。
    // 95 日曆日 ≈ 65 交易日，足夠 60D 報酬 + 連假 margin。
    var ret60 = const <String, double>{};
    var priceChanges = const <String, double>{};
    final sortSymbols = [
      for (final a in [...signals, ...observations]) a.symbol,
    ];
    if (sortSymbols.isNotEmpty) {
      final histories = await _db.getPriceHistoryBatch(
        sortSymbols,
        startDate: targetDate.subtract(const Duration(days: 95)),
        endDate: targetDate,
      );
      final latestPrices = await _db.getLatestPricesBatch(sortSymbols);
      ret60 = {
        for (final s in sortSymbols) s: ?PriceCalculator.ret60d(histories[s]),
      };
      final changes = PriceCalculator.calculatePriceChangesBatch(
        histories,
        latestPrices,
      );
      priceChanges = {for (final e in changes.entries) e.key: ?e.value};
    }

    final watchlist = await _db.getWatchlist();

    return _ScanData(
      dateCtx: dateCtx,
      signals: signals,
      ret60: ret60,
      priceChanges: priceChanges,
      watchlistSymbols: {for (final w in watchlist) w.symbol},
      dataDate: dataDate,
      industries: industries,
      tradeableUniverseCount: tradeableUniverse,
      institutionalPendingMarkets: institutionalPending,
      observations: observations,
      observationItems: {
        for (final s in await _loadItems(dateCtx, observations)) s.symbol: s,
      },
    );
  }

  /// [seq] 那次開始之後沒有再換過清單
  bool _isCurrentView(int seq) => _active && seq == _viewSeq;

  /// 用 [data] 照目前的條件排出清單、讀第一頁，連同標頭一次換上
  Future<void> _showFirstPage(_ScanData data) async {
    final seq = ++_viewSeq;
    final ScanState(:filter, :sort, industryFilter: industry) = state;

    try {
      final reasons = filter == ScanFilter.all
          ? const <String, List<DailyReasonEntry>>{}
          : data.reasons ??= await _cachedDb.getReasonsBatch([
              for (final a in [...data.signals, ...data.observations]) a.symbol,
            ], data.dateCtx.today);
      final industrySymbols = industry == null
          ? null
          : data.symbolsByIndustry[industry] ??= await _db.getSymbolsByIndustry(
              industry,
            );
      List<DailyAnalysisEntry> matching(List<DailyAnalysisEntry> analyses) =>
          _applyFilterAndSort(
            analyses,
            data,
            filter: filter,
            sort: sort,
            reasons: reasons,
            industrySymbols: industrySymbols,
          );
      final entries = matching(data.signals);
      final firstPage = await _loadItems(data.dateCtx, entries.take(kPageSize));
      if (!_isCurrentView(seq)) return;

      _view = (data: data, entries: entries);
      state = state.copyWith(
        stocks: _withStars(firstPage),
        industries: data.industries,
        dataDate: data.dataDate,
        isLoading: _isReadingData,
        isFiltering: false,
        isLoadingMore: false,
        hasMore: entries.length > kPageSize,
        totalCount: entries.length,
        totalAnalyzedCount: data.signals.length,
        tradeableUniverseCount: data.tradeableUniverseCount,
        observations: _withStars([
          for (final a in matching(data.observations))
            data.observationItems[a.symbol]!,
        ]),
        institutionalPendingMarkets: data.institutionalPendingMarkets,
      );
    } catch (e) {
      if (!_isCurrentView(seq)) return;
      AppLogger.warning('ScanNotifier', '載入第一頁失敗', e);
      // 整頁載入還在讀資料的話，讀完會再顯示一次：由那次收尾，不先顯示錯誤
      state = state.copyWith(
        isLoading: _isReadingData,
        isFiltering: false,
        isLoadingMore: false,
        error: _isReadingData ? state.error : ErrorDisplay.message(e),
      );
    }
  }

  /// 載入更多項目（無限捲動）
  Future<void> loadMore() async {
    final view = _view;
    // 整頁載入中不讀下一頁：讀回來時清單多半已經換成新的
    if (view == null || state.isLoading) return;
    if (state.isLoadingMore || !state.hasMore) return;

    final seq = _viewSeq;
    final shown = state.stocks.length;
    state = state.copyWith(isLoadingMore: true);

    try {
      final items = await _loadItems(
        view.data.dateCtx,
        view.entries.skip(shown).take(kPageSize),
      );
      // 清單已經換掉：不接上去，載入中的標記由換清單的那次清
      if (!_isCurrentView(seq)) return;

      state = state.copyWith(
        stocks: [...state.stocks, ..._withStars(items)],
        isLoadingMore: false,
        hasMore: shown + items.length < view.entries.length,
      );
    } catch (e) {
      if (!_isCurrentView(seq)) return;
      AppLogger.warning('ScanNotifier', '載入更多失敗', e);
      // 整頁載入在途中開始的話，同 [_showFirstPage]：由那次收尾
      state = state.copyWith(
        isLoadingMore: false,
        error: _isReadingData ? state.error : ErrorDisplay.message(e),
      );
    }
  }

  /// 設定篩選條件
  Future<void> setFilter(ScanFilter filter) async {
    if (filter == state.filter) return;
    await _switchTo(state.copyWith(filter: filter));
  }

  /// 設定產業篩選
  Future<void> setIndustryFilter(String? industry) async {
    if (industry == state.industryFilter) return;
    await _switchTo(
      state.copyWith(
        industryFilter: industry,
        clearIndustryFilter: industry == null,
      ),
    );
  }

  /// 設定排序
  void setSort(ScanSort sort) {
    if (sort == state.sort) return;
    unawaited(_switchTo(state.copyWith(sort: sort)));
  }

  /// 換成 [selected] 的條件，重新顯示第一頁
  Future<void> _switchTo(ScanState selected) async {
    final data = _data;
    if (data == null) {
      state = selected;
      // 第一次載入還在讀：讀完會照這裡換好的條件顯示。上一次載入失敗：再讀一次
      if (!_isReadingData) await loadData();
      return;
    }

    _view = null;
    // 切換用 isFiltering（輕量 indicator），不設 isLoading（整頁骨架）；整頁重新載入
    // 還在跑時清單是空的，仍會是骨架。上一次留下的錯誤一起清掉：清單空的時候錯誤排
    // 在切換中的前面顯示
    state = selected.copyWith(
      isFiltering: true,
      isLoadingMore: false,
      stocks: [],
      observations: [],
      error: null,
    );
    await _showFirstPage(data);
  }

  /// 把 [analyses]（主清單或觀察區）篩選 + 排序
  ///
  /// **兩者必須綁在一起**：`applyFilter` 回傳新 list、`applySort` 是就地排序，
  /// 所以每一次重新篩選都會丟掉上一次的排序。曾有 3 個呼叫點、其中
  /// `setIndustryFilter` 漏了補排序，清單無聲落回 DAO 的 `ORDER BY score DESC`
  /// ——而排序籤仍顯示使用者選的鍵（2026-08-28 實測 422 檔主清單下 top-20
  /// 只剩 2 檔重疊、中位排名位移 103 名）。
  /// 合併為單一入口後，新增呼叫點繞不過排序；守門見
  /// `scan_filter_sort_coupling_guard_test.dart`。
  List<DailyAnalysisEntry> _applyFilterAndSort(
    List<DailyAnalysisEntry> analyses,
    _ScanData data, {
    required ScanFilter filter,
    required ScanSort sort,
    required Map<String, List<DailyReasonEntry>> reasons,
    required Set<String>? industrySymbols,
  }) {
    final entries = _service.applyFilter(
      allAnalyses: analyses,
      filter: filter,
      allReasons: reasons,
      industrySymbols: industrySymbols,
    );
    _service.applySort(
      entries,
      sort,
      horizon: _horizon,
      ret60: data.ret60,
      priceChanges: data.priceChanges,
    );
    return entries;
  }

  /// 載入一批分析的詳細股票資料
  Future<List<ScanStockItem>> _loadItems(
    DateContext dateCtx,
    Iterable<DailyAnalysisEntry> analyses,
  ) => _service.buildStockItems(
    analyses: analyses.toList(),
    dateCtx: dateCtx,
    cachedDb: _cachedDb,
    watchlistSymbols: _watchlistSymbols,
    horizon: _horizon,
  );

  /// 星號照現在的自選標：讀取期間可能按過星號，讀到的是按之前的
  List<ScanStockItem> _withStars(List<ScanStockItem> items) => [
    for (final s in items)
      s.isInWatchlist == _watchlistSymbols.contains(s.symbol)
          ? s
          : s.copyWith(isInWatchlist: !s.isInWatchlist),
  ];

  /// 從 watchlistProvider 同步自選清單狀態到 scan 畫面
  void _syncWatchlistSymbols(Set<String> symbols) {
    // 複本必要(2026-08-15 終審 must-fix):傳入的是 WatchlistState 的
    // watchedSymbols 快取本尊(unmodifiable),而 toggleWatchlist 會就地
    // add/remove——直接持有會 mutate 共享實例、且 identity 不變導致
    // select 永不再 emit(正是 select 修復要根治的失效模式的鏡像)
    _watchlistSymbols = {...symbols};
    _watchlistRevision++;
    state = state.copyWith(
      stocks: _withStars(state.stocks),
      observations: _withStars(state.observations),
    );
  }

  /// Toggle watchlist for a stock — 透過 watchlistProvider 同步全域狀態
  Future<void> toggleWatchlist(String symbol) async {
    final isInWatchlist = _watchlistSymbols.contains(symbol);
    final watchlistNotifier = ref.read(watchlistProvider.notifier);

    try {
      if (isInWatchlist) {
        final success = await watchlistNotifier.removeStock(symbol);
        if (!success) {
          final msg =
              ref.read(watchlistProvider).error ?? S.watchlistRemoveFailed;
          throw StateError(msg);
        }
        _watchlistSymbols.remove(symbol);
      } else {
        final success = await watchlistNotifier.addStock(symbol);
        if (!success) {
          final msg = ref.read(watchlistProvider).error ?? S.watchlistAddFailed;
          throw StateError(msg);
        }
        _watchlistSymbols.add(symbol);
      }

      _watchlistRevision++;

      state = state.copyWith(
        stocks: _withStars(state.stocks),
        observations: _withStars(state.observations),
        error: null,
      );
    } catch (e) {
      AppLogger.warning('ScanNotifier', '切換自選股失敗: $symbol', e);
      state = state.copyWith(error: ErrorDisplay.message(e));
    }
  }
}

/// 掃描畫面狀態 Provider
final scanProvider = NotifierProvider<ScanNotifier, ScanState>(
  ScanNotifier.new,
);

/// 成立訊號層：任一 horizon ≥ [RuleParams.minScoreThreshold]（與持久化口徑一致）。
@visibleForTesting
bool isScanSignal(DailyAnalysisEntry a) =>
    a.scoreShort >= RuleParams.minScoreThreshold ||
    a.scoreLong >= RuleParams.minScoreThreshold;

/// 風控可見層(2026-08-05 複審更名,原 isScanBearish):雙 horizon 皆 0
/// 的落庫股涵蓋**兩個族群**,不再等價於「純空方」——
/// 1. 純空方:只靠負分訊號過 |raw|≥8 門檻(2026-07-31 起)
/// 2. MA 穿越豁免:|raw|<8 但帶站回/跌破訊號(2026-08-03 起,可能
///    含站回月線等**多方**事件)
/// 兩者都必須進主池,BREAK_*/RECLAIM_* 篩選器才撈得到(banner 之外
/// 的第二條風控發現管道);但**不得**把這個指紋當「空方」語意使用。
@visibleForTesting
bool isScanRiskVisible(DailyAnalysisEntry a) =>
    a.scoreShort == 0 && a.scoreLong == 0;

/// 觀察層（接近觸發）：未達訊號、但任一 horizon ≥ [RuleParams.observationScoreThreshold]。
@visibleForTesting
bool isScanObservation(DailyAnalysisEntry a) =>
    !isScanSignal(a) &&
    (a.scoreShort >= RuleParams.observationScoreThreshold ||
        a.scoreLong >= RuleParams.observationScoreThreshold);
