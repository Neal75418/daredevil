import 'package:drift/drift.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/market_dataset.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/finmind_client.dart';
import 'package:daredevil/data/remote/mops_client.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/domain/repositories/fundamental_repository.dart';

/// 一個月營收檔案：某市場的某個月
typedef _RevenueFile = ({DateTime month, MopsMarket market});

/// 基本面資料 Repository（營收、本益比、股價淨值比、殖利率）
class FundamentalRepository implements IFundamentalRepository {
  FundamentalRepository({
    required AppDatabase db,
    required FinMindClient finMind,
    required TwseClient twse,
    required TpexClient tpex,
    required MopsClient mops,
    AppClock clock = const SystemClock(),
    Duration mopsRequestDelay = const Duration(
      milliseconds: ApiConfig.mopsRequestDelayMs,
    ),
  }) : _db = db,
       _finMind = finMind,
       _twse = twse,
       _tpex = tpex,
       _mops = mops,
       _clock = clock,
       _mopsRequestDelay = mopsRequestDelay;

  final AppDatabase _db;
  final FinMindClient _finMind;
  final TwseClient _twse;
  final TpexClient _tpex;

  final MopsClient _mops;
  final AppClock _clock;
  final Duration _mopsRequestDelay;

  /// 同步 API 資料的通用模板方法
  ///
  /// 自動處理：
  /// - 空資料檢查
  /// - RateLimitException 重拋
  /// - 一般異常記錄
  ///
  /// 範例：
  /// ```dart
  /// return _syncDataTemplate(
  ///   operationName: '月營收',
  ///   symbol: symbol,
  ///   fetchData: () => _finMind.getMonthlyRevenue(...),
  ///   mapToCompanion: (data) => data.map(...).toList(),
  ///   persistData: (entries) => _db.insertMonthlyRevenue(entries),
  /// );
  /// ```
  Future<int> _syncDataTemplate<T, C>({
    required String operationName,
    String? symbol,
    required Future<List<T>> Function() fetchData,
    required List<C> Function(List<T>) mapToCompanion,
    required Future<void> Function(List<C>) persistData,
  }) async {
    try {
      final data = await fetchData();
      if (data.isEmpty) return 0;

      final entries = mapToCompanion(data);
      await persistData(entries);
      return entries.length;
    } on RateLimitException {
      rethrow;
    } on NetworkException {
      rethrow;
    } catch (e) {
      // 之前 return 0 會讓 caller 把「DB/parse 失敗」當成「同步 0 筆」，
      // FundamentalSyncer 把錯誤降級為 info log 而不上報 ctx.result.errors，
      // 下游 EPS/ROE/dividend rule 靜默退化。改 throw DatabaseException 讓
      // upstream catch (e) 仍可優雅降級但保留 cause + 真實 stack。
      final symbolInfo = symbol != null ? ': $symbol' : '';
      throw DatabaseException('Failed to sync $operationName$symbolInfo', e);
    }
  }

  /// 同步單檔股票的月營收資料
  ///
  /// 回傳同步筆數
  @override
  Future<int> syncMonthlyRevenue({
    required String symbol,
    required DateTime startDate,
    required DateTime endDate,
  }) {
    return _syncDataTemplate(
      operationName: '月營收',
      symbol: symbol,
      fetchData: () => _finMind.getMonthlyRevenue(
        stockId: symbol,
        startDate: DateContext.formatYmd(startDate),
        endDate: DateContext.formatYmd(endDate),
      ),
      mapToCompanion: (data) {
        // 計算成長率
        final withGrowth = FinMindRevenue.calculateGrowthRates(data);

        // 轉換為 Database 資料
        return withGrowth.map((r) {
          final date = DateTime(r.revenueYear, r.revenueMonth);
          return MonthlyRevenueCompanion.insert(
            symbol: symbol,
            date: date,
            revenueYear: r.revenueYear,
            revenueMonth: r.revenueMonth,
            revenue: r.revenue,
            momGrowth: Value(r.momGrowth),
            yoyGrowth: Value(r.yoyGrowth),
          );
        }).toList();
      },
      persistData: (entries) => _db.insertMonthlyRevenue(entries),
    );
  }

  /// 同步單檔股票的估值資料（本益比/股價淨值比/殖利率）
  ///
  /// 回傳同步筆數
  @override
  Future<int> syncValuationData({
    required String symbol,
    required DateTime startDate,
    required DateTime endDate,
  }) {
    return _syncDataTemplate(
      operationName: '估值資料',
      symbol: symbol,
      fetchData: () => _finMind.getPERData(
        stockId: symbol,
        startDate: DateContext.formatYmd(startDate),
        endDate: DateContext.formatYmd(endDate),
      ),
      mapToCompanion: (data) => data.map((r) {
        // 正規化到當日 00:00：r.date 解析失敗時 fallback 的 _clock.now() 含時間戳，
        // 會讓 PK (symbol,date) 每次不同、無法去重（同 valuation 重複膨脹根因）。
        final parsedDate = DateContext.normalize(
          DateTime.tryParse(r.date) ?? _clock.now(),
        );
        return StockValuationCompanion.insert(
          symbol: symbol,
          date: parsedDate,
          per: Value(r.per),
          pbr: Value(r.pbr),
          dividendYield: Value(r.dividendYield),
        );
      }).toList(),
      persistData: (entries) => _db.insertValuationData(entries),
    );
  }

  /// 上市全市場估值（TWSE OpenAPI BWIBBU_ALL）：最新一個交易日，日期取自
  /// 回應每列的 `Date`。沒有資料時拋 [ParseException]：端點平常一律有最新
  /// 一天，估值也沒有別的來源。上櫃見 [syncOtcValuation]。
  Future<int> syncAllMarketValuation() async {
    try {
      final data = await _twse.getAllStockValuation();

      if (data.isEmpty) throw const ParseException('上市估值沒有資料');

      // 轉換為 Database 資料（缺值已由 client 解析為 null，這裡不再過濾）
      final entries = data.map(_toValuationCompanion).toList();

      await _db.insertValuationData(entries);

      AppLogger.info('FundamentalRepo', '估值同步: ${entries.length} 筆 (上市, TWSE)');

      return entries.length;
    } on RateLimitException {
      rethrow;
    } on NetworkException {
      rethrow;
    } on ParseException {
      rethrow;
    } catch (e) {
      throw DatabaseException('Failed to sync TWSE all-market valuation', e);
    }
  }

  /// 用 BWIBBU_d 寫入指定日期的上市估值（修復工具用）
  Future<int> syncTwseValuationForDate(DateTime date) async {
    try {
      final data = await _twse.getStockValuationForDate(date);
      if (data.isEmpty) return 0;
      // FK 過濾：BWIBBU_d 可能含 stock_master 尚未同步到的代碼，直接寫入
      // 會因外鍵約束整批失敗（一檔未知代碼拖垮整天，同 shareholding_repository
      // 的作法）
      final known = await _activeSymbols();
      final filtered = data.where((r) => known.contains(r.code)).toList();
      if (filtered.isEmpty) return 0;
      await _db.insertValuationData(
        filtered.map(_toValuationCompanion).toList(),
      );
      return filtered.length;
    } on RateLimitException {
      rethrow;
    } on NetworkException {
      rethrow;
    } catch (e) {
      throw DatabaseException(
        'Failed to sync TWSE valuation for ${DateContext.formatYmd(date)}',
        e,
      );
    }
  }

  /// [TwseValuation] → [StockValuationCompanion]，供
  /// [syncAllMarketValuation]／[syncTwseValuationForDate] 共用。
  StockValuationCompanion _toValuationCompanion(TwseValuation r) {
    return StockValuationCompanion.insert(
      symbol: r.code,
      date: r.date,
      per: Value(r.per),
      pbr: Value(r.pbr),
      dividendYield: Value(r.dividendYield),
    );
  }

  /// 上櫃全市場估值（TPEX OpenAPI）：最新一個交易日，日期取自回應；回應沒有
  /// 日期時才用 [date]。沒有資料時拋 [ParseException]，同上市。
  Future<int> syncOtcValuation(DateTime date) async {
    try {
      final data = await _tpex.getAllValuation(date: date);
      final active = await _activeSymbols();
      final entries = [
        for (final r in data)
          if (active.contains(r.code))
            StockValuationCompanion.insert(
              symbol: r.code,
              date: r.date,
              per: Value(r.per),
              pbr: Value(r.pbr),
              dividendYield: Value(r.dividendYield),
            ),
      ];
      if (entries.isEmpty) throw const ParseException('上櫃估值沒有資料');
      await _db.insertValuationData(entries);
      AppLogger.info('FundamentalRepo', '估值同步: ${entries.length} 筆 (上櫃, TPEX)');
      return entries.length;
    } on RateLimitException {
      rethrow;
    } on NetworkException {
      rethrow;
    } on ParseException {
      rethrow;
    } catch (e) {
      throw DatabaseException('Failed to sync TPEX all-market valuation', e);
    }
  }

  /// 上市最新一個月的營收（TWSE OpenAPI t187ap05_L），只補缺，見
  /// [_fillMissingRevenue]
  Future<int> syncAllMarketRevenue() => _fillMissingRevenue('上市', () async {
    return [
      for (final r in await _twse.getAllMonthlyRevenue())
        _toRevenueCompanion(
          code: r.code,
          year: r.year,
          month: r.month,
          revenue: r.revenue,
          momGrowth: r.momGrowth,
          yoyGrowth: r.yoyGrowth,
          ytdYoyGrowth: r.ytdYoyGrowth,
        ),
    ];
  });

  /// 上櫃最新一個月的營收（TPEX OpenAPI mopsfin_t187ap05_O），只補缺，見
  /// [_fillMissingRevenue]
  Future<int> syncOtcRevenue() => _fillMissingRevenue('上櫃', () async {
    return [
      for (final r in await _tpex.getAllMonthlyRevenue())
        _toRevenueCompanion(
          code: r.code,
          year: r.revenueYear,
          month: r.revenueMonth,
          revenue: r.revenue,
          momGrowth: r.momGrowth,
          yoyGrowth: r.yoyGrowth,
          ytdYoyGrowth: r.ytdYoyGrowth,
        ),
    ];
  });

  /// 只寫那個月還沒有資料的在市公司，已有的不覆蓋：主要來源是觀測站的檔案
  /// （[syncRevenueFiles]），更正過的值比 openapi 新。這裡補的是觀測站抓不到
  /// 或沒列的公司。來源沒有資料時拋 [ParseException]：端點平常
  /// 一律有最新一個月的清單。
  Future<int> _fillMissingRevenue(
    String market,
    Future<List<MonthlyRevenueCompanion>> Function() fetch,
  ) async {
    try {
      final rows = await fetch();
      if (rows.isEmpty) throw ParseException('$market月營收沒有資料');
      final active = await _activeSymbols();
      final existing = <(int, int), Set<String>>{};
      final missing = <MonthlyRevenueCompanion>[];
      for (final row in rows) {
        final (year, month) = (row.revenueYear.value, row.revenueMonth.value);
        final have = existing[(year, month)] ??= await _db
            .getSymbolsWithRevenue(year, month);
        if (active.contains(row.symbol.value) &&
            !have.contains(row.symbol.value)) {
          missing.add(row);
        }
      }
      await _db.insertMonthlyRevenue(missing);
      AppLogger.info('FundamentalRepo', '$market月營收補缺: ${missing.length} 筆');
      return missing.length;
    } on RateLimitException {
      rethrow;
    } on NetworkException {
      rethrow;
    } on ParseException {
      rethrow;
    } catch (e) {
      throw DatabaseException('Failed to fill $market monthly revenue', e);
    }
  }

  /// 全市場月營收：觀測站的每月檔案，一個市場一個月一個，寫入全部在市公司，
  /// 回傳寫入筆數。
  ///
  /// 官方會一直更新舊月份的檔案（補申報、更正、新掛牌公司掛牌之前的月份），
  /// 所以抓過的也要重抓。一輪抓：
  /// - 最新月（上個月）：每輪都抓，申報期間逐日增加、截止後仍有補申報
  /// - 還沒抓過的月份：由近到遠，最多 [ApiConfig.mopsRevenueMissingPerRun] 個
  /// - 抓過的：最久沒抓的 [ApiConfig.mopsRevenueRefreshPerRun] 個。每輪都
  ///   抓，不等前一項補完：有一個檔案一直抓不到時，更新才不會停住
  ///
  /// 抓取時間記在 `market_day_fetch`（[monthlyRevenueDataset]）。
  ///
  /// 連不上時停下來、拋不帶原因的 [NetworkException]：觀測站不是每日行情的
  /// 主機，被擋不該中止整輪更新，訊息帶著 429 會被設定頁當成行情來源限流。
  /// 內容不對或沒有任何在市公司的檔案跳過、不算抓過，其餘照抓，最後拋第一個
  /// [ParseException]。只有最新月在申報期限（[ApiConfig.mopsRevenueDeadlineDay]）
  /// 以前例外：可能還沒有人申報，空的不算失敗。
  Future<int> syncRevenueFiles() async {
    final now = _clock.now();
    final latest = DateTime(now.year, now.month - 1);
    final latestIsDue = now.day > ApiConfig.mopsRevenueDeadlineDay;
    final List<_RevenueFile> plan;
    final Set<String> active;
    try {
      plan = await _planRevenueFiles(latest);
      active = await _activeSymbols();
    } catch (e) {
      throw DatabaseException('Failed to plan monthly revenue files', e);
    }

    var written = 0;
    ParseException? firstError;
    for (final (index, (:month, :market)) in plan.indexed) {
      if (index > 0) await Future<void>.delayed(_mopsRequestDelay);
      final label = '${month.year}/${month.month}(${market.name})';
      final List<MopsMonthlyRevenue> rows;
      try {
        final file = await _mops.getMonthlyRevenue(
          year: month.year,
          month: month.month,
          market: market,
        );
        rows = file.where((r) => active.contains(r.code)).toList();
      } on FormatException catch (e) {
        AppLogger.warning('FundamentalRepo', '月營收檔案 $label 不收', e);
        firstError ??= ParseException('月營收檔案 $label 內容不對', e);
        continue;
      } catch (e) {
        AppLogger.warning('FundamentalRepo', '月營收檔案 $label 連不上', e);
        throw NetworkException('月營收檔案 $label 連不上');
      }
      if (rows.isEmpty) {
        if (month != latest || latestIsDue) {
          AppLogger.warning('FundamentalRepo', '月營收檔案 $label 沒有資料');
          firstError ??= ParseException('月營收檔案 $label 沒有資料');
        }
        continue;
      }
      written += await _writeRevenueFile(
        month: month,
        market: market,
        rows: rows,
      );
    }
    AppLogger.info(
      'FundamentalRepo',
      '月營收檔案: 抓 ${plan.length} 個，寫入 $written 筆',
    );
    if (firstError != null) throw firstError;
    return written;
  }

  /// 這一輪要抓哪些檔案，見 [syncRevenueFiles]
  Future<List<_RevenueFile>> _planRevenueFiles(DateTime latest) async {
    final first = DateTime(ApiConfig.mopsRevenueFirstYear);
    final fetchedAt = {
      for (final f in await _db.getMarketDayFetchesSince(first))
        if (f.dataset == monthlyRevenueDataset) (f.date, f.market): f.fetchedAt,
    };
    DateTime? at(_RevenueFile file) =>
        fetchedAt[(file.month, _marketCode(file.market))];

    List<_RevenueFile> bothMarkets(DateTime month) => [
      for (final market in MopsMarket.values) (month: month, market: market),
    ];
    final older = [
      for (
        var month = DateTime(latest.year, latest.month - 1);
        !month.isBefore(first);
        month = DateTime(month.year, month.month - 1)
      )
        ...bothMarkets(month),
    ];
    final missing = older.where((f) => at(f) == null);
    final fetched = older.where((f) => at(f) != null).toList()
      ..sort((a, b) => at(a)!.compareTo(at(b)!));
    return [
      ...bothMarkets(latest),
      ...missing.take(ApiConfig.mopsRevenueMissingPerRun),
      ...fetched.take(ApiConfig.mopsRevenueRefreshPerRun),
    ];
  }

  Future<int> _writeRevenueFile({
    required DateTime month,
    required MopsMarket market,
    required List<MopsMonthlyRevenue> rows,
  }) async {
    try {
      await _db.transaction(() async {
        await _db.insertMonthlyRevenue([
          for (final r in rows)
            _toRevenueCompanion(
              code: r.code,
              year: r.year,
              month: r.month,
              revenue: r.revenue,
              momGrowth: r.momGrowth,
              yoyGrowth: r.yoyGrowth,
              ytdYoyGrowth: r.ytdYoyGrowth,
            ),
        ]);
        await _db.upsertMarketDayFetch(
          dataset: monthlyRevenueDataset,
          market: _marketCode(market),
          date: month,
          fetchedAt: _clock.now(),
          rowCount: rows.length,
        );
      });
      return rows.length;
    } catch (e) {
      throw DatabaseException(
        'Failed to write monthly revenue ${month.year}/${month.month}',
        e,
      );
    }
  }

  static String _marketCode(MopsMarket market) => switch (market) {
    MopsMarket.sii => MarketCode.twse,
    MopsMarket.otc => MarketCode.tpex,
  };

  Future<Set<String>> _activeSymbols() async => {
    for (final stock in await _db.getAllActiveStocks()) stock.symbol,
  };

  /// `date` 統一用當月 1 日。
  ///
  /// 營收是零或負的（證券、投資公司）時，正的增減率存成空的：官方除以基期的
  /// 絕對值，這時正值只代表虧得比基期少，讀的地方卻都把正值當成長。
  static MonthlyRevenueCompanion _toRevenueCompanion({
    required String code,
    required int year,
    required int month,
    required double revenue,
    required double? momGrowth,
    required double? yoyGrowth,
    required double? ytdYoyGrowth,
  }) {
    double? growth(double? rate) =>
        revenue <= 0 && rate != null && rate > 0 ? null : rate;
    return MonthlyRevenueCompanion.insert(
      symbol: code,
      date: DateTime(year, month),
      revenueYear: year,
      revenueMonth: month,
      revenue: revenue,
      momGrowth: Value(growth(momGrowth)),
      yoyGrowth: Value(growth(yoyGrowth)),
      ytdYoyGrowth: Value(ytdYoyGrowth),
    );
  }
}
