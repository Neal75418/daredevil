import 'package:drift/drift.dart';

import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/data/database/app_database.drift.dart';
import 'package:daredevil/data/database/institutional_zero_fill.dart';
import 'package:daredevil/data/database/tables/daily_institutional.drift.dart';
import 'package:daredevil/data/database/tables/daily_price.drift.dart';

/// 法人買賣超排行(單一機構視角的一列)
class InstitutionalRankingRow {
  const InstitutionalRankingRow({
    required this.symbol,
    required this.name,
    required this.market,
    required this.netShares,
    required this.netAmount,
    required this.streakDays,
    required this.isDualSide,
  });

  final String symbol;
  final String name;
  final String market;

  /// 該機構淨買賣超(股;賣超為負)
  final double netShares;

  /// 淨買賣超金額(元;netShares × 當日收盤,賣超為負)
  final double netAmount;

  /// 連買/連賣天數(交易日連續同號計,含最新日;這檔有成交、所屬市場當天有
  /// 法人資料卻沒列的日子算 0,會中斷)
  final int streakDays;

  /// 外資與投信同日同向(買榜=雙買、賣榜=雙賣)——最強共識訊號
  final bool isDualSide;
}

/// 法人買賣超排行(最新資料日的四視角)
class InstitutionalRanking {
  const InstitutionalRanking({
    required this.date,
    required this.foreignBuy,
    required this.foreignSell,
    required this.trustBuy,
    required this.trustSell,
  });

  final DateTime date;
  final List<InstitutionalRankingRow> foreignBuy;
  final List<InstitutionalRankingRow> foreignSell;
  final List<InstitutionalRankingRow> trustBuy;
  final List<InstitutionalRankingRow> trustSell;
}

/// 每日三大法人進出資料操作
mixin InstitutionalDaoMixin on $AppDatabase {
  /// 取得股票的法人資料歷史
  ///
  /// 回傳原始列：這檔有成交、所屬市場當天有法人資料卻沒有列的日子，三方都是 0
  /// （交易所不發、DB 也不存全 0 的列）。
  /// 要沿著列走（連續天數、最近 N 天）的讀取端先用 `InstitutionalZeroFill` 補零。
  Future<List<DailyInstitutionalEntry>> getInstitutionalHistory(
    String symbol, {
    required DateTime startDate,
    DateTime? endDate,
  }) {
    final query = select(dailyInstitutional)
      ..where((t) => t.symbol.equals(symbol))
      ..where((t) => t.date.isBiggerOrEqualValue(startDate));

    if (endDate != null) {
      query.where((t) => t.date.isSmallerOrEqualValue(endDate));
    }

    query.orderBy([(t) => OrderingTerm.asc(t.date)]);

    return query.get();
  }

  /// 批次新增法人資料
  Future<void> insertInstitutionalData(
    List<DailyInstitutionalCompanion> entries,
  ) async {
    await batch((b) {
      for (final entry in entries) {
        b.insert(dailyInstitutional, entry, mode: InsertMode.insertOrReplace);
      }
    });
  }

  /// 批次取得多檔股票的法人資料（批次查詢）
  ///
  /// 回傳 symbol -> 法人資料列表 的 Map，依日期升冪排序
  ///
  /// 回傳原始列：這檔有成交、所屬市場當天有法人資料卻沒有列的日子，三方都是 0
  /// （交易所不發、DB 也不存全 0 的列）。
  /// 要沿著列走（連續天數、最近 N 天）的讀取端先用 `InstitutionalZeroFill` 補零。
  Future<Map<String, List<DailyInstitutionalEntry>>>
  getInstitutionalHistoryBatch(
    List<String> symbols, {
    required DateTime startDate,
    DateTime? endDate,
  }) async {
    if (symbols.isEmpty) return {};

    final query = select(dailyInstitutional)
      ..where((t) => t.symbol.isIn(symbols))
      ..where((t) => t.date.isBiggerOrEqualValue(startDate));

    if (endDate != null) {
      query.where((t) => t.date.isSmallerOrEqualValue(endDate));
    }

    query.orderBy([
      (t) => OrderingTerm.asc(t.symbol),
      (t) => OrderingTerm.asc(t.date),
    ]);

    final results = await query.get();

    // 依 symbol 分組
    final grouped = <String, List<DailyInstitutionalEntry>>{};
    for (final entry in results) {
      grouped.putIfAbsent(entry.symbol, () => []).add(entry);
    }

    return grouped;
  }

  /// 全市場法人資料範圍查詢（無 symbol 過濾），依 symbol 分組
  ///
  /// 族群排行需要全市場（~2,500 檔）近幾個交易日的法人淨買賣。
  /// [getInstitutionalHistoryBatch] 走 `symbol IN (...)`，SQLite 變數上限
  /// 撐不住全市場清單 → 提供無過濾版本（與 PriceDao.getAllPricesInRange
  /// 同款設計）。
  ///
  /// 回傳原始列：這檔有成交、所屬市場當天有法人資料卻沒有列的日子，三方都是 0
  /// （交易所不發、DB 也不存全 0 的列）。
  /// 要沿著列走（連續天數、最近 N 天）的讀取端先用 `InstitutionalZeroFill` 補零。
  Future<Map<String, List<DailyInstitutionalEntry>>>
  getAllInstitutionalInRange({
    required DateTime startDate,
    DateTime? endDate,
  }) async {
    final query = select(dailyInstitutional)
      ..where((t) => t.date.isBiggerOrEqualValue(startDate));

    if (endDate != null) {
      query.where((t) => t.date.isSmallerOrEqualValue(endDate));
    }

    query.orderBy([
      (t) => OrderingTerm.asc(t.symbol),
      (t) => OrderingTerm.asc(t.date),
    ]);

    final results = await query.get();

    final grouped = <String, List<DailyInstitutionalEntry>>{};
    for (final entry in results) {
      grouped.putIfAbsent(entry.symbol, () => []).add(entry);
    }
    return grouped;
  }

  /// 各市場（`stock_master.market`，含已下市）有法人列的日期，值是本地午夜。
  /// 最新那天另外用 [getInstitutionalPendingMarkets] 排除還沒到的市場；更早
  /// 的日子只看有沒有列。
  ///
  /// 補零時判斷「這檔所屬市場當天有資料」用：上市、上櫃的法人資料公布時間
  /// 不同，只有一個市場到了的那段時間，另一個市場的股票不能補 0。
  /// [startDate]、[endDate] 只看日期、兩端都含；沒給 [endDate] 就沒有上界。
  Future<Map<String, Set<DateTime>>> getInstitutionalMarketDates({
    required DateTime startDate,
    DateTime? endDate,
  }) async {
    // 存的是 ISO 文字（本地日期帶 offset）：用前 10 碼當日期，邊界也用 10 碼
    // 字串比，才走得到 date 索引；date()／strftime 會先換成 UTC、日期會錯。
    final rows = await customSelect(
      'SELECT DISTINCT sm.market AS market, substr(di.date, 1, 10) AS d '
      'FROM daily_institutional di '
      'INNER JOIN stock_master sm ON sm.symbol = di.symbol '
      'WHERE di.date >= ?${endDate == null ? '' : ' AND di.date < ?'}',
      variables: [
        Variable.withString(DateContext.formatYmd(startDate)),
        if (endDate != null)
          Variable.withString(
            DateContext.formatYmd(
              DateTime(endDate.year, endDate.month, endDate.day + 1),
            ),
          ),
      ],
      readsFrom: {dailyInstitutional, stockMaster},
    ).get();

    final result = <String, Set<DateTime>>{};
    for (final row in rows) {
      result
          .putIfAbsent(row.read<String>('market'), () => <DateTime>{})
          .add(DateTime.parse(row.read<String>('d')));
    }

    final days = {for (final d in result.values) ...d};
    if (days.isNotEmpty) {
      final latest = days.reduce((a, b) => a.isAfter(b) ? a : b);
      for (final market in await getInstitutionalPendingMarkets(latest)) {
        result[market]?.remove(latest);
      }
    }
    return result;
  }

  /// 取得指定日期的法人資料筆數
  Future<int> getInstitutionalCountForDate(DateTime date) async {
    final countExpr = dailyInstitutional.symbol.count();
    final query = selectOnly(dailyInstitutional)
      ..addColumns([countExpr])
      ..where(dailyInstitutional.date.equals(date));
    final result = await query.getSingle();
    return result.read(countExpr) ?? 0;
  }

  /// 清除所有法人資料
  ///
  /// 用於修正單位錯誤後重新同步資料
  Future<int> clearAllInstitutionalData() async {
    return await (delete(dailyInstitutional)).go();
  }

  /// 刪除 [day] 當天指定代號的法人列（整天範圍，涵蓋變體時間戳）
  ///
  /// 給「定案回應明確列出、但三法人淨額全為 0」的代號用：DB 不存全 0 列，
  /// 讀取端把「沒有列」當成 0，所以初值非 0 的舊列必須刪掉。
  Future<int> deleteInstitutionalRows({
    required DateTime day,
    required Set<String> symbols,
  }) {
    if (symbols.isEmpty) return Future.value(0);
    final start = DateTime(day.year, day.month, day.day);
    final end = DateTime(day.year, day.month, day.day + 1);
    return (delete(dailyInstitutional)..where(
          (t) =>
              t.date.isBiggerOrEqualValue(start) &
              t.date.isSmallerThanValue(end) &
              t.symbol.isIn(symbols),
        ))
        .go();
  }

  /// 計算某交易日、某市場已寫入的法人資料筆數（backfill per-day resume
  /// 判斷用，與 [PriceDaoMixin.countPricesByDateAndMarket] 同模式）
  Future<int> countInstitutionalByDateAndMarket(
    DateTime date,
    String market,
  ) async {
    final result = await customSelect(
      'SELECT COUNT(*) AS cnt FROM daily_institutional di '
      'INNER JOIN stock_master sm ON di.symbol = sm.symbol '
      'WHERE di.date = ? AND sm.market = ?',
      variables: [Variable.withDateTime(date), Variable.withString(market)],
    ).getSingle();
    return result.read<int>('cnt');
  }

  /// 某日法人還沒到的市場（[MarketCode]；都到了回空集合）
  ///
  /// 上市法人比上櫃晚公布，15:30 那輪更新常只寫入上櫃。今日訊號、掃描頁、
  /// 收盤摘要用它標「哪個市場的法人未到」；法人排行的基準日、補零的
  /// 「市場當天有資料」、大盤總覽的每日淨額也用它判斷最新那天。
  ///
  /// 跟同一天有價格的檔數比，不是「有任何一列就算到」：上櫃轉上市當天，
  /// 上櫃的法人表仍有那檔，而 `stock_master` 已經記成上市，只看有沒有會把
  /// 上市誤判成已到。某市場當天沒有價格列時沒得比，有任何一列就算到。
  /// 日期用整日範圍，涵蓋帶時間分量的列（與
  /// [PriceDaoMixin.countPricesInDayAndMarket] 同一做法）。
  Future<Set<String>> getInstitutionalPendingMarkets(DateTime date) async {
    final start = DateTime(date.year, date.month, date.day);
    final end = start
        .add(const Duration(days: 1))
        .subtract(const Duration(milliseconds: 1));
    final rows = await customSelect(
      'SELECT sm.market AS market, SUM(t.inst) AS inst, '
      'SUM(1 - t.inst) AS priced FROM ('
      'SELECT symbol, 1 AS inst FROM daily_institutional '
      'WHERE date >= ?1 AND date <= ?2 '
      'UNION ALL SELECT symbol, 0 AS inst FROM daily_price '
      'WHERE date >= ?1 AND date <= ?2'
      ') t INNER JOIN stock_master sm ON sm.symbol = t.symbol '
      'GROUP BY sm.market',
      variables: [Variable.withDateTime(start), Variable.withDateTime(end)],
      readsFrom: {dailyInstitutional, dailyPrice, stockMaster},
    ).get();
    final counts = {
      for (final r in rows)
        r.read<String>('market'): (
          inst: r.read<int>('inst'),
          priced: r.read<int>('priced'),
        ),
    };
    return {
      for (final market in const [MarketCode.twse, MarketCode.tpex])
        if (counts[market] case final c
            when c == null ||
                c.inst < c.priced * DataFreshness.institutionalArrivedMinRatio)
          market,
    };
  }

  /// 上市股票有法人列的最新日期（資料庫存的原字串）；[before]（YYYY-MM-DD）
  /// 給定時只看比那天早的
  Future<String?> _latestTwseInstitutionalDate({String? before}) async {
    final row = await customSelect(
      'SELECT MAX(di.date) AS d FROM daily_institutional di '
      'JOIN stock_master sm ON sm.symbol = di.symbol '
      "WHERE sm.market = 'TWSE'${before == null ? '' : ' AND di.date < ?'}",
      variables: [if (before != null) Variable.withString(before)],
      readsFrom: {dailyInstitutional, stockMaster},
    ).getSingle();
    return row.readNullable<String>('d');
  }

  /// 法人買賣超排行(2026-08-05,盤後籌碼排行頁)。
  ///
  /// 口徑:
  /// - 排序鍵=金額(淨股數 × 當日收盤)——跨價位可比;張數並列供顯示
  /// - 連買天數:交易日連續同號,含最新日(90 日回看窗);沒有列的日子照
  ///   `InstitutionalZeroFill` 補 0 後才數,沒進出那天會中斷
  /// - 雙買/雙賣:外資與投信同日同向
  /// - 自營刻意不做(避險盤污染+持續性差,2026-08-05 設計定稿)
  /// - 只列 active 股票;無當日收盤價者無法計金額,不進榜
  Future<InstitutionalRanking?> getInstitutionalRanking({
    int limit = 50,
  }) async {
    // 基準日=「上市資料已到」的最新日,不是裸 MAX(date):TPEx 法人
    // ~15:00 先發布、TWSE ~16:00 後——15:30 輪之後、上市到之前的
    // 時段裸 MAX 會指向只有上櫃的半套日,外資榜整排只剩上櫃股。
    // 上市較晚發布,它到了=兩市場都齊(2026-08-05 實測過渡態後修正)。
    var latestStr = await _latestTwseInstitutionalDate();
    while (latestStr != null) {
      final day = latestStr.substring(0, 10);
      final pending = await getInstitutionalPendingMarkets(DateTime.parse(day));
      if (!pending.contains(MarketCode.twse)) break;
      latestStr = await _latestTwseInstitutionalDate(before: day);
    }
    if (latestStr == null) return null;

    final rows = await customSelect(
      'SELECT di.symbol, sm.name, sm.market, '
      '       di.foreign_net, di.investment_trust_net, dp.close '
      'FROM daily_institutional di '
      'JOIN stock_master sm ON sm.symbol = di.symbol AND sm.is_active = 1 '
      'JOIN daily_price dp ON dp.symbol = di.symbol AND dp.date = di.date '
      // ETF(00 開頭)不進榜:法人對 ETF 的買賣是申購/造市的機制性
      // 行為(投信買 0050 常為自家申購),非選股觀點;與掃描器排除
      // ETF 的口徑一致(2026-08-05 實機複查:0050/0056/00947 曾入榜)
      'WHERE di.date = ? AND dp.close IS NOT NULL '
      "AND di.symbol NOT LIKE '00%'",
      variables: [Variable.withString(latestStr)],
      readsFrom: {dailyInstitutional, stockMaster, dailyPrice},
    ).get();
    if (rows.isEmpty) return null;

    final parsed = rows
        .map(
          (r) => (
            symbol: r.read<String>('symbol'),
            name: r.read<String>('name'),
            market: r.read<String>('market'),
            foreignNet: r.readNullable<double>('foreign_net'),
            trustNet: r.readNullable<double>('investment_trust_net'),
            close: r.read<double>('close'),
          ),
        )
        .toList();

    // 四視角各自取 top,先選出需要算連買天數的 symbol 聯集
    List<T> topBy<T>(
      List<T> list,
      double Function(T) key, {
      required bool descending,
    }) {
      final sorted = List.of(list)
        ..sort(
          (a, b) =>
              descending ? key(b).compareTo(key(a)) : key(a).compareTo(key(b)),
        );
      return sorted.take(limit).toList();
    }

    final fBuy = topBy(
      parsed.where((r) => (r.foreignNet ?? 0) > 0).toList(),
      (r) => r.foreignNet! * r.close,
      descending: true,
    );
    final fSell = topBy(
      parsed.where((r) => (r.foreignNet ?? 0) < 0).toList(),
      (r) => r.foreignNet! * r.close,
      descending: false,
    );
    final tBuy = topBy(
      parsed.where((r) => (r.trustNet ?? 0) > 0).toList(),
      (r) => r.trustNet! * r.close,
      descending: true,
    );
    final tSell = topBy(
      parsed.where((r) => (r.trustNet ?? 0) < 0).toList(),
      (r) => r.trustNet! * r.close,
      descending: false,
    );

    // 連買天數:只為榜上 symbol 算(90 日回看;下界用 10 碼日期字串比較,
    // 避開儲存格式的時區後綴差異;上界是基準日存的原字串)
    final symbols = <String>{
      for (final r in [...fBuy, ...fSell, ...tBuy, ...tSell]) r.symbol,
    };
    final latestDay = DateTime.parse(latestStr.substring(0, 10));
    final cutoff = latestDay
        .subtract(const Duration(days: 90))
        .toIso8601String()
        .substring(0, 10);
    final cutoffDay = DateTime.parse(cutoff);
    // 上界鎖基準日(2026-08-05 複審 High #4):TPEx 法人比 TWSE 早發布,
    // 過渡態(上市法人到之前)DB 已有比基準日更新的上櫃列;無上界時最新
    // 一列是那筆,streak 與榜單的量口徑錯開一天(live 實測 8 檔錯 5 檔)。
    final histRows = symbols.isEmpty
        ? const <QueryRow>[]
        : await customSelect(
            'SELECT * FROM daily_institutional '
            "WHERE symbol IN (${List.filled(symbols.length, '?').join(', ')}) "
            "AND date >= '$cutoff' AND date <= ? "
            'ORDER BY symbol, date',
            variables: [
              for (final sym in symbols) Variable.withString(sym),
              Variable.withString(latestStr),
            ],
            readsFrom: {dailyInstitutional},
          ).get();

    final histBySymbol = <String, List<DailyInstitutionalEntry>>{};
    for (final r in histRows) {
      // 經 Drift 轉成列物件:日期照儲存格式還原成本地時間(直接 DateTime.parse
      // 帶 offset 的字串會得到 UTC,年月日可能差一天)
      final entry = dailyInstitutional.map(r.data);
      histBySymbol.putIfAbsent(entry.symbol, () => []).add(entry);
    }

    // 沒有列＝那天三方都是 0:這檔有成交(收盤價不是空值)、所屬市場當天有
    // 法人資料卻沒列的日子補 0,沒進出那天才會中斷連買
    final priceRows = symbols.isEmpty
        ? const <DailyPriceEntry>[]
        : await (select(dailyPrice)..where(
                (t) =>
                    t.symbol.isIn(symbols) &
                    t.date.isBiggerOrEqualValue(cutoffDay) &
                    t.date.isSmallerThanValue(
                      DateTime(
                        latestDay.year,
                        latestDay.month,
                        latestDay.day + 1,
                      ),
                    ),
              ))
              .get();
    final pricesBySymbol = <String, List<DailyPriceEntry>>{};
    for (final p in priceRows) {
      pricesBySymbol.putIfAbsent(p.symbol, () => []).add(p);
    }
    final marketDates = symbols.isEmpty
        ? const <String, Set<DateTime>>{}
        : await getInstitutionalMarketDates(
            startDate: cutoffDay,
            endDate: latestDay,
          );
    final marketOf = {for (final r in parsed) r.symbol: r.market};
    final dayKeys = DayKeyCache();
    final filledBySymbol = {
      for (final symbol in symbols)
        symbol: InstitutionalZeroFill.forSymbol(
          histBySymbol[symbol] ?? const <DailyInstitutionalEntry>[],
          tradingDays: InstitutionalZeroFill.tradedDates(
            pricesBySymbol[symbol] ?? const <DailyPriceEntry>[],
          ),
          coveredDays: marketDates[marketOf[symbol]] ?? const <DateTime>{},
          from: cutoffDay,
          to: latestDay,
          dayKeys: dayKeys,
        ),
    };

    int streak(String symbol, {required bool foreign, required bool buy}) {
      var count = 0;
      for (final day
          in (filledBySymbol[symbol] ?? const <DailyInstitutionalEntry>[])
              .reversed) {
        final net = foreign ? day.foreignNet : day.investmentTrustNet;
        final match = net != null && (buy ? net > 0 : net < 0);
        if (!match) break;
        count++;
      }
      return count;
    }

    InstitutionalRankingRow toRow(
      ({
        double? foreignNet,
        String market,
        String name,
        String symbol,
        double? trustNet,
        double close,
      })
      r, {
      required bool foreign,
      required bool buy,
    }) {
      final net = foreign ? r.foreignNet! : r.trustNet!;
      final other = foreign ? r.trustNet : r.foreignNet;
      return InstitutionalRankingRow(
        symbol: r.symbol,
        name: r.name,
        market: r.market,
        netShares: net,
        netAmount: net * r.close,
        streakDays: streak(r.symbol, foreign: foreign, buy: buy),
        isDualSide: other != null && (buy ? other > 0 : other < 0),
      );
    }

    return InstitutionalRanking(
      date: latestDay,
      foreignBuy: [for (final r in fBuy) toRow(r, foreign: true, buy: true)],
      foreignSell: [for (final r in fSell) toRow(r, foreign: true, buy: false)],
      trustBuy: [for (final r in tBuy) toRow(r, foreign: false, buy: true)],
      trustSell: [for (final r in tSell) toRow(r, foreign: false, buy: false)],
    );
  }
}
