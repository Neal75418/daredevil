import 'package:drift/drift.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/data/remote/tpex_client.dart';

/// 市場資料 Repository
///
/// 處理：財報同步
class MarketDataRepository {
  MarketDataRepository({
    required AppDatabase database,
    TwseClient? twseClient,
    TpexClient? tpexClient,
  }) : _db = database,
       _twse = twseClient,
       _tpex = tpexClient;

  final AppDatabase _db;

  /// 全市場資產負債表的兩個免費來源。nullable 是為了讓既有測試不必全改;
  /// 生產接線(update_service_factory)恆為雙源,單源缺席時該市場跳過。
  final TwseClient? _twse;
  final TpexClient? _tpex;

  // ==================================================
  // 財報資料
  // ==================================================

  /// 最新一季的全市場資產負債表（TWSE t187ap07、TPEx mopsfin_t187ap07，免費）
  ///
  /// 端點只有最新一季，過去的季由 `FinancialStatementSyncer` 補。
  ///
  /// 一個市場或幾個業別失敗時其餘照寫，寫完才把錯誤拋出去：當季的權益沒有
  /// 別的來源，不拋就沒人知道缺了。被限流時不再打另一個市場。
  Future<int> syncMarketWideBalanceSheets() async {
    try {
      final rows = <MarketWideFinancial>[];
      Object? firstError;
      for (final fetch in [
        if (_twse != null) _twse.getAllBalanceSheets,
        if (_tpex != null) _tpex.getAllBalanceSheets,
      ]) {
        try {
          final fetched = await fetch();
          rows.addAll(fetched.rows);
          firstError ??= fetched.error;
        } on RateLimitException catch (e) {
          firstError = e;
          break;
        } catch (e) {
          AppLogger.warning('MarketDataRepo', '單一市場資產負債表失敗,另一側照常', e);
          firstError ??= e;
        }
      }
      if (rows.isEmpty) {
        if (firstError != null) throw firstError;
        return 0;
      }

      // FK 過濾:官方名冊含尚未進 stock_master 的新標的
      final known = (await _db.getAllActiveStocks())
          .map((s) => s.symbol)
          .toSet();
      final entries = [
        for (final r in rows)
          if (known.contains(r.symbol))
            FinancialDataCompanion.insert(
              symbol: r.symbol,
              date: r.date,
              statementType: r.statementType,
              dataType: r.dataType,
              value: Value(r.value),
              originName: const Value('官方季報(t187ap07)'),
            ),
      ];
      await _db.insertFinancialData(entries);
      AppLogger.info(
        'MarketDataRepo',
        '全市場資產負債表: ${entries.length} 筆 / '
            '${entries.map((e) => e.symbol.value).toSet().length} 檔'
            '(來源 ${rows.length} 筆)',
      );
      if (firstError != null) throw firstError;
      return entries.length;
    } on RateLimitException {
      rethrow;
    } on NetworkException {
      rethrow;
    } catch (e) {
      throw DatabaseException('Failed to sync market-wide balance sheets', e);
    }
  }

  // ==================================================
  // 市場 / 同步狀態查詢
  // ==================================================

  Future<DateTime?> getLatestDataDate() => _db.getLatestDataDate();

  Future<DateTime?> getLatestInstitutionalDate() =>
      _db.getLatestInstitutionalDate();

  Future<UpdateRunEntry?> getLatestUpdateRun() => _db.getLatestUpdateRun();

  Future<List<UpdateRunEntry>> getRecentUpdateRuns({int limit = 30}) =>
      _db.getRecentUpdateRuns(limit: limit);
}
