import 'package:drift/drift.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/market_dataset.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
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
    required TwseClient twse,
    required TpexClient tpex,
    required MopsClient mops,
    AppClock clock = const SystemClock(),
    Duration mopsRequestDelay = const Duration(
      milliseconds: ApiConfig.mopsRequestDelayMs,
    ),
  }) : _db = db,
       _twse = twse,
       _tpex = tpex,
       _mops = mops,
       _clock = clock,
       _mopsRequestDelay = mopsRequestDelay;

  final AppDatabase _db;
  final TwseClient _twse;
  final TpexClient _tpex;

  final MopsClient _mops;
  final AppClock _clock;
  final Duration _mopsRequestDelay;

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

  /// 用 BWIBBU_d 寫入指定日期的上市估值（修復與校準工具用）
  @override
  Future<int> syncTwseValuationForDate(DateTime date) =>
      _syncValuationForDate('TWSE', date, () async {
        final data = await _twse.getStockValuationForDate(date);
        return data.map(_toValuationCompanion).toList();
      });

  /// 寫入指定日期的上櫃估值（校準工具用）
  @override
  Future<int> syncTpexValuationForDate(DateTime date) =>
      _syncValuationForDate('TPEX', date, () async {
        final data = await _tpex.getValuationForDate(date);
        return data.map(_toOtcValuationCompanion).toList();
      });

  /// 只寫在市公司：來源可能有 stock_master 沒有的代碼，直接寫會因外鍵約束
  /// 整批失敗。那天沒有資料回 0。
  Future<int> _syncValuationForDate(
    String market,
    DateTime date,
    Future<List<StockValuationCompanion>> Function() fetch,
  ) async {
    try {
      final rows = await fetch();
      if (rows.isEmpty) return 0;
      final active = await _activeSymbols();
      final entries = rows
          .where((r) => active.contains(r.symbol.value))
          .toList();
      if (entries.isEmpty) return 0;
      await _db.insertValuationData(entries);
      return entries.length;
    } on RateLimitException {
      rethrow;
    } on NetworkException {
      rethrow;
    } catch (e) {
      throw DatabaseException(
        'Failed to sync $market valuation for ${DateContext.formatYmd(date)}',
        e,
      );
    }
  }

  static StockValuationCompanion _toOtcValuationCompanion(TpexValuation r) =>
      StockValuationCompanion.insert(
        symbol: r.code,
        date: r.date,
        per: Value(r.per),
        pbr: Value(r.pbr),
        dividendYield: Value(r.dividendYield),
      );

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
          if (active.contains(r.code)) _toOtcValuationCompanion(r),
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
  ///
  /// [catchUp]：沒抓過的不分輪、一次抓完（一次抓完與校準工具用）。
  /// [onProgress] 在每個檔案處理前回報（第幾個, 共幾個）；[shouldStop] 每個
  /// 檔案前問一次，喊停時已寫的留著。
  @override
  Future<int> syncRevenueFiles({
    bool catchUp = false,
    bool Function()? shouldStop,
    void Function(int done, int total)? onProgress,
  }) async {
    final now = _clock.now();
    final latest = DateTime(now.year, now.month - 1);
    final latestIsDue = now.day > ApiConfig.mopsRevenueDeadlineDay;
    final List<_RevenueFile> plan;
    final Set<String> active;
    try {
      plan = await _planRevenueFiles(latest, catchUp: catchUp);
      active = await _activeSymbols();
    } catch (e) {
      throw DatabaseException('Failed to plan monthly revenue files', e);
    }

    var written = 0;
    ParseException? firstError;
    for (final (index, (:month, :market)) in plan.indexed) {
      if (shouldStop?.call() ?? false) break;
      if (index > 0) await Future<void>.delayed(_mopsRequestDelay);
      onProgress?.call(index + 1, plan.length);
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

  @override
  Future<({int missing, int total})> revenueFileCoverage() async {
    final now = _clock.now();
    final fetchedAt = await _revenueFetchTimes();
    final files = _revenueFilesThrough(DateTime(now.year, now.month - 1));
    return (
      missing: files.where((f) => fetchedAt[_fetchKey(f)] == null).length,
      total: files.length,
    );
  }

  /// 各檔案上次抓的時間，鍵見 [_fetchKey]
  Future<Map<(DateTime, String), DateTime>> _revenueFetchTimes() async => {
    for (final f in await _db.getMarketDayFetchesSince(
      DateTime(ApiConfig.mopsRevenueFirstYear),
    ))
      if (f.dataset == monthlyRevenueDataset) (f.date, f.market): f.fetchedAt,
  };

  static (DateTime, String) _fetchKey(_RevenueFile file) =>
      (file.month, _marketCode(file.market));

  /// [latest] 往回到最早那個月的檔案，由近到遠、每月兩個市場
  static List<_RevenueFile> _revenueFilesThrough(DateTime latest) => [
    for (
      var month = latest;
      !month.isBefore(DateTime(ApiConfig.mopsRevenueFirstYear));
      month = DateTime(month.year, month.month - 1)
    )
      for (final market in MopsMarket.values) (month: month, market: market),
  ];

  /// 這一輪要抓哪些檔案，見 [syncRevenueFiles]
  Future<List<_RevenueFile>> _planRevenueFiles(
    DateTime latest, {
    required bool catchUp,
  }) async {
    final fetchedAt = await _revenueFetchTimes();
    DateTime? at(_RevenueFile file) => fetchedAt[_fetchKey(file)];

    final files = _revenueFilesThrough(latest);
    final older = files.where((f) => f.month != latest);
    final missing = older.where((f) => at(f) == null);
    final fetched = older.where((f) => at(f) != null).toList()
      ..sort((a, b) => at(a)!.compareTo(at(b)!));
    return [
      ...files.where((f) => f.month == latest),
      ...catchUp ? missing : missing.take(ApiConfig.mopsRevenueMissingPerRun),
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
