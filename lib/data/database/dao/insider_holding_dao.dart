import 'package:drift/drift.dart';

import 'package:daredevil/data/database/app_database.drift.dart';
import 'package:daredevil/data/database/tables/market_data_tables.drift.dart';

/// 董監事持股操作
mixin InsiderHoldingDaoMixin on $AppDatabase {
  /// 取得股票的董監持股歷史
  Future<List<InsiderHoldingEntry>> getInsiderHoldingHistory(
    String symbol, {
    required DateTime startDate,
    DateTime? endDate,
  }) {
    final query = select(insiderHolding)
      ..where((t) => t.symbol.equals(symbol))
      ..where((t) => t.date.isBiggerOrEqualValue(startDate));

    if (endDate != null) {
      query.where((t) => t.date.isSmallerOrEqualValue(endDate));
    }

    query.orderBy([(t) => OrderingTerm.asc(t.date)]);
    return query.get();
  }

  /// 取得股票的最新董監持股資料
  Future<InsiderHoldingEntry?> getLatestInsiderHolding(String symbol) {
    return (select(insiderHolding)
          ..where((t) => t.symbol.equals(symbol))
          ..orderBy([(t) => OrderingTerm.desc(t.date)])
          ..limit(1))
        .getSingleOrNull();
  }

  /// 取得股票近 N 個月的董監持股資料
  Future<List<InsiderHoldingEntry>> getRecentInsiderHoldings(
    String symbol, {
    int months = 6,
  }) {
    return (select(insiderHolding)
          ..where((t) => t.symbol.equals(symbol))
          ..orderBy([(t) => OrderingTerm.desc(t.date)])
          ..limit(months))
        .get();
  }

  /// 批次取得多檔股票的最新董監持股（批次查詢）
  ///
  /// [asOf] 為 point-in-time 上界——歷史重放時不得把超前的月度申報當
  /// 「最新」（2026-07-26 估值/月營收/外資持股補 as-of 時漏掃的同型，
  /// 動機見 fundamental_as_of_test.dart 檔頭）。省略維持全域最新語意。
  Future<Map<String, InsiderHoldingEntry>> getLatestInsiderHoldingsBatch(
    List<String> symbols, {
    DateTime? asOf,
  }) async {
    if (symbols.isEmpty) return {};

    final placeholders = List.filled(symbols.length, '?').join(', ');

    final query =
        '''
    SELECT ih.*
    FROM insider_holding ih
    INNER JOIN (
      SELECT symbol, MAX(date) as max_date
      FROM insider_holding
      WHERE symbol IN ($placeholders)
      ${asOf == null ? '' : 'AND date <= ?'}
      GROUP BY symbol
    ) latest ON ih.symbol = latest.symbol AND ih.date = latest.max_date
  ''';

    final results = await customSelect(
      query,
      variables: [
        ...symbols.map((s) => Variable.withString(s)),
        if (asOf != null) Variable.withDateTime(asOf),
      ],
      readsFrom: {insiderHolding},
    ).get();

    final result = <String, InsiderHoldingEntry>{};
    for (final row in results) {
      final entry = insiderHolding.map(row.data);
      result[entry.symbol] = entry;
    }

    return result;
  }

  /// 批次取得多檔股票董監訊號要用的列（批次查詢）
  ///
  /// 只回出表日期不晚於 [asOf]（point-in-time）、資料月序（`insiderMonthIndex`）
  /// ≥ [fromDataMonthIndex] 的列，每檔依資料月升冪。
  Future<Map<String, List<InsiderHoldingEntry>>> getRecentInsiderHoldingsBatch(
    List<String> symbols, {
    required DateTime asOf,
    required int fromDataMonthIndex,
  }) async {
    if (symbols.isEmpty) return {};

    final rows =
        await (select(insiderHolding)
              ..where((t) => t.symbol.isIn(symbols))
              ..where((t) => t.date.isSmallerOrEqualValue(asOf))
              ..where(
                (t) =>
                    (t.dataYear * const Constant(12) +
                            t.dataMonth -
                            const Constant(1))
                        .isBiggerOrEqualValue(fromDataMonthIndex),
              )
              ..orderBy([
                (t) => OrderingTerm.asc(t.symbol),
                (t) => OrderingTerm.asc(t.dataYear),
                (t) => OrderingTerm.asc(t.dataMonth),
              ]))
            .get();

    final result = <String, List<InsiderHoldingEntry>>{};
    for (final row in rows) {
      result.putIfAbsent(row.symbol, () => []).add(row);
    }
    return result;
  }

  /// 資料月序（`insiderMonthIndex`）≥ [fromDataMonthIndex] 的全部列
  Future<List<InsiderHoldingEntry>> getInsiderHoldingsSinceDataMonth(
    int fromDataMonthIndex,
  ) {
    return (select(insiderHolding)..where(
          (t) =>
              (t.dataYear * const Constant(12) +
                      t.dataMonth -
                      const Constant(1))
                  .isBiggerOrEqualValue(fromDataMonthIndex),
        ))
        .get();
  }

  /// 批次新增董監持股資料
  Future<void> insertInsiderHoldingData(
    List<InsiderHoldingCompanion> entries,
  ) async {
    await batch((b) {
      for (final entry in entries) {
        b.insert(insiderHolding, entry, mode: InsertMode.insertOrReplace);
      }
    });
  }

  /// 取得指定年月的董監持股資料筆數（新鮮度檢查用）
  Future<int> getInsiderHoldingCountForYearMonth(int year, int month) async {
    final startOfMonth = DateTime(year, month, 1);
    final endOfMonth = DateTime(year, month + 1, 1);
    final countExpr = insiderHolding.symbol.count();
    final query = selectOnly(insiderHolding)
      ..addColumns([countExpr])
      ..where(insiderHolding.date.isBiggerOrEqualValue(startOfMonth))
      ..where(insiderHolding.date.isSmallerThanValue(endOfMonth));
    final result = await query.getSingle();
    return result.read(countExpr) ?? 0;
  }
}
