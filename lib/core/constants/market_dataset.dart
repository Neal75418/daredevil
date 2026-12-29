import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/market_codes.dart';

/// 追蹤「是否已定案」的盤後資料集
///
/// [minCoverageRatio]：一次抓取寫入的列數達到「該市場在市股票數 × 比例」
/// 才記錄抓取狀態，未達視為尚未發布或抓取不完整。
enum MarketDataset {
  prices('prices', '價格', ApiConfig.historicalMarketDayMinCoverageRatio),
  institutional(
    'institutional',
    '法人',
    ApiConfig.finalityNewDatasetMinCoverageRatio,
  ),
  dayTrading('dayTrading', '當沖', ApiConfig.finalityNewDatasetMinCoverageRatio),
  margin('margin', '融資融券', ApiConfig.tradingBackfillMinCoverageRatio),
  foreignShareholding(
    'foreignShareholding',
    '外資持股',
    ApiConfig.foreignShareholdingMinCoverageRatio,
  );

  const MarketDataset(this.code, this.label, this.minCoverageRatio);

  /// 寫入 `market_day_fetch.dataset` 的值（不可改名：既有資料以此為鍵）
  final String code;

  /// 更新紀錄裡的名稱
  final String label;
  final double minCoverageRatio;
}

/// 月營收檔案在 `market_day_fetch.dataset` 的值，`date` 是那個月的 1 日。
///
/// 不放進 [MarketDataset]：那是交易日資料的定案追蹤，月營收沒有「定案」，
/// 抓過的檔案會輪流重抓。
const monthlyRevenueDataset = 'monthlyRevenue';

/// 一組追蹤對象（資料集 × 市場）
typedef FinalityGroup = ({MarketDataset dataset, String market});

/// 全部 10 組（五個資料集 × 兩市場）
const List<FinalityGroup> finalityGroups = [
  (dataset: MarketDataset.prices, market: MarketCode.twse),
  (dataset: MarketDataset.prices, market: MarketCode.tpex),
  (dataset: MarketDataset.institutional, market: MarketCode.twse),
  (dataset: MarketDataset.institutional, market: MarketCode.tpex),
  (dataset: MarketDataset.dayTrading, market: MarketCode.twse),
  (dataset: MarketDataset.dayTrading, market: MarketCode.tpex),
  (dataset: MarketDataset.margin, market: MarketCode.twse),
  (dataset: MarketDataset.margin, market: MarketCode.tpex),
  (dataset: MarketDataset.foreignShareholding, market: MarketCode.twse),
  (dataset: MarketDataset.foreignShareholding, market: MarketCode.tpex),
];
