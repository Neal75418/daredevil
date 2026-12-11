// 籌碼異常「法人集中買賣」的參考算法：用共用的補零函式在 Dart 端算出
// 閘門前候選的倍率，給 SQL 版做等價比對。
//
// 純 Dart（不 import flutter_test），量測腳本也能直接 import。
import 'package:daredevil/core/constants/chip_scoring_params.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/institutional_zero_fill.dart';

/// 依共用補零規則算出 [date] 的法人集中買賣候選，回傳 `{代號: 倍率}`。
///
/// - 窗是 `[date − 60, date]`，只比年月日、兩端都含。
/// - 只看 [marketBySymbol] 有的代號、窗內的真實列，再用
///   [InstitutionalZeroFill.byMarket] 補 0。
/// - 每檔由新到舊排：最新一列必須是真實列、日期是 [date]、淨額（外資＋投信
///   ＋自營，空值當 0）不是 0；基準是接下來 30 列，至少 10 列、平均絕對值
///   大於 0；`|今天| > 平均 × 倍率門檻` 才放進結果。
/// - 不排除處置股。
Map<String, double> surgeRatiosFromRows({
  required Map<String, List<DailyInstitutionalEntry>> institutional,
  required Map<String, List<DailyPriceEntry>> prices,
  required Map<String, String> marketBySymbol,
  required Map<String, Set<DateTime>> marketDates,
  required DateTime date,
}) {
  final to = DateTime(date.year, date.month, date.day);
  final from = DateTime(
    date.year,
    date.month,
    date.day - ChipAnomalyParams.institutionalSurgeLookbackDays,
  );
  DateTime day(DateTime d) => DateTime(d.year, d.month, d.day);
  bool inWindow(DateTime d) => !day(d).isBefore(from) && !day(d).isAfter(to);

  final realRows = <String, List<DailyInstitutionalEntry>>{
    for (final MapEntry(key: symbol, value: rows) in institutional.entries)
      if (marketBySymbol.containsKey(symbol))
        symbol: [
          for (final r in rows)
            if (inWindow(r.date)) r,
        ],
  }..removeWhere((_, rows) => rows.isEmpty);
  final real = Set<DailyInstitutionalEntry>.identity()
    ..addAll(realRows.values.expand((rows) => rows));

  final filled = InstitutionalZeroFill.byMarket(
    realRows,
    pricesBySymbol: prices,
    marketBySymbol: marketBySymbol,
    marketDates: marketDates,
    from: from,
    to: to,
  );

  double net(DailyInstitutionalEntry r) =>
      (r.foreignNet ?? 0) + (r.investmentTrustNet ?? 0) + (r.dealerNet ?? 0);

  final result = <String, double>{};
  for (final MapEntry(key: symbol, value: rows) in filled.entries) {
    final newestFirst = List.of(rows)..sort((a, b) => b.date.compareTo(a.date));
    final latest = newestFirst.first;
    if (!real.contains(latest) || day(latest.date) != to) continue;
    final todayNet = net(latest);
    if (todayNet == 0) continue;

    final base = newestFirst.skip(1).take(30).toList();
    if (base.length < 10) continue;
    final avg =
        base.map((r) => net(r).abs()).reduce((a, b) => a + b) / base.length;
    if (avg <= 0) continue;
    if (todayNet.abs() > avg * ChipAnomalyParams.institutionalSurgeMultiplier) {
      result[symbol] = todayNet.abs() / avg;
    }
  }
  return result;
}

/// 從資料庫讀資料後呼叫 [surgeRatiosFromRows]。
///
/// 讀整個 `stock_master`（不分上下市狀態，與 SQL 版的 JOIN 相同）；法人與價格
/// 讀 `[date − 61, date + 2]`，比窗兩端各寬一天：drift 比的是時間點，UTC 資料
/// 在負時差的時區裡，窗起點那天的列早於本地午夜，讀剛好的範圍會被排掉。窗外
/// 的列由 [surgeRatiosFromRows] 排除。
Future<Map<String, double>> surgeReferenceRatios(
  AppDatabase db,
  DateTime date,
) async {
  final from = DateTime(
    date.year,
    date.month,
    date.day - ChipAnomalyParams.institutionalSurgeLookbackDays,
  );
  final readFrom = DateTime(from.year, from.month, from.day - 1);
  final readTo = DateTime(date.year, date.month, date.day + 2);
  final stocks = await db.select(db.stockMaster).get();
  final institutional = await db.getAllInstitutionalInRange(
    startDate: readFrom,
    endDate: readTo,
  );
  final prices = await db.getAllPricesInRange(
    startDate: readFrom,
    endDate: readTo,
  );
  final marketDates = await db.getInstitutionalMarketDates(
    startDate: from,
    endDate: DateTime(date.year, date.month, date.day),
  );
  return surgeRatiosFromRows(
    institutional: institutional,
    prices: prices,
    marketBySymbol: {for (final s in stocks) s.symbol: s.market},
    marketDates: marketDates,
    date: date,
  );
}
