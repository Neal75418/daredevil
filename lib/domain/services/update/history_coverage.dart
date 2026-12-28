import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/data/database/app_database.dart';

/// 某市場某日「已補齊」所需的最低筆數（市場股數 × 覆蓋比例，無條件進位）
int coverageThreshold(int marketStockCount) =>
    (marketStockCount * ApiConfig.historicalMarketDayMinCoverageRatio).ceil();

/// 回補窗內缺漏的（日, 市場），由新到舊。
///
/// 「歷史資料補齊」的**唯一定義**：窗 `[endDay - historyRequiredDays,
/// endDay - 1]` 內每個交易日、每個有門檻的市場，該日筆數達
/// [thresholds]（市場股數 × [ApiConfig.historicalMarketDayMinCoverageRatio]）
/// 才算補齊。每日更新的市場日回補與一次抓完（`HistoryCatchUp`）共用這一份，
/// 兩邊才不會一個說補齊了、另一個還在補。
///
/// [dayCounts]：市場 → `yyyy-MM-dd` → 筆數。
List<(DateTime, String)> findMissingMarketDays({
  required DateTime endDay,
  required Map<String, int> thresholds,
  required Map<String, Map<String, int>> dayCounts,
}) {
  final end = DateTime(endDay.year, endDay.month, endDay.day);
  final windowStart = end.subtract(
    const Duration(days: RuleParams.historyRequiredDays),
  );
  final missing = <(DateTime, String)>[];
  for (
    var day = end.subtract(const Duration(days: 1));
    !day.isBefore(windowStart);
    day = day.subtract(const Duration(days: 1))
  ) {
    if (!TaiwanCalendar.isTradingDay(day)) continue;
    final dayKey = DateContext.formatYmd(day);
    for (final MapEntry(key: market, value: threshold) in thresholds.entries) {
      final count = dayCounts[market]?[dayKey] ?? 0;
      if (count < threshold) missing.add((day, market));
    }
  }
  return missing;
}

/// 過去的行情補了多少（已補齊的（日, 市場）數 / 回補窗內總數）
class HistoryCoverage {
  const HistoryCoverage({required this.covered, required this.total});

  factory HistoryCoverage.from({
    required DateTime endDay,
    required Map<String, int> thresholds,
    required Map<String, Map<String, int>> dayCounts,
  }) {
    final total = findMissingMarketDays(
      endDay: endDay,
      thresholds: thresholds,
      dayCounts: const {},
    ).length;
    final missing = findMissingMarketDays(
      endDay: endDay,
      thresholds: thresholds,
      dayCounts: dayCounts,
    ).length;
    return HistoryCoverage(covered: total - missing, total: total);
  }

  final int covered;
  final int total;

  int get missing => total - covered;
}

/// 回補窗的右端（不含）：`min(今天, dataDate 隔天)`。
///
/// 資料只是落後幾天時，最近幾天的 0 筆是落後提示的事、不是「歷史沒補齊」，
/// 算進來會讓兩條提示同時出現。
DateTime historyEndDay(DateTime now, {required DateTime dataDate}) {
  final today = DateTime(now.year, now.month, now.day);
  final afterData = DateTime(dataDate.year, dataDate.month, dataDate.day + 1);
  return afterData.isBefore(today) ? afterData : today;
}

/// 從 DB 計算目前補了多少，窗口右端見 [historyEndDay]。
///
/// 一次 GROUP BY 查詢（實測 660 MB DB 熱快取約 0.4 秒，在 drift 背景
/// isolate），呼叫端只在 DB 有變時重算。
Future<HistoryCoverage> loadHistoryCoverage(
  AppDatabase db,
  DateTime now, {
  required DateTime dataDate,
}) async {
  final endDay = historyEndDay(now, dataDate: dataDate);
  final thresholds = await _loadThresholds(db);
  if (thresholds.isEmpty) return const HistoryCoverage(covered: 0, total: 0);
  final dayCounts = await db.getPriceCountsByDayAndMarket(
    startDate: endDay.subtract(
      const Duration(days: RuleParams.historyRequiredDays),
    ),
    endDate: endDay,
  );
  return HistoryCoverage.from(
    endDay: endDay,
    thresholds: thresholds,
    dayCounts: dayCounts,
  );
}

/// [from]～[to]（都含）之間，每個市場的行情都到齊的最新一天；沒有時是 null。
Future<DateTime?> loadLatestCompleteDay(
  AppDatabase db, {
  required DateTime from,
  required DateTime to,
}) async {
  final thresholds = await _loadThresholds(db);
  final dayCounts = await db.getPriceCountsByDayAndMarket(
    startDate: from,
    endDate: to,
  );
  final days = {for (final counts in dayCounts.values) ...counts.keys}.toList()
    ..sort();
  for (final day in days.reversed) {
    if (thresholds.entries.every(
      (e) => (dayCounts[e.key]?[day] ?? 0) >= e.value,
    )) {
      return DateTime.parse(day);
    }
  }
  return null;
}

/// 市場 → 一天要有幾筆才算齊。主檔還沒有股票的市場不列
Future<Map<String, int>> _loadThresholds(AppDatabase db) async {
  final thresholds = <String, int>{};
  for (final market in [MarketCode.twse, MarketCode.tpex]) {
    final stocks = await db.getStocksByMarket(market);
    if (stocks.isEmpty) continue;
    thresholds[market] = coverageThreshold(stocks.length);
  }
  return thresholds;
}
