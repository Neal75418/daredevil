import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/market_day_fetch_ledger.dart';

/// 交易資料儲存庫介面
///
/// 處理當沖與融資融券資料的查詢、同步與分析功能。
/// 支援測試時的 Mock 及不同實作。
abstract class ITradingRepository {
  // ==================================================
  // 當沖
  // ==================================================

  /// 取得當沖歷史資料
  Future<List<DayTradingEntry>> getDayTradingHistory(
    String symbol, {
    int days = 30,
  });

  /// 從 TWSE 同步全市場當沖資料（上市）
  ///
  /// 上櫃對等見 [syncAllDayTradingFromTpex]（2026-08-23 接上；先前記載的
  /// 「TPEX 當沖端點被 Cloudflare 擋」指的是舊站路徑，櫃買改版後已 302）。
  Future<int> syncAllDayTradingFromTwse({
    DateTime? date,
    bool force = false,
    MarketDayFetchLedger? ledger,
  });

  /// 同步上櫃當沖（TPEx `/www/zh-tw/intraday/stat`，免費無額度）
  ///
  /// 帶 [date] 可指定歷史日（實測回到 2017-01）；不傳日期時取
  /// 最新交易日。寫入日期一律取自回應的 `date`。
  Future<int> syncAllDayTradingFromTpex({
    DateTime? date,
    bool force = false,
    MarketDayFetchLedger? ledger,
  });

  // ==================================================
  // 融資融券
  // ==================================================

  /// 取得融資融券歷史資料
  Future<List<MarginTradingEntry>> getMarginTradingHistory(
    String symbol, {
    int days = 30,
  });

  /// 從 TWSE/TPEX 同步全市場融資融券資料。回傳同步筆數，null 表示已快取（跳過同步）。
  ///
  /// 一個市場失敗時另一個照寫，寫完才把錯誤拋出去。
  Future<int?> syncAllMarginTrading({
    DateTime? date,
    bool force = false,
    MarketDayFetchLedger? ledger,
  });

  /// 回補**指定歷史交易日**、**指定市場**的融資融券資料。
  ///
  /// 與 [syncAllMarginTrading] 的差異：
  /// - 每日路徑刻意不傳日期（TPEx 有 T+1 延遲，端點自動回最新可用日）；
  ///   回補路徑明確指定日期，並丟棄「entry 日期 ≠ 請求日期」的列
  ///   （端點無視日期參數時的防護）。
  /// - [markets] 只抓**確實缺漏**的市場（`MarketCode.twse` / `.tpex`）。
  ///   若無條件抓全部，重寫已存在的市場也會讓回傳筆數 > 0，caller 會誤判
  ///   為「有進度」→ 單一市場端點永久失效時將無限重試、吃光單次上限。
  ///
  /// 回傳**各市場**寫入筆數。caller 需據此逐市場判斷「是否跨過缺漏門檻」——
  /// 合併成單一數字會讓「上市成功、上櫃永久失敗」看起來像有進度。
  ///
  /// 一個市場失敗（限流與網路錯誤以外）時不拋，放在 `error`：拋出會讓 caller
  /// 拿不到另一個市場的筆數，把成功的那邊也當成沒進度。
  Future<({int twseRows, int tpexRows, Object? error})>
  backfillMarginTradingByDate({
    required DateTime date,
    required Set<String> markets,
    MarketDayFetchLedger? ledger,
  });
}
