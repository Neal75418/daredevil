import 'package:drift/drift.dart';

import 'package:daredevil/core/constants/industry_names.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/stock_patterns.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/repositories/price_candidate_filter.dart';

/// TPEX 上櫃股票價格資料來源
///
/// 只有整個市場一天一次的抓取，沒有逐檔歷史。
class TpexPriceSource {
  TpexPriceSource({required TpexClient client}) : _client = client;

  final TpexClient _client;

  /// 取得全市場上櫃股票價格
  ///
  /// 端點忽略 [date]、永遠回最新交易日；[date] 仍會送出，實際只影響 client
  /// 的快取鍵。
  Future<List<TpexDailyPrice>> fetchAllDailyPrices({DateTime? date}) {
    return _client.getAllDailyPrices(date: date);
  }

  /// 歷史全市場行情（afterTrading/dailyQuotes，官方口徑；回補與重抓用）
  Future<List<TpexDailyPrice>> fetchAllDailyPricesHistorical(DateTime date) {
    return _client.getAllDailyPricesHistorical(date);
  }

  /// [day] 當天除權息列的開始交易基準價（平盤價；exDailyQ 單日，
  /// `startDate == endDate`）。只收除權息日就是 [day] 且有基準價的列；回應
  /// 不可信拋 [ApiException]（見 [TpexClient.getExRightResults]）。
  Future<Map<String, double>> fetchTradingBasePrices(DateTime day) async {
    final rows = await _client.getExRightResults(startDate: day, endDate: day);
    return {
      for (final r in rows)
        if (DateContext.isSameDay(r.exDate, day) && r.tradingBasePrice != null)
          r.symbol: r.tradingBasePrice!,
    };
  }

  /// 將原始上櫃股票資料轉換為 DB 格式（價格 + 股票主檔 + 候選股）
  ({
    List<DailyPriceCompanion> priceEntries,
    List<StockMasterCompanion> stockEntries,
    List<String> candidates,
    DateTime? dataDate,
  })
  processDailyPrices(List<TpexDailyPrice> prices) {
    final priceEntries = prices
        .where((price) => StockPatterns.isValidCode(price.code))
        .map((price) {
          return DailyPriceCompanion.insert(
            symbol: price.code,
            date: price.date,
            open: Value(price.open),
            high: Value(price.high),
            low: Value(price.low),
            close: Value(price.close),
            volume: Value(price.volume),
            priceChange: Value(price.change),
          );
        })
        .toList();

    final stockEntries = prices
        .where((p) => p.name.isNotEmpty && StockPatterns.isValidCode(p.code))
        .map((price) {
          return StockMasterCompanion.insert(
            symbol: price.code,
            name: price.name,
            market: MarketCode.tpex,
            // 公司的產業由官方名冊寫，這裡不帶；ETF 不在名冊上，只有這裡寫
            industry: StockPatterns.isEtfCode(price.code)
                ? const Value(IndustryNames.tpexEtf)
                : const Value.absent(),
            isActive: const Value(true),
          );
        })
        .toList();

    final candidates = quickFilterPrices(
      prices,
      getCode: (p) => p.code,
      getClose: (p) => p.close,
      getChange: (p) => p.change,
      getVolume: (p) => p.volume,
    );

    return (
      priceEntries: priceEntries,
      stockEntries: stockEntries,
      candidates: candidates,
      dataDate: prices.isNotEmpty ? prices.first.date : null,
    );
  }
}
