/// 董監連續減持與顯著增持的判斷
///
/// 讀每個資料月一筆的董監持股，用股數增減（`shares_change`）判斷，不用持股
/// 比例。今日頁的兩條董監規則與董監提醒共用這裡。
library;

import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/core/utils/insider_shares.dart';
import 'package:daredevil/data/database/tables/market_data_tables.drift.dart';

/// 董監狀態
class InsiderStatus {
  const InsiderStatus({
    this.hasSellingStreak = false,
    this.sellingStreakMonths = 0,
    this.hasSignificantBuying = false,
    this.buyingChange,
  });

  /// 連續減持是否成立（月數達門檻、合計達最小門檻）
  final bool hasSellingStreak;

  /// 從最新資料月往回，連續減少的月數（最多到門檻月數）
  final int sellingStreakMonths;

  /// 顯著增持是否成立
  final bool hasSignificantBuying;

  /// 最新資料月的增減（個百分點：股數增減 ÷ 發行股數 × 100）；算不出來時
  /// 是 null
  final double? buyingChange;
}

/// 判斷訊號要往回讀到的最早資料月（月序，見 [insiderMonthIndex]）
///
/// 最新資料月最多落後 [FundamentalParams.insiderMaxDataAgeMonths] 個月，再往回
/// [streakMonths] − 1 個月。
int insiderSignalFromMonthIndex(
  DateTime asOf, {
  int streakMonths = FundamentalParams.insiderSellingStreakMonths,
}) =>
    insiderMonthIndex(asOf.year, asOf.month) -
    FundamentalParams.insiderMaxDataAgeMonths -
    (streakMonths - 1);

/// 依同一檔的董監持股列算出 [InsiderStatus]
///
/// [rows] 是同一檔、任意順序，可以多給。只看出表日期不晚於 [asOf] 的列
/// （point-in-time）；最新資料月早於 [asOf] 所在月份 −
/// [FundamentalParams.insiderMaxDataAgeMonths] 時資料太舊，回預設值。
///
/// - 連續減持：從最新資料月往回，增減非 null、< 0、且跟後一個月剛好相鄰
///   就算一個月，遇到不符就停；數到 [streakMonths] 個月、且這幾個月合計占
///   最新發行股數 ≤ −[minChangePct] 個百分點才成立。
/// - 顯著增持：最新資料月的增減占發行股數 ≥ [buyingThresholdPct] 個百分點。
InsiderStatus computeInsiderStatus(
  List<InsiderHoldingEntry> rows, {
  required DateTime asOf,
  int streakMonths = FundamentalParams.insiderSellingStreakMonths,
  double buyingThresholdPct =
      FundamentalParams.insiderSignificantBuyingThreshold,
  double minChangePct = FundamentalParams.insiderMinChangePct,
}) {
  int monthIndexOf(InsiderHoldingEntry row) =>
      insiderMonthIndex(row.dataYear, row.dataMonth);

  final visible = [
    for (final row in rows)
      if (!row.date.isAfter(asOf)) row,
  ]..sort((a, b) => monthIndexOf(a).compareTo(monthIndexOf(b)));
  if (visible.isEmpty) return const InsiderStatus();

  final latest = visible.last;
  final oldestAllowed =
      insiderMonthIndex(asOf.year, asOf.month) -
      FundamentalParams.insiderMaxDataAgeMonths;
  if (monthIndexOf(latest) < oldestAllowed) return const InsiderStatus();

  var streak = 0;
  var streakTotal = 0.0;
  for (var i = visible.length - 1; i >= 0 && streak < streakMonths; i--) {
    final row = visible[i];
    final change = row.sharesChange;
    if (change == null || change >= 0) break;
    final isNewest = i == visible.length - 1;
    if (!isNewest && monthIndexOf(visible[i + 1]) - monthIndexOf(row) != 1) {
      break;
    }
    streak++;
    streakTotal += change;
  }
  final streakPct = insiderChangePct(streakTotal, latest.sharesIssued);
  final hasSellingStreak =
      streak == streakMonths && streakPct != null && streakPct <= -minChangePct;

  final buyingChange = insiderChangePct(
    latest.sharesChange,
    latest.sharesIssued,
  );

  return InsiderStatus(
    hasSellingStreak: hasSellingStreak,
    sellingStreakMonths: streak,
    hasSignificantBuying:
        buyingChange != null && buyingChange >= buyingThresholdPct,
    buyingChange: buyingChange,
  );
}
