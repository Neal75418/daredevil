import 'dart:math' as math;

import 'package:drift/drift.dart';

import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/insider_shares.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/domain/services/insider_signal.dart';

/// 董監事持股資料 Repository
///
/// 提供內部人持股的存取與同步功能，用於追蹤董監持股變化。
class InsiderRepository {
  InsiderRepository({
    required AppDatabase database,
    required TpexClient tpexClient,
    required TwseClient twseClient,
    AppClock clock = const SystemClock(),
  }) : _db = database,
       _tpexClient = tpexClient,
       _twseClient = twseClient,
       _clock = clock;

  final AppDatabase _db;
  final TpexClient _tpexClient;
  final TwseClient _twseClient;
  final AppClock _clock;

  /// 取得股票的董監持股歷史
  Future<List<InsiderHoldingEntry>> getInsiderHoldingHistory(
    String symbol, {
    int? months,
  }) async {
    final lookback = months ?? DataFreshness.insiderDefaultMonths;
    final now = _clock.now();
    // 使用 DateTime 自動處理跨年和月份溢位
    // 例如: 2026-01 往前 3 個月 = 2025-10
    final startDate = DateTime(now.year, now.month - lookback, 1);
    return _db.getInsiderHoldingHistory(symbol, startDate: startDate);
  }

  /// 取得股票的最新董監持股
  Future<InsiderHoldingEntry?> getLatestInsiderHolding(String symbol) {
    return _db.getLatestInsiderHolding(symbol);
  }

  /// 取得股票近 N 個月的董監持股資料
  Future<List<InsiderHoldingEntry>> getRecentInsiderHoldings(
    String symbol, {
    int months = DataFreshness.insiderRecentMonths,
  }) {
    return _db.getRecentInsiderHoldings(symbol, months: months);
  }

  /// 批次取得多檔股票的最新董監持股
  Future<Map<String, InsiderHoldingEntry>> getLatestInsiderHoldingsBatch(
    List<String> symbols,
  ) {
    return _db.getLatestInsiderHoldingsBatch(symbols);
  }

  /// 同步全市場董監持股資料（上市 + 上櫃）
  ///
  /// 使用 TWSE/TPEX OpenAPI 取得最新的董監持股資料。
  /// 免費 API，無需 token。一個市場失敗時另一個照寫，寫完才把錯誤拋出去。
  ///
  /// [force] - 若為 true，則無視新鮮度檢查強制同步
  Future<int> syncAllInsiderHoldings({bool force = false}) async {
    try {
      final now = _clock.now();

      // 新鮮度檢查（月報，每月只需同步一次）
      if (!force) {
        final existingCount = await _db.getInsiderHoldingCountForYearMonth(
          now.year,
          now.month,
        );
        // 上市 + 上櫃約 1800+ 家，用 1500 作為門檻
        if (existingCount > DataFreshness.fullMarketThreshold) {
          AppLogger.info('InsiderRepo', '董監持股資料已是最新 ($existingCount 筆)');
          return existingCount;
        }
      }

      // 序列化取得 TWSE 和 TPEX 董監持股資料
      // TPEX 伺服器對併行連線敏感，序列化避免 Connection reset
      //
      // 各來源獨立 try/catch：TWSE 失敗時 TPEX 仍能寫入，與
      // `WarningRepository.syncAllMarketWarnings` 對齊。Rate-limit 與
      // network 例外仍 rethrow 讓 coordinator 統一處理。
      List<TwseInsiderHolding> twseData = [];
      List<TpexInsiderHolding> tpexData = [];
      Object? firstError;

      try {
        twseData = await _twseClient.getInsiderHoldings();
      } on RateLimitException {
        rethrow;
      } on NetworkException {
        rethrow;
      } catch (e) {
        firstError = e;
        AppLogger.warning('InsiderRepo', '上市董監持股取得失敗', e);
      }

      try {
        tpexData = await _tpexClient.getInsiderHoldings();
      } on RateLimitException {
        rethrow;
      } on NetworkException {
        rethrow;
      } catch (e) {
        firstError ??= e;
        AppLogger.warning('InsiderRepo', '上櫃董監持股取得失敗', e);
      }

      if (twseData.isEmpty && tpexData.isEmpty) {
        if (firstError != null) throw firstError;
        AppLogger.warning('InsiderRepo', '無董監持股資料');
        return 0;
      }

      // 使用 transaction 確保原子性
      final written = await _db.transaction(() async {
        // 取得有效股票代碼以避免 Foreign Key 錯誤
        final stockList = await _db.getAllActiveStocks();
        final validSymbols = stockList.map((s) => s.symbol).toSet();

        // 兩個市場合起來，只留主檔有的代號
        final incoming = [
          for (final item in twseData)
            if (validSymbols.contains(item.code))
              (
                symbol: item.code,
                dataYear: item.dataYear,
                dataMonth: item.dataMonth,
                date: DateContext.normalize(item.date),
                insiderRatio: item.insiderRatio,
                pledgeRatio: item.pledgeRatio,
                sharesIssued: item.sharesIssued,
              ),
          for (final item in tpexData)
            if (validSymbols.contains(item.code))
              (
                symbol: item.code,
                dataYear: item.dataYear,
                dataMonth: item.dataMonth,
                date: DateContext.normalize(item.date),
                insiderRatio: item.insiderRatio,
                pledgeRatio: item.pledgeRatio,
                sharesIssued: item.sharesIssued,
              ),
        ];

        if (incoming.isEmpty) {
          AppLogger.warning('InsiderRepo', '無有效董監持股資料');
          return 0;
        }

        // 這次的資料月與上個資料月的既有列：同月比出表日期、上個月算增減
        final earliestMonth = incoming
            .map((r) => insiderMonthIndex(r.dataYear, r.dataMonth))
            .reduce(math.min);
        final existing = await _db.getInsiderHoldingsSinceDataMonth(
          earliestMonth - 1,
        );
        final existingByMonth = {
          for (final e in existing)
            (e.symbol, insiderMonthIndex(e.dataYear, e.dataMonth)): e,
        };

        final entries = <InsiderHoldingCompanion>[];
        final recomputedNext = <InsiderHoldingCompanion>[];
        var skippedOlder = 0;
        for (final r in incoming) {
          final monthIndex = insiderMonthIndex(r.dataYear, r.dataMonth);
          // 端點回到舊快取時，同月已存的出表日期比這次晚，不讓資料倒退
          final sameMonth = existingByMonth[(r.symbol, monthIndex)];
          if (sameMonth != null && sameMonth.date.isAfter(r.date)) {
            skippedOlder++;
            continue;
          }
          final previous = existingByMonth[(r.symbol, monthIndex - 1)];
          final sharesChange = insiderSharesChange(
            (
              year: r.dataYear,
              month: r.dataMonth,
              insiderRatio: r.insiderRatio,
              sharesIssued: r.sharesIssued,
            ),
            previous == null
                ? null
                : (
                    year: previous.dataYear,
                    month: previous.dataMonth,
                    insiderRatio: previous.insiderRatio,
                    sharesIssued: previous.sharesIssued,
                  ),
          );
          entries.add(
            InsiderHoldingCompanion.insert(
              symbol: r.symbol,
              dataYear: r.dataYear,
              dataMonth: r.dataMonth,
              date: r.date,
              insiderRatio: Value(r.insiderRatio),
              pledgeRatio: Value(r.pledgeRatio),
              sharesChange: Value(sharesChange),
              sharesIssued: Value(r.sharesIssued),
            ),
          );

          // 已存的下個月增減是拿改寫前的這個月算的，跟著重算
          final next = existingByMonth[(r.symbol, monthIndex + 1)];
          if (next != null) {
            recomputedNext.add(
              next
                  .copyWith(
                    sharesChange: Value(
                      insiderSharesChange(
                        (
                          year: next.dataYear,
                          month: next.dataMonth,
                          insiderRatio: next.insiderRatio,
                          sharesIssued: next.sharesIssued,
                        ),
                        (
                          year: r.dataYear,
                          month: r.dataMonth,
                          insiderRatio: r.insiderRatio,
                          sharesIssued: r.sharesIssued,
                        ),
                      ),
                    ),
                  )
                  .toCompanion(false),
            );
          }
        }

        // 寫入資料庫（同一個資料月的舊列被蓋掉）。這次帶進來的列放後面：
        // 同一次也帶進下個月時，不讓重算的舊列蓋回去
        await _db.insertInsiderHoldingData([...recomputedNext, ...entries]);

        AppLogger.info(
          'InsiderRepo',
          '董監持股同步: ${entries.length} 筆 (上市 ${twseData.length}, 上櫃 ${tpexData.length})'
              '，略過較舊的出表 $skippedOlder 筆'
              '${recomputedNext.isEmpty ? '' : '，重算下個月增減 ${recomputedNext.length} 筆'}',
        );

        return entries.length;
      });
      // transaction 之後才拋，已寫入的才會留著
      if (firstError != null) throw firstError;
      return written;
    } on RateLimitException {
      rethrow;
    } on NetworkException {
      rethrow;
    } catch (e) {
      throw DatabaseException('Failed to sync insider holding data', e);
    }
  }

  /// 取得自選股中的高質押股票
  ///
  /// 用於在自選股頁面顯示風險標記。
  Future<Map<String, InsiderHoldingEntry>> getWatchlistHighPledgeStocks(
    List<String> watchlistSymbols, {
    double? threshold,
  }) async {
    if (watchlistSymbols.isEmpty) return {};

    final ratio = threshold ?? FundamentalParams.highPledgeRatioThreshold;
    final holdings = await getLatestInsiderHoldingsBatch(watchlistSymbols);

    final result = <String, InsiderHoldingEntry>{};
    for (final entry in holdings.entries) {
      final pledgeRatio = entry.value.pledgeRatio ?? 0;
      if (pledgeRatio >= ratio) {
        result[entry.key] = entry.value;
      }
    }

    return result;
  }

  /// 批次計算董監連續減持／顯著增持狀態（判斷見 [computeInsiderStatus]）
  ///
  /// [asOf] 是評分日：只用那天已公布的資料。沒有資料的股票回預設值。
  /// 用於 UpdateService 批量分析時避免 N+1 問題。
  Future<Map<String, InsiderStatus>> calculateInsiderStatusBatch(
    List<String> symbols, {
    required DateTime asOf,
  }) async {
    if (symbols.isEmpty) return {};

    final historyMap = await _db.getRecentInsiderHoldingsBatch(
      symbols,
      asOf: asOf,
      fromDataMonthIndex: insiderSignalFromMonthIndex(asOf),
    );

    return {
      for (final symbol in symbols)
        symbol: computeInsiderStatus(
          historyMap[symbol] ?? const [],
          asOf: asOf,
        ),
    };
  }
}
