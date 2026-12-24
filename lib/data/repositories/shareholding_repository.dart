import 'package:drift/drift.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/market_dataset.dart';
import 'package:daredevil/core/constants/chip_scoring_params.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/mops_client.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/data/repositories/market_day_fetch_ledger.dart';

/// 持股相關 Repository
///
/// 處理：外資持股、股權分散表
class ShareholdingRepository {
  ShareholdingRepository({
    required AppDatabase database,
    required TwseClient twseClient,
    required TpexClient tpexClient,
    required MopsClient mopsClient,
  }) : _db = database,
       _twse = twseClient,
       _tpex = tpexClient,
       _mops = mopsClient;

  final AppDatabase _db;
  final TwseClient _twse;
  final TpexClient _tpex;
  final MopsClient _mops;

  // ==================================================
  // 外資持股
  // ==================================================

  /// 同步 [market] 一整天的外資持股（官方免費來源，一次抓全市場）
  ///
  /// 上市走證交所 MI_QFIIS；上櫃的股票走櫃買中心、ETF 走公開資訊觀測站
  /// （見 [_fetchTpex]）。回傳寫入筆數；休市或還沒公布回 0。
  Future<int> syncAllMarketShareholding({
    required String market,
    required DateTime date,
    bool force = false,
    MarketDayFetchLedger? ledger,
  }) async {
    assert(
      market == MarketCode.twse || market == MarketCode.tpex,
      '未知的市場別 $market',
    );
    try {
      // 用覆蓋率而非「有沒有列」判斷抓過了沒：一天只有零星幾筆時，用 `> 0`
      // 會把那天永遠跳過、再也不會補齊。分市場算，否則上市到齊的日子會讓
      // 上櫃被跳過。
      if (!force) {
        final existing = await _db.countShareholdingByDateAndMarket(
          date,
          market,
        );
        final listed = await _db.countStocksByMarket(market);
        final threshold =
            listed * ApiConfig.foreignShareholdingMinCoverageRatio;
        if (existing >= threshold) return 0;
      }

      final data = market == MarketCode.twse
          ? await _fetchTwse(date)
          : await _fetchTpex(date);
      if (data.isEmpty) return 0;

      // FK 過濾：官方清單含主檔沒有的標的（例如債券 ETF、剛掛牌的），直接
      // 寫會炸 foreign key constraint
      final known = (await _db.getAllActiveStocks())
          .map((s) => s.symbol)
          .toSet();

      // 只留資料日＝請求日的列：證交所對非交易日會回「最近有資料的那天」，
      // 照寫會蓋掉別天的資料，而被跳過的日子因為始終查不到而永遠重抓。
      // 同款守衛見 trading_repository 的 `keep()`。
      final targetDate = DateContext.normalize(date);
      final entries = [
        for (final e in data)
          if (known.contains(e.symbol.value) &&
              DateContext.normalize(e.date.value) == targetDate)
            e,
      ];
      if (entries.isEmpty) return 0;

      await _db.transaction<void>(() async {
        await _db.insertShareholdingData(entries);
        await ledger?.report(
          dataset: MarketDataset.foreignShareholding,
          market: market,
          date: targetDate,
          rows: entries.length,
        );
      });
      AppLogger.info(
        'ShareholdingRepo',
        '全市場外資持股 $market ${DateContext.formatYmd(targetDate)}: '
            '${entries.length} 筆 '
            '(來源 ${data.length} 筆,非在冊 ${data.length - entries.length} 筆)',
      );
      return entries.length;
    } on RateLimitException {
      rethrow;
    } on NetworkException {
      rethrow;
    } catch (e) {
      throw DatabaseException('Failed to sync $market shareholding', e);
    }
  }

  Future<List<ShareholdingCompanion>> _fetchTwse(DateTime date) async => [
    for (final r in await _twse.getAllForeignShareholding(date: date))
      ShareholdingCompanion.insert(
        symbol: r.symbol,
        date: r.date,
        foreignRemainingShares: Value(r.foreignRemainingShares),
        foreignSharesRatio: Value(r.foreignSharesRatio),
        foreignUpperLimitRatio: Value(r.foreignUpperLimitRatio),
        sharesIssued: Value(r.sharesIssued),
      ),
  ];

  /// 上櫃：股票走櫃買中心，ETF 走公開資訊觀測站（櫃買那張表不含 ETF）
  ///
  /// 觀測站是官方的舊版過渡站、可能關站，所以只讓 ETF 靠它，而且失敗（含
  /// 限流：跟證交所、櫃買是不同主機）只記 warning：關站後每輪都會失敗，
  /// 往上拋會讓之後每一輪都顯示部分失敗、蓋掉真的問題。
  Future<List<ShareholdingCompanion>> _fetchTpex(DateTime date) async {
    final stocks = await _tpex.getAllForeignShareholding(date: date);
    // 股票還沒公布時不單獨寫 ETF：那天會看起來像已經有資料
    if (stocks.isEmpty) return const [];

    var etfs = const <TpexForeignShareholding>[];
    try {
      etfs = await _mops.getOtcEtfForeignShareholding(date: date);
    } catch (e) {
      AppLogger.warning(
        'ShareholdingRepo',
        '上櫃 ETF 外資持股 ${DateContext.formatYmd(date)} 抓取失敗，只寫股票',
        e,
      );
    }
    return [
      for (final r in [...stocks, ...etfs])
        ShareholdingCompanion.insert(
          symbol: r.symbol,
          date: r.date,
          foreignRemainingShares: Value(r.foreignRemainingShares),
          foreignSharesRatio: Value(r.foreignSharesRatio),
          foreignUpperLimitRatio: Value(r.foreignUpperLimitRatio),
          sharesIssued: Value(r.sharesIssued),
        ),
    ];
  }

  /// 回補 [market] 外資持股的歷史交易日(官方來源都支援指定日期)
  ///
  /// **為什麼需要**:全市場同步補上了覆蓋,但 FOREIGN_SHAREHOLDING_
  /// INCREASING / DECREASING 讀的是**變化量**([InstitutionalParams.
  /// foreignShareholdingLookbackDays] 個交易日前的水位差)。新覆蓋的股票
  /// 只有當日一筆時,那些規則仍然不會觸發——覆蓋補上了、訊號還是沉默,
  /// 只是換了個原因。回補幾次呼叫就能讓規則立刻生效,不必等一週。
  ///
  /// **只補缺的日子**:已有資料的交易日直接跳過,所以重跑不會把整個窗口
  /// 重打一遍(回補迴圈收斂設計的第一條)。單日失敗不中斷其餘日子——
  /// 交易所對個別歷史日回空是常態,不該讓一天拖垮整輪。
  Future<int> backfillForeignShareholding({
    required String market,
    required DateTime asOf,
    int days = 5,
    MarketDayFetchLedger? ledger,
  }) async {
    var filled = 0;
    // ⚠️ 用 subtractTradingDays 而非 getPreviousTradingDay:後者的語意是
    // 「取得**含當天**的最近交易日」——傳一個交易日進去會原封不動回傳,
    // 游標永遠卡在同一天(2026-08-16 debug 探針實測)。
    final start = TaiwanCalendar.getPreviousTradingDay(
      DateContext.normalize(asOf),
    );
    for (var i = 0; i < days; i++) {
      final day = i == 0 ? start : TaiwanCalendar.subtractTradingDays(start, i);
      try {
        final written = await syncAllMarketShareholding(
          market: market,
          date: day,
          ledger: ledger,
        );
        if (written > 0) filled++;
      } on RateLimitException {
        rethrow;
      } catch (e) {
        // 單日失敗不中斷:交易所對個別歷史日回空/異常是常態
        AppLogger.warning(
          'ShareholdingRepo',
          '外資持股回補 $market ${DateContext.formatYmd(day)} 失敗,續補其餘日子',
          e,
        );
      }
    }
    if (filled > 0) {
      AppLogger.info('ShareholdingRepo', '外資持股回補 $market: $filled 個交易日');
    }
    return filled;
  }

  // ==================================================
  // 股權分散表
  // ==================================================

  /// 取得最新股權分散表
  Future<List<HoldingDistributionEntry>> getLatestHoldingDistribution(
    String symbol,
  ) {
    return _db.getLatestHoldingDistribution(symbol);
  }

  /// 批次計算多檔股票的籌碼集中度
  ///
  /// 回傳 symbol -> 大戶持股比例(%) 的 Map。
  /// 無資料的股票不會出現在結果中。
  Future<Map<String, double>> getConcentrationRatioBatch(
    List<String> symbols, {
    int thresholdLevel = ChipScoringParams.largeHolderMinLot,
  }) async {
    final batchData = await _db.getLatestHoldingDistributionBatch(symbols);
    final result = <String, double>{};

    for (final entry in batchData.entries) {
      double largeHolderPercent = 0;
      for (final dist in entry.value) {
        final minShares = _parseMinSharesFromLevel(dist.level);
        if (minShares >= thresholdLevel) {
          largeHolderPercent += dist.percent ?? 0;
        }
      }
      result[entry.key] = largeHolderPercent;
    }

    return result;
  }

  // ==================================================
  // 私有輔助方法
  // ==================================================

  /// 從級距字串解析最小持股數
  int _parseMinSharesFromLevel(String level) {
    // 處理 "1000以上" 或 "over 1000"
    if (level.contains('以上') || level.toLowerCase().contains('over')) {
      final numStr = level.replaceAll(RegExp(r'[^\d]'), '');
      return int.tryParse(numStr) ?? 0;
    }

    // 處理 "400-600" 格式
    final parts = level.split('-');
    if (parts.isNotEmpty) {
      final numStr = parts[0].replaceAll(RegExp(r'[^\d]'), '');
      return int.tryParse(numStr) ?? 0;
    }

    return 0;
  }
}
