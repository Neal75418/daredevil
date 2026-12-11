/// 交易類型字串常數（Domain / Data 層使用）
///
/// 與 presentation/providers/portfolio_provider.dart 的 TransactionType.value 同步。
/// Domain 層不應直接引用 presentation 層列舉，故在此集中管理字串值。
abstract final class TransactionTypes {
  static const String buy = 'BUY';
  static const String sell = 'SELL';
  static const String dividendCash = 'DIVIDEND_CASH';
  static const String dividendStock = 'DIVIDEND_STOCK';

  /// 股數調整（分割、面額變更、減資）：`quantity` 是調整後的股數（整個持股，
  /// 不是變動量），`price` 是退還股款總額（元，沒有退款是 0）
  static const String adjust = 'ADJUST';
}
