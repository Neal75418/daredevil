import 'package:drift/drift.dart';

import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/utils/search_text.dart';
import 'package:daredevil/data/database/app_database.drift.dart';
import 'package:daredevil/data/database/tables/stock_master.drift.dart';

/// 股票主檔操作
mixin StockDaoMixin on $AppDatabase {
  /// 取得所有上市中的股票
  Future<List<StockMasterEntry>> getAllActiveStocks() {
    return (select(stockMaster)..where((t) => t.isActive.equals(true))).get();
  }

  /// 依股票代碼取得股票
  Future<StockMasterEntry?> getStock(String symbol) {
    return (select(
      stockMaster,
    )..where((t) => t.symbol.equals(symbol))).getSingleOrNull();
  }

  /// 新增或更新股票主檔
  Future<void> upsertStock(StockMasterCompanion entry) {
    return into(stockMaster).insertOnConflictUpdate(entry);
  }

  /// 批次新增或更新股票
  Future<void> upsertStocks(List<StockMasterCompanion> entries) async {
    await batch((b) {
      for (final entry in entries) {
        b.insert(stockMaster, entry, onConflict: DoUpdate((_) => entry));
      }
    });
  }

  /// 依代碼或名稱搜尋股票（Database 層級過濾）
  ///
  /// 主檔的代碼與名稱都是半形，只要正規化搜尋的字。結果照 [_compareMatch]
  /// 排：畫面只顯示前幾筆，要找的那一檔得在最前面。
  Future<List<StockMasterEntry>> searchStocks(String query) async {
    final keyword = SearchText.normalize(query);
    if (keyword.isEmpty) return [];
    // 不用 LIKE：打進來的 % 與 _ 會被當成萬用字元
    Expression<bool> containsKeyword(Expression<String> column) =>
        FunctionCallExpression<int>('instr', [
          column.lower(),
          Variable(keyword),
        ]).isBiggerThanValue(0);
    final matches =
        await (select(stockMaster)
              ..where((t) => t.isActive.equals(true))
              ..where(
                (t) => containsKeyword(t.symbol) | containsKeyword(t.name),
              ))
            .get();
    return matches..sort((a, b) => _compareMatch(a, b, keyword));
  }

  /// 越像打的字排越前面：代號開頭符合、名稱開頭符合、其他。
  ///
  /// 名稱開頭符合的，短的在前：打「富邦」要的多半是富邦金，不是富邦開頭的
  /// ETF。其餘照代號。完全相同的自然是同一級的第一筆。
  static int _compareMatch(
    StockMasterEntry a,
    StockMasterEntry b,
    String keyword,
  ) {
    int rankOf(StockMasterEntry stock) {
      if (stock.symbol.toLowerCase().startsWith(keyword)) return 0;
      if (stock.name.toLowerCase().startsWith(keyword)) return 1;
      return 2;
    }

    final rank = rankOf(a);
    final byRank = rank.compareTo(rankOf(b));
    if (byRank != 0) return byRank;
    if (rank == 1) {
      final byLength = a.name.length.compareTo(b.name.length);
      if (byLength != 0) return byLength;
    }
    return a.symbol.compareTo(b.symbol);
  }

  /// 依市場取得股票（Database 層級過濾）
  Future<List<StockMasterEntry>> getStocksByMarket(String market) {
    return (select(stockMaster)
          ..where((t) => t.isActive.equals(true))
          ..where((t) => t.market.equals(market)))
        .get();
  }

  /// 批次取得 symbol → market 對照（覆蓋率統計用）
  ///
  /// 只取兩個欄位，避免 [getStocksByMarket] 那種全表 materialize；
  /// symbol 是 PK，走索引。
  Future<Map<String, String>> getMarketsForSymbolsBatch(
    List<String> symbols,
  ) async {
    if (symbols.isEmpty) return {};
    final query = selectOnly(stockMaster)
      ..addColumns([stockMaster.symbol, stockMaster.market])
      ..where(stockMaster.symbol.isIn(symbols));
    final rows = await query.get();
    return {
      for (final r in rows)
        r.read(stockMaster.symbol)!: r.read(stockMaster.market)!,
    };
  }

  /// 依市場計算在市股票數（覆蓋率門檻用；不需要 row 內容就別 materialize）
  Future<int> countStocksByMarket(String market) async {
    final countExpr = stockMaster.symbol.count();
    final query = selectOnly(stockMaster)
      ..addColumns([countExpr])
      ..where(stockMaster.isActive.equals(true))
      ..where(stockMaster.market.equals(market));
    final row = await query.getSingle();
    return row.read(countExpr) ?? 0;
  }

  /// 取得所有不重複的產業類別（已排序）
  Future<List<String>> getDistinctIndustries() async {
    final query = selectOnly(stockMaster, distinct: true)
      ..addColumns([stockMaster.industry])
      ..where(stockMaster.isActive.equals(true))
      ..where(stockMaster.industry.isNotNull());
    final rows = await query.get();
    return rows
        .map((row) => row.read(stockMaster.industry))
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .toList()
      ..sort();
  }

  /// 取得指定產業的所有股票代碼
  Future<Set<String>> getSymbolsByIndustry(String industry) async {
    if (industry.isEmpty) return {};
    final results =
        await (select(stockMaster)
              ..where((t) => t.isActive.equals(true))
              ..where((t) => t.industry.equals(industry)))
            .get();
    return results.map((s) => s.symbol).toSet();
  }

  /// 取得各產業的股票數量
  Future<Map<String, int>> getIndustryStockCounts() async {
    final query = selectOnly(stockMaster)
      ..addColumns([stockMaster.industry, stockMaster.symbol.count()])
      ..where(stockMaster.isActive.equals(true))
      ..where(stockMaster.industry.isNotNull())
      ..groupBy([stockMaster.industry]);
    final rows = await query.get();
    final result = <String, int>{};
    for (final row in rows) {
      final industry = row.read(stockMaster.industry);
      final count = row.read(stockMaster.symbol.count());
      if (industry != null && industry.isNotEmpty && count != null) {
        result[industry] = count;
      }
    }
    return result;
  }

  /// 批次取得多檔股票（批次查詢）
  ///
  /// 回傳 symbol -> 股票資料 的 Map
  Future<Map<String, StockMasterEntry>> getStocksBatch(
    List<String> symbols,
  ) async {
    if (symbols.isEmpty) return {};

    final results = await (select(
      stockMaster,
    )..where((t) => t.symbol.isIn(symbols))).get();

    return {for (final stock in results) stock.symbol: stock};
  }

  /// 停用 [market] 不在官方名冊 [listed] 上、也沒有行情的公司，回傳停用的檔數
  ///
  /// 不能只看名冊：名冊會晚幾天才收錄新股。「沒有行情」見 [_deactivateStale]。
  Future<int> deactivateCompaniesNotIn(
    String market,
    Set<String> listed, {
    required Duration maxAge,
  }) => _deactivateStale(
    market,
    _isEtf.not() & stockMaster.symbol.isNotIn(listed),
    maxAge,
  );

  /// 停用 [market] 沒有行情的 ETF，回傳停用的檔數
  Future<int> deactivateStaleEtfs(String market, {required Duration maxAge}) =>
      _deactivateStale(market, _isEtf, maxAge);

  Expression<bool> get _isEtf => stockMaster.symbol.like('00%');

  /// 停用 [market] 的 [candidates] 裡沒有行情的股票
  ///
  /// 沒有行情＝最後行情日比 [market] 最新的完整交易日舊超過 [maxAge]，或從來
  /// 沒有。不跟今天比：行情來源整個停擺時大家一起舊，不會被誤判。只看完整
  /// 交易日：單獨補幾檔股票時，它們的日期會走在整個市場前面。還沒有完整交易日
  /// （剛建好的資料庫）時不停用。
  Future<int> _deactivateStale(
    String market,
    Expression<bool> candidates,
    Duration maxAge,
  ) async {
    final newestQuery =
        selectOnly(dailyPrice).join([
            innerJoin(
              stockMaster,
              stockMaster.symbol.equalsExp(dailyPrice.symbol),
              useColumns: false,
            ),
          ])
          ..addColumns([dailyPrice.date])
          ..where(stockMaster.market.equals(market))
          ..groupBy(
            [dailyPrice.date],
            having: dailyPrice.symbol.count().isBiggerOrEqualValue(
              kMinSymbolsForCompleteTradingDay,
            ),
          )
          ..orderBy([OrderingTerm.desc(dailyPrice.date)])
          ..limit(1);
    final newest = (await newestQuery.getSingleOrNull())?.read(dailyPrice.date);
    if (newest == null) return 0;

    final lastDay = dailyPrice.date.max();
    final query =
        selectOnly(stockMaster).join([
            leftOuterJoin(
              dailyPrice,
              dailyPrice.symbol.equalsExp(stockMaster.symbol),
              useColumns: false,
            ),
          ])
          ..addColumns([stockMaster.symbol, lastDay])
          ..where(
            stockMaster.isActive.equals(true) &
                stockMaster.market.equals(market) &
                candidates,
          )
          ..groupBy([stockMaster.symbol]);
    final stale = <String>[];
    for (final row in await query.get()) {
      final day = row.read(lastDay);
      if (day == null || newest.difference(day) > maxAge) {
        stale.add(row.read(stockMaster.symbol)!);
      }
    }
    if (stale.isEmpty) return 0;
    return (update(stockMaster)..where((t) => t.symbol.isIn(stale))).write(
      const StockMasterCompanion(isActive: Value(false)),
    );
  }
}
