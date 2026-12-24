import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/data/database/tables/daily_institutional.drift.dart';
import 'package:daredevil/data/database/tables/daily_price.drift.dart';

/// 法人資料「沒有列＝那天三方都是 0」的補零。
///
/// 交易所對當天沒有法人進出的股票不發列，DB 也不存全 0 的列，所以讀取端
/// 沿著列走（連續天數、最近 N 天）之前要先把那些日子補回 0，否則會把
/// 不相鄰的兩天接成「連續」。
///
/// 一天 d 補一列 0，條件全部成立：
/// - d 在呼叫端給的交易日裡（畫面讀取端用 [tradedDates] 挑有成交的日子）
/// - 這檔所屬市場 d 的法人已到（[forSymbol] 的 `coveredDays`；畫面讀取端用
///   `getInstitutionalMarketDates`）——上市、上櫃的法人資料公布時間不同，
///   只有一個市場到了的那段時間，另一個市場的股票不補
/// - 這檔 d 沒有列
/// - d 在 `from`～`to` 之間（有給的那端才限制，兩端都含）
///
/// 窗內一列都沒有的股票不補：讀取端以「沒有法人列」判定資料不足，補成一整排
/// 0 會把「沒資料」偽裝成「法人都沒動作」。
///
/// 評分（`BatchDataBuilder.fillNoActivityDays`）也呼叫 [forSymbol]，但交易日
/// 用任何價格列、市場日期用兩市場合併、不限日期區間，與畫面讀取端不同。
abstract final class InstitutionalZeroFill {
  /// 收盤價不是空值的價格列的日期（原樣、照輸入順序）。
  ///
  /// 收盤價空值的列是沒有成交的日子，不算交易日。
  static List<DateTime> tradedDates(Iterable<DailyPriceEntry> prices) => [
    for (final p in prices)
      if (p.close != null) p.date,
  ];

  /// 補一檔的法人列。
  ///
  /// [coveredDays] 是這檔所屬市場法人已到的日期。
  /// 日期一律只比年月日（等同 [DateContext.normalize] 後比較），呼叫端不必先
  /// 正規化；補出來的列用 [tradingDays] 的原值。沒補時回傳原本的 [rows]；
  /// 有補時依日期升冪。
  ///
  /// 一次補多檔時傳同一個 [dayKeys]（見 [DayKeyCache]）；沒傳就每次呼叫自建。
  static List<DailyInstitutionalEntry> forSymbol(
    List<DailyInstitutionalEntry> rows, {
    required Iterable<DateTime> tradingDays,
    required Set<DateTime> coveredDays,
    DateTime? from,
    DateTime? to,
    DayKeyCache? dayKeys,
  }) {
    if (rows.isEmpty) return rows;

    final keys = dayKeys ?? DayKeyCache();
    final lower = from == null ? null : keys.of(from);
    final upper = to == null ? null : keys.of(to);
    final covered = {for (final c in coveredDays) keys.of(c)};
    final seen = {for (final r in rows) keys.of(r.date)};
    final symbol = rows.first.symbol;
    final fills = <DailyInstitutionalEntry>[];

    for (final d in tradingDays) {
      final day = keys.of(d);
      if (lower != null && day < lower) continue;
      if (upper != null && day > upper) continue;
      if (!covered.contains(day)) continue;
      if (!seen.add(day)) continue;
      fills.add(
        DailyInstitutionalEntry(
          symbol: symbol,
          date: d,
          foreignNet: 0,
          investmentTrustNet: 0,
          dealerNet: 0,
        ),
      );
    }

    if (fills.isEmpty) return rows;
    return [...rows, ...fills]..sort((a, b) => a.date.compareTo(b.date));
  }

  /// 補多檔的法人列，每檔用它所屬市場的日期。
  ///
  /// 只處理 [rowsBySymbol] 有的股票；[marketBySymbol] 查不到市場的原樣回傳。
  /// 交易日由 [pricesBySymbol] 經 [tradedDates] 挑。
  static Map<String, List<DailyInstitutionalEntry>> byMarket(
    Map<String, List<DailyInstitutionalEntry>> rowsBySymbol, {
    required Map<String, List<DailyPriceEntry>> pricesBySymbol,
    required Map<String, String> marketBySymbol,
    required Map<String, Set<DateTime>> marketDates,
    DateTime? from,
    DateTime? to,
  }) {
    final keys = DayKeyCache();
    return {
      for (final MapEntry(key: symbol, value: rows) in rowsBySymbol.entries)
        symbol: switch (marketBySymbol[symbol]) {
          null => rows,
          final market => forSymbol(
            rows,
            tradingDays: tradedDates(
              pricesBySymbol[symbol] ?? const <DailyPriceEntry>[],
            ),
            coveredDays: marketDates[market] ?? const <DateTime>{},
            from: from,
            to: to,
            dayKeys: keys,
          ),
        },
    };
  }
}

/// 日期 → 年月日組成的整數鍵（比較結果與 [DateContext.normalize] 後的
/// DateTime 相同），以瞬間查表。
///
/// 本地 DateTime 第一次讀年月日要查一次時區（結果只快取在那個物件上），而 DB 讀出的
/// 每一列都是新物件：補全市場時每列查一次會讓評分多花上百毫秒。同一批補零共用
/// 一個快取，每個不同的瞬間只查一次。只在一批呼叫內使用、不要存成 static：
/// 裝置換時區後，舊的鍵會是錯的。
final class DayKeyCache {
  final _local = <int, int>{};
  final _utc = <int, int>{};

  /// [d] 自己的年月日（UTC 物件用 UTC 的年月日，與 normalize 相同）。
  int of(DateTime d) => (d.isUtc ? _utc : _local)[d.microsecondsSinceEpoch] ??=
      d.year * 10000 + d.month * 100 + d.day;
}
