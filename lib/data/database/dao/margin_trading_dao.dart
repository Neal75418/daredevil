import 'package:drift/drift.dart';

import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/data/database/app_database.drift.dart';
import 'package:daredevil/data/database/dao/price_dao.dart';
import 'package:daredevil/data/database/tables/market_data_tables.drift.dart';

/// 融券增加排行的一列
class ShortSellRankingRow {
  const ShortSellRankingRow({
    required this.symbol,
    required this.name,
    required this.balance,
    required this.change,
  });

  final String symbol;
  final String name;

  /// 融券餘額（張）
  final double balance;

  /// 比前一交易日增加的張數，一定大於 0
  final double change;
}

/// 融券增加排行，增加最多的在前
class ShortSellRanking {
  const ShortSellRanking({required this.date, required this.rows});

  final DateTime date;
  final List<ShortSellRankingRow> rows;
}

/// 融資融券操作
mixin MarginTradingDaoMixin on $AppDatabase, PriceDaoMixin {
  /// 取得股票的融資融券歷史
  Future<List<MarginTradingEntry>> getMarginTradingHistory(
    String symbol, {
    required DateTime startDate,
    DateTime? endDate,
  }) {
    final query = select(marginTrading)
      ..where((t) => t.symbol.equals(symbol))
      ..where((t) => t.date.isBiggerOrEqualValue(startDate));

    if (endDate != null) {
      query.where((t) => t.date.isSmallerOrEqualValue(endDate));
    }

    query.orderBy([(t) => OrderingTerm.asc(t.date)]);
    return query.get();
  }

  /// 取得指定日期的融資融券資料筆數（新鮮度檢查用）
  Future<int> getMarginTradingCountForDate(DateTime date) async {
    // 使用本地時間午夜以匹配資料庫儲存格式
    final startOfDay = DateContext.normalize(date);
    final endOfDay = startOfDay.add(const Duration(days: 1));
    final countExpr = marginTrading.symbol.count();
    final query = selectOnly(marginTrading)
      ..addColumns([countExpr])
      ..where(marginTrading.date.isBiggerOrEqualValue(startOfDay))
      ..where(marginTrading.date.isSmallerThanValue(endOfDay));
    final result = await query.getSingle();
    return result.read(countExpr) ?? 0;
  }

  /// 窗內各（交易日, 市場）的融資融券筆數（缺漏日回補掃描用）。
  ///
  /// 一次 GROUP BY 取代逐 (日, 市場) 的 [countMarginTradingByDateAndMarket]——40 天窗
  /// 每輪每日更新累積 ~140 次逐日 COUNT（2026-08-29 效能稽核 #4，
  /// getPriceCountsByDayAndMarket 批次化前例的 sibling）。
  /// 回傳 market → 'yyyy-MM-dd' → 筆數；無資料的 (日, 市場) 不在 Map
  /// （caller 以 `?? 0` 處理）。日期鍵取儲存文字前綴（全庫皆本地午夜，
  /// 與逐日精確比對等價，由真 DB 對照測試釘住）。
  Future<Map<String, Map<String, int>>> getMarginTradingCountsByDayAndMarket({
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final rows = await customSelect(
      '''
      SELECT substr(t.date, 1, 10) AS d, sm.market AS market, COUNT(*) AS n
      FROM margin_trading t
      INNER JOIN stock_master sm ON t.symbol = sm.symbol
      WHERE t.date >= ? AND t.date <= ?
      GROUP BY d, market
      ''',
      variables: [
        Variable.withDateTime(startDate),
        Variable.withDateTime(endDate),
      ],
      readsFrom: {marginTrading, stockMaster},
    ).get();

    final result = <String, Map<String, int>>{};
    for (final row in rows) {
      result.putIfAbsent(row.read<String>('market'), () => {})[row.read<String>(
        'd',
      )] = row.read<int>(
        'n',
      );
    }
    return result;
  }

  /// 計算某日、某市場（TWSE / TPEx）的融資融券筆數
  ///
  /// 缺漏日回補的偵測用。**必須 per-market**：合併門檻
  /// （`DataFreshness.fullMarketThreshold` = 1500）是以上市+上櫃合計校準的，
  /// 但上市單邊約 1,280 筆——若上櫃端點失敗、只寫進上市，合併筆數仍低於門檻，
  /// 該日會被永遠判為缺漏而無限重抓。與
  /// [PriceDaoMixin.countPricesByDateAndMarket] 同模式。
  Future<int> countMarginTradingByDateAndMarket(
    DateTime date,
    String market,
  ) async {
    final startOfDay = DateContext.normalize(date);
    final endOfDay = startOfDay.add(const Duration(days: 1));
    final result = await customSelect(
      '''
      SELECT COUNT(*) as cnt
      FROM margin_trading mt
      INNER JOIN stock_master sm ON mt.symbol = sm.symbol
      WHERE mt.date >= ? AND mt.date < ? AND sm.market = ?
      ''',
      variables: [
        Variable.withDateTime(startOfDay),
        Variable.withDateTime(endOfDay),
        Variable.withString(market),
      ],
    ).getSingle();
    return result.read<int>('cnt');
  }

  /// 融券增加排行：上市、上櫃一起，依融券餘額比前一交易日多幾張排
  ///
  /// - 增減用兩天的餘額相減，不用「融券賣出 − 回補」：現券償還也會讓餘額
  ///   變少，那兩欄看不出來
  /// - 用當天與前一交易日兩個市場都到齊的最新一天：當天缺一個市場只排得到
  ///   另一個，前一交易日缺就算不出一天的增減
  /// - 只列有增加的。ETF 不列，與法人買賣超排行一致：融券賣出 ETF 多是避險，
  ///   反向 ETF 的意思還相反
  ///
  /// 找不到符合的日子回 null。
  Future<ShortSellRanking?> getShortSellRanking({int limit = 50}) async {
    final days = await _latestCompleteMarginDays();
    if (days == null) return null;
    final (:date, :previous) = days;

    final rows = await customSelect(
      '''
      SELECT cur.symbol, sm.name, cur.short_balance AS balance,
             cur.short_balance - prev.short_balance AS change
      FROM margin_trading cur
      INNER JOIN margin_trading prev ON prev.symbol = cur.symbol
        AND prev.date >= ? AND prev.date < ?
      INNER JOIN stock_master sm ON sm.symbol = cur.symbol AND sm.is_active = 1
      WHERE cur.date >= ? AND cur.date < ?
        AND cur.symbol NOT LIKE '00%'
        AND cur.short_balance > prev.short_balance
      ORDER BY change DESC, cur.symbol
      LIMIT ?
      ''',
      variables: [
        Variable.withDateTime(previous),
        Variable.withDateTime(_dayAfter(previous)),
        Variable.withDateTime(date),
        Variable.withDateTime(_dayAfter(date)),
        Variable.withInt(limit),
      ],
      readsFrom: {marginTrading, stockMaster},
    ).get();

    return ShortSellRanking(
      date: date,
      rows: [
        for (final row in rows)
          ShortSellRankingRow(
            symbol: row.read<String>('symbol'),
            name: row.read<String>('name'),
            balance: row.read<double>('balance'),
            change: row.read<double>('change'),
          ),
      ],
    );
  }

  /// 融資融券兩個市場都到齊、前一交易日也到齊的最新一天
  ///
  /// 交易日看有沒有行情或融資融券，不看行事曆：臨時停市（颱風）要過一陣子才
  /// 會補進行事曆。所以行情與融資融券都沒抓到的那天看不出來，會當成休市，
  /// 補到之前增減算的是兩天的變化。
  Future<({DateTime date, DateTime previous})?>
  _latestCompleteMarginDays() async {
    // 不用 drift 的 max()：它回傳 UTC 時間，取年月日會少一天
    final latest = (await customSelect(
      'SELECT MAX(date) AS max_date FROM margin_trading',
      readsFrom: {marginTrading},
    ).getSingle()).read<DateTime?>('max_date');
    if (latest == null) return null;
    final end = DateContext.normalize(latest);
    final start = end.subtract(
      const Duration(days: DataFreshness.shortSellRankingLookbackDays),
    );

    final margin = await getMarginTradingCountsByDayAndMarket(
      startDate: start,
      endDate: end,
    );
    final priced = await getPriceCountsByDayAndMarket(
      startDate: start,
      endDate: end,
    );

    bool arrived(String day) => const [MarketCode.twse, MarketCode.tpex].every((
      market,
    ) {
      final rows = margin[market]?[day] ?? 0;
      final prices = priced[market]?[day] ?? 0;
      return rows > 0 && rows >= prices * DataFreshness.marginArrivedMinRatio;
    });

    final days = {
      for (final counts in [...margin.values, ...priced.values]) ...counts.keys,
    }.toList()..sort((a, b) => b.compareTo(a));
    for (var i = 0; i + 1 < days.length; i++) {
      if (arrived(days[i]) && arrived(days[i + 1])) {
        return (
          date: DateTime.parse(days[i]),
          previous: DateTime.parse(days[i + 1]),
        );
      }
    }
    return null;
  }

  static DateTime _dayAfter(DateTime day) =>
      DateTime(day.year, day.month, day.day + 1);

  /// 批次新增融資融券資料
  Future<void> insertMarginTradingData(
    List<MarginTradingCompanion> entries,
  ) async {
    await batch((b) {
      for (final entry in entries) {
        b.insert(marginTrading, entry, mode: InsertMode.insertOrReplace);
      }
    });
  }
}
