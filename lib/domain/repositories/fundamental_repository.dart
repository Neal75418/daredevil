/// 整市場回補營收與估值的介面，供 `tool/backfill` 注入測試替身。
///
/// 每日更新直接用實作類別，其餘方法不在這裡。
abstract class IFundamentalRepository {
  /// 月營收檔案；[catchUp] 時沒抓過的月份一次抓完，否則一輪只抓幾個
  Future<int> syncRevenueFiles({bool catchUp});

  /// 指定日期的上市估值（PE/PB/殖利率），那天沒有資料回 0
  Future<int> syncTwseValuationForDate(DateTime date);

  /// 指定日期的上櫃估值，那天沒有資料回 0
  Future<int> syncTpexValuationForDate(DateTime date);
}
