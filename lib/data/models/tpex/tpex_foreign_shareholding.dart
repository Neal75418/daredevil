/// 上櫃外資及陸資持股的一列
///
/// 股票來自櫃買中心（`TpexClient.getAllForeignShareholding`），ETF 來自公開
/// 資訊觀測站（`MopsClient.getOtcEtfForeignShareholding`）：櫃買那張表不含
/// ETF。欄位與 `shareholding` 表一一對應；讀不到的值是 null，不落 0——持股
/// 比率 0 的意思是「外資完全沒持股」。
class TpexForeignShareholding {
  const TpexForeignShareholding({
    required this.symbol,
    required this.date,
    this.sharesIssued,
    this.foreignRemainingShares,
    this.foreignSharesRatio,
    this.foreignUpperLimitRatio,
  });

  final String symbol;

  /// 資料日（取自回應，不是請求日期）
  final DateTime date;

  /// 發行股數
  final double? sharesIssued;

  /// 外資及陸資尚可投資股數
  final double? foreignRemainingShares;

  /// 外資及陸資持股比率（%）
  final double? foreignSharesRatio;

  /// 法令投資上限比率（%）
  final double? foreignUpperLimitRatio;
}
