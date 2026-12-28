import 'package:meta/meta.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:daredevil/core/constants/market_index_names.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/models/extensions/dto_extensions.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';

/// 大盤指數歷史同步器
///
/// 從 TWSE MI_INDEX API 取得指數資料，篩選 Dashboard 重點指數後寫入 MarketIndex 表。
/// 供大盤總覽走勢圖與大盤位階（MA20/MA60 乖離）使用；含息報酬指數（TWSE
/// MFI94U）供 Hero 的股息貢獻徽章使用。
///
/// - [sync] 同步當日資料，資料不足時自動觸發 [backfill]；同步後一律嘗試
///   [backfillDeepHistory]（fail-safe，見其 doc）。
/// - [backfill] 回補近 45 天歷史，確保走勢圖至少有 ~20 個交易日的資料點。
/// - [backfillDeepHistory] 分批回補至 ~370 天（~250 交易日）深度，解鎖
///   大盤位階所需的 MA60（60 交易日）長窗——DB 清空後只剩近期 API 回應窗
///   （~42 天），不足 MA60，且僅靠每日累積需近一年才能自然補齊。
/// - [backfillTpexIndexHistory] 櫃買指數同深度回補（櫃買中心月查詢，一個月
///   一個請求）。
///
/// ## 已知邊界：深度回補內部缺口不重訪（設計接受，非缺陷）
///
/// [backfillDeepHistory] 由新至舊單向走訪，單日遇空回應或例外時僅跳過該日、
/// 不中斷整體回補（見 [_fetchAndUpsertDates] 的「其餘例外」分支）。下次執行
/// 時的起點是 DB 現有最舊 [MarketIndexNames.taiex] 列（「最早錨點」），只會
/// 繼續往比錨點更舊的方向走——錨點以內（比錨點新）曾被跳過的日期不會被
/// 重新嘗試，除非 DB 整表清空重建（如 schema fingerprint 不符觸發的全清；
/// `market_index` 不在 `AppDatabase._userInputTableNames` whitelist 內）。
///
/// 對真正休市日（本就無資料可補）此行為正確；但對開發中一次性 API 失敗
/// （單次逾時、偶發 5xx 等），會在指數歷史留下永久小洞。此為可接受的邊界：
/// MA20/MA60 乖離計算基於 DB 現有列本身，並非強制要求連續交易日窗，少數
/// 缺口不影響代表性。
class MarketIndexSyncer {
  const MarketIndexSyncer({
    required AppDatabase database,
    required TwseClient twseClient,
    TpexClient? tpexClient,
    AppClock clock = const SystemClock(),
    Duration requestDelay = const Duration(
      milliseconds: ApiConfig.syncerBatchDelayMs,
    ),
  }) : _db = database,
       _twse = twseClient,
       _tpex = tpexClient,
       _clock = clock,
       _requestDelay = requestDelay;

  final AppDatabase _db;
  final TwseClient _twse;
  final TpexClient? _tpex;
  final AppClock _clock;

  /// DB 中指數筆數低於此值時，自動觸發回補
  ///
  /// 只需 ~20 個交易日供 Dashboard 走勢圖。曾為「相對強度 RS」拉到 200（~1 年深度），
  /// 但 RS 已驗證無 edge 取消，且 200 會在 force re-sync 觸發 365 天逐日 TWSE 回補
  /// burst → 撞 TWSE 反爬限流（redirect loop）→ 中止同步。已回退。
  static const _backfillThreshold = 20;

  /// 回補天數（日曆天，包含非交易日）。45 ≈ ~20 個交易日，足夠走勢圖。
  /// 逐日查 TWSE MI_INDEX（含加權與各產業類指數）。
  static const _backfillCalendarDays = 45;

  /// 查詢 DB 時額外加入的緩衝天數，確保不遺漏邊界資料
  static const _queryBufferDays = 10;

  /// 觸發回補判斷時查詢的歷史天數
  static const _historyCheckDays = 30;

  /// API 請求間隔，避免 TWSE rate limit（可由建構子覆寫，測試用 [Duration.zero]）
  final Duration _requestDelay;

  @visibleForTesting
  Duration get requestDelay => _requestDelay;

  /// 同步當日大盤指數至 DB
  ///
  /// 僅同步 Dashboard 需要的重點指數（MarketIndexNames.dashboardIndices，
  /// 現為 8 個），回傳寫入筆數。
  /// 同步後若 DB 資料不足 [_backfillThreshold] 筆，自動觸發歷史回補。
  /// 任何一個指數抓不到時其餘照跑，回補跑完才拋 [NetworkException] 列出是哪幾個
  /// （加權與櫃買的限流、網路錯誤立刻往上拋）。
  Future<int> sync() async {
    var synced = 0;
    final failed = <String>[];
    Object? firstError;

    try {
      final indices = await _twse.getMarketIndices();

      if (indices.isNotEmpty) {
        final companions = _filterAndConvert(indices, _clock.now());
        if (companions.isNotEmpty) {
          await _db.upsertMarketIndices(companions);
          synced = companions.length;
          AppLogger.info('MarketIndexSyncer', 'TWSE 指數同步完成: $synced 筆');
        }
      } else {
        AppLogger.debug('MarketIndexSyncer', '無 TWSE 指數資料可同步（非交易日或盤中）');
      }
    } on RateLimitException {
      rethrow;
    } on NetworkException {
      rethrow;
    } catch (e) {
      AppLogger.warning('MarketIndexSyncer', 'TWSE 指數同步失敗', e);
      failed.add('加權指數');
      firstError = e;
    }

    // 同步 TPEx 櫃買指數（OpenAPI 回傳近月歷史，一次寫入）
    if (_tpex != null) {
      try {
        final tpexIndices = await _tpex.getTpexIndex();
        if (tpexIndices.isNotEmpty) {
          final companions = tpexIndices
              .map((idx) => idx.toDatabaseCompanion())
              .toList();
          await _db.upsertMarketIndices(companions);
          synced += companions.length;
          AppLogger.info(
            'MarketIndexSyncer',
            'TPEx 指數同步完成: ${companions.length} 筆',
          );
        }
      } on RateLimitException {
        rethrow;
      } on NetworkException {
        rethrow;
      } catch (e) {
        AppLogger.warning('MarketIndexSyncer', 'TPEx 指數同步失敗', e);
        failed.add('櫃買指數');
        firstError ??= e;
      }
    }

    // 在回補之前抓：新安裝時回補會連打幾十次證交所，容易撞到限流。限流也當
    // 網路錯誤拋：呼叫端看到限流會中止整輪更新，只供一個徽章用的資料不該有
    // 這個影響。原因只寫進日誌：訊息裡有限流字樣，設定頁會當成每日行情被擋。
    try {
      synced += await _syncTotalReturnIndex();
    } on AppException catch (e) {
      AppLogger.warning('MarketIndexSyncer', '含息報酬指數同步失敗', e);
      failed.add('含息報酬指數');
    } finally {
      await _backfillHistory();
    }

    if (failed.isNotEmpty) {
      throw NetworkException('${failed.join('、')}同步失敗', firstError);
    }
    return synced;
  }

  Future<void> _backfillHistory() async {
    // 無論今日同步是否成功，都檢查是否需要歷史回補
    await _backfillIfNeeded();

    // 深度回補（解鎖大盤位階 MA60 長窗深度）：完全 fail-safe，任何例外
    // （含 RateLimitException / NetworkException）皆不影響當日同步結果，
    // 也不設 ctx.rateLimitedAbort（見 backfillDeepHistory doc）。
    try {
      await backfillDeepHistory();
    } catch (e) {
      AppLogger.warning('MarketIndexSyncer', '指數深度回補失敗，不影響當日同步', e);
    }

    // 櫃買指數歷史回補（同上 fail-safe 慣例）
    try {
      await backfillTpexIndexHistory();
    } catch (e) {
      AppLogger.warning('MarketIndexSyncer', '櫃買指數歷史回補失敗，不影響當日同步', e);
    }
  }

  /// 櫃買指數歷史回補（解鎖櫃買位階 MA60 所需深度）
  ///
  /// 每日同步的 OpenAPI 只給近月，更早的由櫃買中心的月查詢補。回補窗
  /// （[ApiConfig.indexBackfillTargetCalendarDays]）內，缺的交易日超過
  /// [ApiConfig.tpexIndexMonthMaxMissingDays] 天的月份才查，由新到舊、一個月
  /// 一個請求：中斷了下次從缺的月份接著補，中間缺的月份也會補。
  ///
  /// 內容不對的月份跳過、其餘照補；網址不存在就停；限流與連不上往上拋。已寫入
  /// 的留著，例外都由 [sync] 的 fail-soft try/catch 吸收。
  Future<int> backfillTpexIndexHistory() async {
    final tpex = _tpex;
    if (tpex == null) return 0;
    final now = _clock.now();
    final today = DateContext.normalize(now);
    final targetDay = DateContext.normalize(
      now.subtract(
        const Duration(days: ApiConfig.indexBackfillTargetCalendarDays),
      ),
    );

    final existing = await _db.getIndexHistoryBatch(
      [MarketIndexNames.tpexIndex],
      days: ApiConfig.indexBackfillTargetCalendarDays + _queryBufferDays,
      now: now,
    );
    final stored = {
      for (final row in existing[MarketIndexNames.tpexIndex] ?? const [])
        DateContext.normalize(row.date),
    };

    final months = <DateTime>[];
    for (
      var month = DateTime(today.year, today.month);
      !month.isBefore(DateTime(targetDay.year, targetDay.month));
      month = DateTime(month.year, month.month - 1)
    ) {
      var missing = 0;
      for (
        var day = month;
        day.month == month.month;
        day = DateTime(day.year, day.month, day.day + 1)
      ) {
        if (day.isBefore(targetDay) || !day.isBefore(today)) continue;
        if (!TaiwanCalendar.isTradingDay(day)) continue;
        if (!stored.contains(day)) missing++;
      }
      if (missing > ApiConfig.tpexIndexMonthMaxMissingDays) months.add(month);
    }
    if (months.isEmpty) return 0;

    var inserted = 0;
    for (final (i, month) in months.indexed) {
      if (i > 0) await Future.delayed(_requestDelay);
      try {
        final indices = await tpex.getTpexIndexMonth(month);
        if (indices.isEmpty) {
          AppLogger.warning(
            'MarketIndexSyncer',
            '櫃買指數 ${month.year}/${month.month} 沒有資料',
          );
          continue;
        }
        await _db.upsertMarketIndices([
          for (final index in indices) index.toDatabaseCompanion(),
        ]);
        inserted += indices.length;
      } on ApiException catch (e) {
        AppLogger.warning(
          'MarketIndexSyncer',
          '櫃買指數 ${month.year}/${month.month} 沒抓到',
          e,
        );
        // 網址不存在：每個月都是同一個網址，再打也一樣
        if (isMissingEndpoint(e)) break;
      }
    }
    AppLogger.info(
      'MarketIndexSyncer',
      '櫃買指數歷史回補: $inserted 筆（${months.length} 個月）',
    );
    return inserted;
  }

  /// 回補近 [_backfillCalendarDays] 天的歷史指數資料
  ///
  /// 先查詢 DB 已有的日期以跳過重複呼叫，遇到 API 限流時提早中止。
  /// 回傳總寫入筆數。
  Future<int> backfill() async {
    final now = _clock.now();

    // 查詢 DB 已有的指數日期，避免重複呼叫 API
    final existingHistory = await _db.getIndexHistoryBatch(
      MarketIndexNames.dashboardIndices,
      days: _backfillCalendarDays + _queryBufferDays,
      now: now,
    );
    final existingDates = <String>{};
    for (final entries in existingHistory.values) {
      for (final entry in entries) {
        existingDates.add(
          '${entry.date.year}-${entry.date.month}-${entry.date.day}',
        );
      }
    }

    // 計算需要回補的交易日
    final datesToFetch = <DateTime>[];
    for (var i = 1; i <= _backfillCalendarDays; i++) {
      final date = now.subtract(Duration(days: i));
      if (!TaiwanCalendar.isTradingDay(date)) continue;
      final key = '${date.year}-${date.month}-${date.day}';
      if (existingDates.contains(key)) continue;
      datesToFetch.add(date);
    }

    if (datesToFetch.isEmpty) {
      AppLogger.info('MarketIndexSyncer', '歷史回補: DB 已有所有交易日資料，跳過');
      return 0;
    }

    AppLogger.info(
      'MarketIndexSyncer',
      '開始歷史回補: ${datesToFetch.length} 個交易日需補（已有 ${existingDates.length} 日）',
    );

    final (:inserted, :apiCalls, rateLimit: _) = await _fetchAndUpsertDates(
      datesToFetch,
      '回補',
    );

    AppLogger.info(
      'MarketIndexSyncer',
      '歷史回補完成: $inserted 筆 ($apiCalls 次 API 呼叫)',
    );
    return inserted;
  }

  /// 深度回補指數歷史，解鎖大盤位階（MA60）所需的長窗深度
  ///
  /// 從 DB 目前最早的 [MarketIndexNames.taiex] 資料往前一天開始往回走，
  /// 逐日呼叫 TWSE MI_INDEX（含 date 參數），跳過非交易日與已覆蓋日期，
  /// 直到達成 [ApiConfig.indexBackfillTargetCalendarDays] 目標深度或用完
  /// 本次上限 [maxDays]。[onProgress] 在每次呼叫前回報（第幾天, 共幾天），
  /// [shouldStop] 每天開始前問一次。
  ///
  /// 所有 dashboardIndices 皆由同一次 TWSE 回應寫入，日期集合與加權指數
  /// 一致，故以它為代表判斷回補起點與既有覆蓋，無需逐指數查詢。
  ///
  /// **僅 TWSE**：TPEx 櫃買指數 OpenAPI（[TpexClient.getTpexIndex]）不支援
  /// date 參數、只回傳近月資料。櫃買指數的歷史由 [backfillTpexIndexHistory]
  /// 承接。
  ///
  /// Idempotent：與 [backfill] 共用 (date, name) UNIQUE upsert，重複執行
  /// 安全。每日更新（[sync]）以 try/catch 完整包裹本方法，任何例外（含
  /// [RateLimitException] / [NetworkException]）皆 fail-soft、不影響當日
  /// 同步結果——這與 [backfill] 內部「NetworkException 仍 rethrow」的
  /// 既有慣例刻意不同：深度回補是「錦上添花」的背景步驟，其例外不應
  /// 讓 `_syncAuxiliaryData` 誤判為限流而連帶中止 TDCC/股利/內部人轉讓等
  /// 其餘同步器。一次抓完（`HistoryCatchUp`）也直接呼叫，例外由它自己處理。
  ///
  /// 回傳本次寫入筆數；被限流時拋出，已寫入的留著。
  Future<int> backfillDeepHistory({
    int maxDays = ApiConfig.indexBackfillMaxDaysPerRun,
    bool Function()? shouldStop,
    void Function(int done, int total)? onProgress,
  }) async {
    final missing = await _missingDeepHistoryDays();
    if (missing == null) {
      AppLogger.debug('MarketIndexSyncer', '指數深度回補: 尚無既有資料，待每日同步或近期回補建立起點後再回補');
      return 0;
    }
    if (missing.isEmpty) {
      AppLogger.debug(
        'MarketIndexSyncer',
        '指數深度回補: 已達目標深度 '
            '(${ApiConfig.indexBackfillTargetCalendarDays} 天)，略過',
      );
      return 0;
    }

    final (:inserted, :apiCalls, :rateLimit) = await _fetchAndUpsertDates(
      missing.take(maxDays).toList(),
      '深度回補',
      shouldStop: shouldStop,
      onProgress: onProgress,
    );

    // 剩餘以實際呼叫數計：中途限流或網址不存在會提早中止，沒試到的日子仍算
    // 剩餘（2026-07-16 實測：60 天排隊、50 次呼叫後撞限流中止）
    AppLogger.info(
      'MarketIndexSyncer',
      '指數回補 $apiCalls 天（剩餘 ~${missing.length - apiCalls}）',
    );
    if (rateLimit != null) throw rateLimit;
    return inserted;
  }

  /// 深度回補還缺幾個交易日、目標共幾個（一次抓完的進度用）
  Future<({int missing, int total})> deepHistoryCoverage() async {
    final now = _clock.now();
    final total = _tradingDaysBefore(DateContext.normalize(now)).length;
    final missing = await _missingDeepHistoryDays();
    return (missing: missing?.length ?? total, total: total);
  }

  /// 目標窗內早於 [day] 的交易日，由新到舊
  List<DateTime> _tradingDaysBefore(DateTime day) {
    final targetDay = DateContext.normalize(
      _clock.now().subtract(
        const Duration(days: ApiConfig.indexBackfillTargetCalendarDays),
      ),
    );
    return [
      for (
        var d = DateTime(day.year, day.month, day.day - 1);
        !d.isBefore(targetDay);
        d = DateTime(d.year, d.month, d.day - 1)
      )
        if (TaiwanCalendar.isTradingDay(d)) d,
    ];
  }

  /// 深度回補要抓的日子：既有最早一筆之前的交易日，由新到舊。還沒有任何
  /// 資料時回 null。
  Future<List<DateTime>?> _missingDeepHistoryDays() async {
    final now = _clock.now();

    final existingHistory = await _db.getIndexHistoryBatch(
      [MarketIndexNames.taiex],
      days: ApiConfig.indexBackfillTargetCalendarDays + _queryBufferDays,
      now: now,
    );
    final existingRows = existingHistory[MarketIndexNames.taiex] ?? const [];

    if (existingRows.isEmpty) return null;
    // getIndexHistoryBatch 已依日期升冪排序，first 即最早日期
    return _tradingDaysBefore(DateContext.normalize(existingRows.first.date));
  }

  /// 逐日回補共用執行邏輯：依序呼叫 TWSE 取得指定日期指數並 upsert，
  /// 呼叫間依 [_requestDelay] 節流。
  ///
  /// - [RateLimitException]：中止迴圈、放進回傳的 rateLimit，由呼叫端決定要
  ///   不要拋（[backfill] 不拋，見其不對稱設計說明）。
  /// - [NetworkException]：rethrow，交由呼叫端決定是否吸收（[backfill]
  ///   任其向上傳、[backfillDeepHistory] 的呼叫端各自處理）。
  /// - 網址不存在（[ApiException] 404）：中止迴圈，不 rethrow。
  /// - 其餘例外：單日略過，不中斷整體回補。
  ///
  /// 回傳寫入筆數與實際 API 呼叫數。
  Future<({int inserted, int apiCalls, RateLimitException? rateLimit})>
  _fetchAndUpsertDates(
    List<DateTime> dates,
    String logLabel, {
    bool Function()? shouldStop,
    void Function(int done, int total)? onProgress,
  }) async {
    var inserted = 0;
    var apiCalls = 0;
    RateLimitException? rateLimit;

    for (final (i, date) in dates.indexed) {
      if (shouldStop?.call() ?? false) break;
      if (i > 0) await Future.delayed(_requestDelay);
      onProgress?.call(i + 1, dates.length);
      try {
        final indices = await _twse.getMarketIndices(date: date);
        apiCalls++;

        if (indices.isEmpty) continue;

        final companions = _filterAndConvert(indices, date);
        if (companions.isEmpty) continue;

        await _db.upsertMarketIndices(companions);
        inserted += companions.length;
      } on RateLimitException catch (e) {
        rateLimit = e;
        AppLogger.warning(
          'MarketIndexSyncer',
          '指數$logLabel API 限流，中止 (已完成 $apiCalls 次呼叫)',
        );
        break;
      } on NetworkException {
        rethrow;
      } catch (e) {
        // 單日失敗不中斷整個回補
        AppLogger.debug(
          'MarketIndexSyncer',
          '指數$logLabel ${DateContext.formatYmd(date)} 失敗: $e',
        );
        // 網址不存在：每一天都是同一個網址，再打也一樣
        if (isMissingEndpoint(e)) break;
      }
    }

    return (inserted: inserted, apiCalls: apiCalls, rateLimit: rateLimit);
  }

  /// 檢查 DB 資料是否不足，不足則觸發回補
  Future<void> _backfillIfNeeded() async {
    final history = await _db.getIndexHistoryBatch(
      MarketIndexNames.dashboardIndices,
      days: _historyCheckDays,
    );

    // 取任一指數的筆數作為判斷依據
    final sampleCount = history.values.isEmpty
        ? 0
        : history.values.first.length;

    if (sampleCount < _backfillThreshold) {
      AppLogger.info(
        'MarketIndexSyncer',
        '指數歷史不足 ($sampleCount < $_backfillThreshold)，開始回補',
      );
      await backfill();
    }
  }

  /// 同步含息報酬指數：抓往前 [DataFreshness.totalReturnIndexLookbackDays]
  /// 天涵蓋到的每個月，整段覆寫，漏掉的日子下一輪自動補上。回傳寫入筆數。
  ///
  /// 證交所只給收盤值，漲跌由前一個交易日算；最舊那天沒有前一天可比、不寫，
  /// 以免把資料庫裡已經算好的漲跌蓋成 0。往前這段一定有交易日，一筆都沒有
  /// 就是來源出問題，拋 [ParseException]。
  Future<int> _syncTotalReturnIndex() async {
    final now = _clock.now();
    final from = now.subtract(
      const Duration(days: DataFreshness.totalReturnIndexLookbackDays),
    );
    final months = [
      for (
        var month = DateTime(from.year, from.month);
        !month.isAfter(now);
        month = DateTime(month.year, month.month + 1)
      )
        month,
    ];

    final closes = <DateTime, double>{};
    for (final (i, month) in months.indexed) {
      if (i > 0) await Future.delayed(_requestDelay);
      closes.addAll(await _twse.getTotalReturnIndex(month));
    }

    final days = closes.keys.toList()..sort();
    final companions = [
      for (var i = 1; i < days.length; i++)
        _totalReturnRow(
          days[i],
          close: closes[days[i]]!,
          previousClose: closes[days[i - 1]]!,
        ),
    ];
    if (companions.isEmpty) {
      throw const ParseException('含息報酬指數沒有任何可用的資料');
    }

    await _db.upsertMarketIndices(companions);
    AppLogger.info(
      'MarketIndexSyncer',
      '含息報酬指數同步完成: ${companions.length} 筆，最新 '
          '${DateContext.formatYmd(days.last)}',
    );
    return companions.length;
  }

  MarketIndexCompanion _totalReturnRow(
    DateTime day, {
    required double close,
    required double previousClose,
  }) {
    final change = close - previousClose;
    return MarketIndexCompanion.insert(
      date: day,
      name: MarketIndexNames.totalReturnIndex,
      close: close,
      change: change,
      changePercent: change / previousClose * 100,
    );
  }

  /// 篩選 Dashboard 重點指數並轉換為 DB companion
  ///
  /// [expectedDate] 為本次請求對應的交易日，用於日期合理性防護：
  /// 解析出的日期若與 [expectedDate] 相差超過
  /// [ApiConfig.marketIndexDateDriftToleranceDays] 天，或年份早於
  /// [ApiConfig.minSaneAdYear] / 晚於明年，視為髒資料並跳過，避免再次寫入
  /// 像 `0000-12-18` / `2026-12-18` 這類污染走勢圖與均線的列。
  List<MarketIndexCompanion> _filterAndConvert(
    List<TwseMarketIndex> indices,
    DateTime expectedDate,
  ) {
    final targetNames = MarketIndexNames.dashboardIndices.toSet();
    final filtered = indices
        .where((idx) => targetNames.contains(idx.name))
        .where((idx) => _isPlausibleDate(idx.date, expectedDate))
        .toList();

    if (filtered.isEmpty) {
      AppLogger.debug('MarketIndexSyncer', '無匹配的重點指數');
      return [];
    }

    return filtered.map((idx) => idx.toDatabaseCompanion()).toList();
  }

  /// 寫入前日期合理性防護
  ///
  /// 拒絕年份越界（< [ApiConfig.minSaneAdYear] 或 > 明年）或與 [expectedDate]
  /// 偏移過大的日期，並記錄 warning。
  bool _isPlausibleDate(DateTime date, DateTime expectedDate) {
    final maxYear = _clock.now().year + 1;
    if (date.year < ApiConfig.minSaneAdYear || date.year > maxYear) {
      AppLogger.warning(
        'MarketIndexSyncer',
        '跳過年份越界的指數日期: ${DateContext.formatYmd(date)}'
            '（合理範圍 ${ApiConfig.minSaneAdYear}~$maxYear）',
      );
      return false;
    }

    final driftDays = date.difference(expectedDate).inDays.abs();
    if (driftDays > ApiConfig.marketIndexDateDriftToleranceDays) {
      AppLogger.warning(
        'MarketIndexSyncer',
        '跳過與請求日期偏移過大的指數日期: ${DateContext.formatYmd(date)}'
            '（請求 ${DateContext.formatYmd(expectedDate)}、偏移 $driftDays 天）',
      );
      return false;
    }

    return true;
  }
}
