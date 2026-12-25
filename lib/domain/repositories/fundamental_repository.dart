/// 逐檔回補營收與估值的介面，供 `tool/backfill` 注入測試替身。
///
/// 每日更新直接用實作類別的整市場方法，不在這裡。
abstract class IFundamentalRepository {
  /// 同步單檔股票月營收
  Future<int> syncMonthlyRevenue({
    required String symbol,
    required DateTime startDate,
    required DateTime endDate,
  });

  /// 同步單檔股票估值資料（PE/PB/殖利率）
  Future<int> syncValuationData({
    required String symbol,
    required DateTime startDate,
    required DateTime endDate,
  });
}
