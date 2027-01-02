import 'package:drift/drift.dart';

import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/list_helper.dart';
import 'package:daredevil/data/database/app_database.drift.dart';
import 'package:daredevil/data/database/dao/batch_query_mixin.dart';
import 'package:daredevil/data/database/dao/institutional_dao.dart';
import 'package:daredevil/domain/services/price_restorer.dart';

/// 大盤總覽彙總查詢操作

/// 官方「無比價」：除權息日的列不算漲、跌、平（除權息漲跌修正 spec 第 5 節）。
/// 只排除配發表上的列（含只有現金增資的 0／0 列）；減資恢復買賣、新股首日
/// 仍照漲跌計入（已知限制）。
const _notExDividend =
    'NOT EXISTS (SELECT 1 FROM dividend_distribution dd '
    'WHERE dd.symbol = dp.symbol AND dd.ex_date = dp.date)';

mixin MarketOverviewDaoMixin on $AppDatabase, InstitutionalDaoMixin {
  /// 取得指定日期「可交易池」股數 —— 過流動性門檻的 daily_price 筆數。
  ///
  /// 與 scoring 的 `LiquidityChecker` 同口徑（turnover = close×volume ≥
  /// [RuleParams.minCandidateTurnover]；股數門檻已於 2026-08-29 移除，
  /// 兩處必須維持同口徑），供掃描頁顯示
  /// 覆蓋透明度：「自 N 檔可交易股篩出 X 檔有訊號」，讓使用者知道清單是
  /// 訊號子集、非全市場。
  Future<int> getTradeableUniverseCount(DateTime date) async {
    final startOfDay = DateContext.normalize(date);
    final endOfDay = startOfDay.add(const Duration(days: 1));

    const query = '''
    SELECT COUNT(*) as cnt
    FROM daily_price dp
    WHERE dp.date >= ? AND dp.date < ?
      AND dp.volume IS NOT NULL
      AND dp.close IS NOT NULL
      AND dp.close * dp.volume >= ?
  ''';

    final result = await customSelect(
      query,
      variables: [
        Variable.withDateTime(startOfDay),
        Variable.withDateTime(endOfDay),
        Variable.withReal(RuleParams.minCandidateTurnover),
      ],
      readsFrom: {dailyPrice},
    ).getSingleOrNull();

    return result?.read<int>('cnt') ?? 0;
  }

  /// 取得指定日期的上漲/下跌/平盤家數（依市場分組）
  ///
  /// 從 DailyPrice 統計當日漲跌家數，依 market 欄位分組。
  Future<Map<String, ({int advance, int decline, int unchanged})>>
  getAdvanceDeclineCountsByMarket(DateTime date) async {
    final startOfDay = DateContext.normalize(date);
    final endOfDay = startOfDay.add(const Duration(days: 1));

    // 直接使用 daily_price.price_change 欄位（API 同步時已填入）
    // 避免 INNER JOIN 前一交易日，確保只有 1 天資料的股票也能統計
    const query =
        '''
    SELECT
      sm.market,
      SUM(CASE WHEN dp.price_change > 0 THEN 1 ELSE 0 END) as advance,
      SUM(CASE WHEN dp.price_change < 0 THEN 1 ELSE 0 END) as decline,
      SUM(CASE WHEN dp.price_change = 0 THEN 1 ELSE 0 END) as unchanged
    FROM daily_price dp
    INNER JOIN stock_master sm ON dp.symbol = sm.symbol
    WHERE dp.date >= ? AND dp.date < ?
      AND dp.close IS NOT NULL
      AND dp.price_change IS NOT NULL
      AND $_notExDividend
    GROUP BY sm.market
  ''';

    final results = await customSelect(
      query,
      variables: [
        Variable.withDateTime(startOfDay),
        Variable.withDateTime(endOfDay),
      ],
      readsFrom: {dailyPrice, stockMaster, dividendDistribution},
    ).get();

    final byMarket = <String, ({int advance, int decline, int unchanged})>{};
    for (final row in results) {
      final market = row.readNullable<String>('market');
      if (market == null) continue;

      byMarket[market] = (
        advance: row.readNullable<int>('advance') ?? 0,
        decline: row.readNullable<int>('decline') ?? 0,
        unchanged: row.readNullable<int>('unchanged') ?? 0,
      );
    }

    return byMarket;
  }

  /// 取得指定日期的上漲/下跌/平盤家數（全市場合併）
  ///
  /// 內部呼叫 [getAdvanceDeclineCountsByMarket] 並合併結果。
  Future<({int advance, int decline, int unchanged})> getAdvanceDeclineCounts(
    DateTime date,
  ) async {
    final byMarket = await getAdvanceDeclineCountsByMarket(date);

    final twse = byMarket[MarketCode.twse];
    final tpex = byMarket[MarketCode.tpex];
    return (
      advance: (twse?.advance ?? 0) + (tpex?.advance ?? 0),
      decline: (twse?.decline ?? 0) + (tpex?.decline ?? 0),
      unchanged: (twse?.unchanged ?? 0) + (tpex?.unchanged ?? 0),
    );
  }

  /// 取得各市場最新融資融券餘額彙總（自動偵測各市場最新日期）
  ///
  /// 單一查詢：用 subquery 找出各市場最新日期後直接聚合。
  /// 解決 TWSE/TPEx 融資融券資料日期不同步的問題（TPEx 有 T+1 延遲）。
  Future<
    Map<
      String,
      ({
        double marginBalance,
        double marginChange,
        double shortBalance,
        double shortChange,
        DateTime? dataDate,
      })
    >
  >
  getLatestMarginTradingTotalsByMarket() async {
    const query = '''
    SELECT
      sm.market,
      latest.max_date as data_date,
      COALESCE(SUM(mt.margin_balance), 0) as margin_balance,
      COALESCE(SUM(mt.margin_buy - mt.margin_sell), 0) as margin_change,
      COALESCE(SUM(mt.short_balance), 0) as short_balance,
      COALESCE(SUM(mt.short_sell - mt.short_buy), 0) as short_change
    FROM margin_trading mt
    INNER JOIN stock_master sm ON mt.symbol = sm.symbol
    INNER JOIN (
      SELECT sm2.market, MAX(mt2.date) as max_date
      FROM margin_trading mt2
      INNER JOIN stock_master sm2 ON mt2.symbol = sm2.symbol
      GROUP BY sm2.market
    ) latest ON sm.market = latest.market AND mt.date = latest.max_date
    GROUP BY sm.market
  ''';

    final results = await customSelect(
      query,
      readsFrom: {marginTrading, stockMaster},
    ).get();

    final byMarket =
        <
          String,
          ({
            double marginBalance,
            double marginChange,
            double shortBalance,
            double shortChange,
            DateTime? dataDate,
          })
        >{};
    for (final row in results) {
      final market = row.readNullable<String>('market');
      if (market == null) continue;

      // max_date 存為 ISO-8601 字串（Drift store_date_time_values_as_text）。
      // 用 row.read<DateTime?> 走 drift 內建型別化轉換（QueryRow → SqlTypes
      // ._readDateTime），而非手動 readNullable<String> + DateTime.tryParse。
      // 手動 parse 對帶明確 UTC offset 的字串（本地日期一律如此）會回傳
      // isUtc=true，直接讀 .day/.month 會拿到 UTC 曆日、比本地曆日落後一天
      // ——與 getLatestDataDate（price_dao.dart）等既有正確用法同公式，才能
      // 一致地拿回本地曆日。
      final dataDate = row.read<DateTime?>('data_date');

      byMarket[market] = (
        marginBalance: row.readNullable<double>('margin_balance') ?? 0,
        marginChange: row.readNullable<double>('margin_change') ?? 0,
        shortBalance: row.readNullable<double>('short_balance') ?? 0,
        shortChange: row.readNullable<double>('short_change') ?? 0,
        dataDate: dataDate,
      );
    }

    return byMarket;
  }

  /// 取得指定日期的成交額統計（依市場分組）
  ///
  /// 從 DailyPrice 彙總當日成交額（元），依 market 分組。
  /// 計算方式：SUM(close × volume)
  Future<Map<String, ({double totalTurnover})>> getTurnoverSummaryByMarket(
    DateTime date,
  ) async {
    final startOfDay = DateContext.normalize(date);
    final endOfDay = startOfDay.add(const Duration(days: 1));

    const query = '''
    SELECT
      sm.market,
      COALESCE(SUM(dp.close * dp.volume), 0) as total_turnover
    FROM daily_price dp
    INNER JOIN stock_master sm ON dp.symbol = sm.symbol
    WHERE dp.date >= ? AND dp.date < ?
      AND dp.volume IS NOT NULL
      AND dp.close IS NOT NULL
    GROUP BY sm.market
  ''';

    final results = await customSelect(
      query,
      variables: [
        Variable.withDateTime(startOfDay),
        Variable.withDateTime(endOfDay),
      ],
      readsFrom: {dailyPrice, stockMaster, dividendDistribution},
    ).get();

    final byMarket = <String, ({double totalTurnover})>{};
    for (final row in results) {
      final market = row.readNullable<String>('market');
      if (market == null) continue;

      byMarket[market] = (
        totalTurnover: row.readNullable<double>('total_turnover') ?? 0.0,
      );
    }

    return byMarket;
  }

  /// 取得指定日期的漲停/跌停家數（依市場分組）
  ///
  /// 計算方式：`priceChange / (close - priceChange) * 100`
  /// >= 9.5% 為漲停，<= -9.5% 為跌停（台股漲跌停幅度 10%，用 9.5% 以涵蓋四捨五入）
  ///
  /// 注意：槓桿型/反向型 ETF 漲跌幅限制不同（如 2x 為 20%），此處統一用
  /// 9.5% 門檻，可能將這類 ETF 的正常波動誤判為漲停/跌停。數量極少不影響趨勢。
  Future<Map<String, ({int limitUp, int limitDown})>>
  getLimitUpDownCountsByMarket(DateTime date) async {
    final startOfDay = DateContext.normalize(date);
    final endOfDay = startOfDay.add(const Duration(days: 1));

    const query =
        '''
    SELECT sm.market,
      SUM(CASE WHEN (dp.price_change / (dp.close - dp.price_change) * 100) >= 9.5 THEN 1 ELSE 0 END) as limit_up,
      SUM(CASE WHEN (dp.price_change / (dp.close - dp.price_change) * 100) <= -9.5 THEN 1 ELSE 0 END) as limit_down
    FROM daily_price dp
    INNER JOIN stock_master sm ON dp.symbol = sm.symbol
    WHERE dp.date >= ? AND dp.date < ?
      AND dp.close IS NOT NULL AND dp.price_change IS NOT NULL
      AND (dp.close - dp.price_change) != 0
      AND $_notExDividend
    GROUP BY sm.market
  ''';

    final results = await customSelect(
      query,
      variables: [
        Variable.withDateTime(startOfDay),
        Variable.withDateTime(endOfDay),
      ],
      readsFrom: {dailyPrice, stockMaster, dividendDistribution},
    ).get();

    final byMarket = <String, ({int limitUp, int limitDown})>{};
    for (final row in results) {
      final market = row.readNullable<String>('market');
      if (market == null) continue;

      byMarket[market] = (
        limitUp: row.readNullable<int>('limit_up') ?? 0,
        limitDown: row.readNullable<int>('limit_down') ?? 0,
      );
    }

    return byMarket;
  }

  /// 取得近 N+1 個「完整覆蓋」交易日各市場成交額（供計算今日 vs 均量比較）
  ///
  /// 本地 DB 部分日子僅同步候選子集（約半市場），混入後會使均量嚴重失真
  /// （曾出現假性「5日均 +278%」），故以 [minCoverage]（預設
  /// [kMinSymbolsForCompleteTradingDay]）濾除半套日，只保留個股報價數達
  /// 門檻的完整日。完整日約佔交易日 4-5 成，故回看窗口放寬至 days*5，確保
  /// 能取到 N+1 個完整日。
  ///
  /// 回傳 `Map<String, List<({DateTime date, double turnover})>>`
  /// 日期降序排列（最新在前），第一筆為當日，後續為前 N 個完整日
  Future<Map<String, List<({DateTime date, double turnover})>>>
  getRecentTurnoverByMarket(
    DateTime date, {
    int days = 5,
    int? minCoverage,
  }) async {
    final coverage = minCoverage ?? kMinSymbolsForCompleteTradingDay;
    final endOfDay = DateContext.normalize(date).add(const Duration(days: 1));
    // 完整日約佔交易日 4-5 成，放寬回看窗口以確保能取到 N+1 個完整日
    final startDate = DateContext.normalize(
      date,
    ).subtract(Duration(days: days * 5 + 7));

    const query = '''
    SELECT sm.market, dp.date, COALESCE(SUM(dp.close * dp.volume), 0) as day_turnover
    FROM daily_price dp
    INNER JOIN stock_master sm ON dp.symbol = sm.symbol
    WHERE dp.date > ? AND dp.date < ?
      AND dp.volume IS NOT NULL AND dp.close IS NOT NULL
    GROUP BY sm.market, dp.date
    HAVING COUNT(DISTINCT dp.symbol) >= ?
    ORDER BY dp.date DESC
  ''';

    final results = await customSelect(
      query,
      variables: [
        Variable.withDateTime(startDate),
        Variable.withDateTime(endOfDay),
        Variable.withInt(coverage),
      ],
      readsFrom: {dailyPrice, stockMaster, dividendDistribution},
    ).get();

    final byMarket = <String, List<({DateTime date, double turnover})>>{};
    for (final row in results) {
      final market = row.readNullable<String>('market');
      final rowDate = row.readNullable<DateTime>('date');
      final turnover = row.readNullable<double>('day_turnover');
      if (market == null || rowDate == null) continue;

      byMarket.putIfAbsent(market, () => []).add((
        date: rowDate,
        turnover: turnover ?? 0,
      ));
    }

    // 只保留前 days+1 筆（當日 + N 個歷史交易日）
    for (final key in byMarket.keys) {
      final list = byMarket[key]!;
      if (list.length > days + 1) {
        byMarket[key] = list.sublist(0, days + 1);
      }
    }

    return byMarket;
  }

  /// 取得目前生效的注意/處置股家數（依市場分組）
  ///
  /// 回傳 `Map<String, Map<String, int>>`
  /// 範例: `{'TWSE': {'ATTENTION': 15, 'DISPOSAL': 3}, 'TPEx': {...}}`
  Future<Map<String, Map<String, int>>> getActiveWarningCountsByMarket() async {
    const query = '''
    SELECT sm.market, tw.warning_type, COUNT(DISTINCT tw.symbol) as cnt
    FROM trading_warning tw
    INNER JOIN stock_master sm ON tw.symbol = sm.symbol
    WHERE tw.is_active = 1
    GROUP BY sm.market, tw.warning_type
  ''';

    final results = await customSelect(
      query,
      readsFrom: {tradingWarning, stockMaster},
    ).get();

    final byMarket = <String, Map<String, int>>{};
    for (final row in results) {
      final market = row.readNullable<String>('market');
      final type = row.readNullable<String>('warning_type');
      final cnt = row.readNullable<int>('cnt') ?? 0;
      if (market == null || type == null) continue;

      byMarket.putIfAbsent(market, () => {})[type] = cnt;
    }

    return byMarket;
  }

  /// 取得近 N 日各市場法人每日淨額聚合（供連續買賣超天數計算）
  ///
  /// 回傳 `Map<String, List<({DateTime date, double foreignNet, double trustNet, double dealerNet, double? dealerSelfNet})>>`
  /// 日期降序排列（最新在前）。最新那天排除法人還沒到的市場（見
  /// [getInstitutionalPendingMarkets]），不把零星幾檔的淨額當成整個市場的一天。
  ///
  /// [dealerSelfNet]（自營自行買賣）刻意為 nullable 且**不** COALESCE：
  /// 重新同步前的歷史 row 此欄全 NULL，`SUM(NULL)` 回 NULL → 上層據此判斷
  /// 該日無自行買賣資料（streak 隱藏），不會被誤當作 0。
  Future<
    Map<
      String,
      List<
        ({
          DateTime date,
          double foreignNet,
          double trustNet,
          double dealerNet,
          double? dealerSelfNet,
        })
      >
    >
  >
  getRecentInstitutionalDailyByMarket(DateTime date, {int days = 30}) async {
    final endOfDay = DateContext.normalize(date).add(const Duration(days: 1));
    final startDate = DateContext.normalize(
      date,
    ).subtract(Duration(days: days * 2));

    const query = '''
    SELECT sm.market, di.date,
      COALESCE(SUM(di.foreign_net), 0) as foreign_net,
      COALESCE(SUM(di.investment_trust_net), 0) as trust_net,
      COALESCE(SUM(di.dealer_net), 0) as dealer_net,
      SUM(di.dealer_self_net) as dealer_self_net
    FROM daily_institutional di
    INNER JOIN stock_master sm ON di.symbol = sm.symbol
    WHERE di.date > ? AND di.date < ?
    GROUP BY sm.market, di.date
    ORDER BY di.date DESC
  ''';

    final results = await customSelect(
      query,
      variables: [
        Variable.withDateTime(startDate),
        Variable.withDateTime(endOfDay),
      ],
      readsFrom: {dailyInstitutional, stockMaster},
    ).get();
    final latest = results.firstOrNull?.readNullable<DateTime>('date');
    final pending = latest == null
        ? const <String>{}
        : await getInstitutionalPendingMarkets(latest);

    final byMarket =
        <
          String,
          List<
            ({
              DateTime date,
              double foreignNet,
              double trustNet,
              double dealerNet,
              double? dealerSelfNet,
            })
          >
        >{};
    for (final row in results) {
      final market = row.readNullable<String>('market');
      final rowDate = row.readNullable<DateTime>('date');
      if (market == null || rowDate == null) continue;
      if (pending.contains(market) && DateContext.isSameDay(rowDate, latest!)) {
        continue;
      }

      byMarket.putIfAbsent(market, () => []).add((
        date: rowDate,
        foreignNet: row.readNullable<double>('foreign_net') ?? 0,
        trustNet: row.readNullable<double>('trust_net') ?? 0,
        dealerNet: row.readNullable<double>('dealer_net') ?? 0,
        // nullable：全 NULL 的歷史日聚合後仍 NULL（不 COALESCE）
        dealerSelfNet: row.readNullable<double>('dealer_self_net'),
      ));
    }

    // 只保留最多 days 筆
    for (final key in byMarket.keys) {
      final list = byMarket[key]!;
      if (list.length > days) {
        byMarket[key] = list.sublist(0, days);
      }
    }

    return byMarket;
  }

  /// 取得近 N 個交易日各市場融資融券餘額歷史（供趨勢圖使用）
  ///
  /// 回傳 `Map<String, List<({DateTime date, double marginBalance, double shortBalance})>>`
  /// 日期降序排列（最新在前）
  Future<
    Map<
      String,
      List<({DateTime date, double marginBalance, double shortBalance})>
    >
  >
  getRecentMarginTradingByMarket(DateTime date, {int days = 30}) async {
    final endOfDay = DateContext.normalize(date).add(const Duration(days: 1));
    final startDate = DateContext.normalize(
      date,
    ).subtract(Duration(days: days * 2 + 5));

    const query = '''
    SELECT sm.market, mt.date,
      COALESCE(SUM(mt.margin_balance), 0) as margin_balance,
      COALESCE(SUM(mt.short_balance), 0) as short_balance
    FROM margin_trading mt
    INNER JOIN stock_master sm ON mt.symbol = sm.symbol
    WHERE mt.date > ? AND mt.date < ?
    GROUP BY sm.market, mt.date
    ORDER BY mt.date DESC
  ''';

    final results = await customSelect(
      query,
      variables: [
        Variable.withDateTime(startDate),
        Variable.withDateTime(endOfDay),
      ],
      readsFrom: {marginTrading, stockMaster},
    ).get();

    final byMarket =
        <
          String,
          List<({DateTime date, double marginBalance, double shortBalance})>
        >{};
    for (final row in results) {
      final market = row.readNullable<String>('market');
      final rowDate = row.readNullable<DateTime>('date');
      if (market == null || rowDate == null) continue;

      byMarket.putIfAbsent(market, () => []).add((
        date: rowDate,
        marginBalance: row.readNullable<double>('margin_balance') ?? 0,
        shortBalance: row.readNullable<double>('short_balance') ?? 0,
      ));
    }

    for (final key in byMarket.keys) {
      final list = byMarket[key]!;
      if (list.length > days) {
        byMarket[key] = list.sublist(0, days);
      }
    }

    return byMarket;
  }

  /// 取得近 N 個「完整覆蓋」交易日各市場漲跌家數歷史（供趨勢圖使用）
  ///
  /// 本地 DB 部分日子僅同步候選子集（約半市場 ~545 檔），與完整日（~1200 檔）
  /// 等權重混入 sparkline 會使漲跌比逐日跳動失真（曾出現完整日 0.557 ↔
  /// 半套日 0.279/0.677），且污染情緒歷史（advanceRatio 佔 35% 權重）。
  /// 故以 [minCoverage]（預設 [kMinSymbolsForCompleteTradingDay]）濾除半套
  /// 日，只保留個股報價數達門檻的完整日。完整日約佔交易日 4-5 成，故回看窗口
  /// 放寬至 days*5 以確保能取到足夠完整日。
  ///
  /// 同時回傳上漲／下跌股的成交值（close × volume；缺量時乘積為 NULL、
  /// SUM 自動略過，當日全無則為 NULL → 讀成 0），供情緒
  /// 儀表的資金流向（上漲量佔比）與漲跌比共用同一組完整日。
  ///
  /// 回傳 `Map<String, List<({DateTime date, int advance, int decline,
  /// int unchanged, double upTurnover, double downTurnover})>>`，日期降序
  /// 排列（最新在前）
  Future<
    Map<
      String,
      List<
        ({
          DateTime date,
          int advance,
          int decline,
          int unchanged,
          double upTurnover,
          double downTurnover,
        })
      >
    >
  >
  getRecentAdvanceDeclineByMarket(
    DateTime date, {
    int days = 30,
    int? minCoverage,
  }) async {
    final coverage = minCoverage ?? kMinSymbolsForCompleteTradingDay;
    final endOfDay = DateContext.normalize(date).add(const Duration(days: 1));
    // 完整日約佔交易日 4-5 成，放寬回看窗口以確保能取到足夠完整日
    final startDate = DateContext.normalize(
      date,
    ).subtract(Duration(days: days * 5 + 7));

    const query =
        '''
    SELECT sm.market, dp.date,
      SUM(CASE WHEN dp.price_change > 0 AND $_notExDividend THEN 1 ELSE 0 END)
        as advance,
      SUM(CASE WHEN dp.price_change < 0 AND $_notExDividend THEN 1 ELSE 0 END)
        as decline,
      SUM(CASE WHEN dp.price_change = 0 AND $_notExDividend THEN 1 ELSE 0 END)
        as unchanged,
      SUM(CASE WHEN dp.price_change > 0 AND $_notExDividend
        THEN dp.close * dp.volume END) as up_turnover,
      SUM(CASE WHEN dp.price_change < 0 AND $_notExDividend
        THEN dp.close * dp.volume END) as down_turnover
    FROM daily_price dp
    INNER JOIN stock_master sm ON dp.symbol = sm.symbol
    WHERE dp.date > ? AND dp.date < ?
      AND dp.close IS NOT NULL
      AND dp.price_change IS NOT NULL
    GROUP BY sm.market, dp.date
    HAVING COUNT(DISTINCT dp.symbol) >= ?
    ORDER BY dp.date DESC
  ''';

    final results = await customSelect(
      query,
      variables: [
        Variable.withDateTime(startDate),
        Variable.withDateTime(endOfDay),
        Variable.withInt(coverage),
      ],
      readsFrom: {dailyPrice, stockMaster, dividendDistribution},
    ).get();

    final byMarket =
        <
          String,
          List<
            ({
              DateTime date,
              int advance,
              int decline,
              int unchanged,
              double upTurnover,
              double downTurnover,
            })
          >
        >{};
    for (final row in results) {
      final market = row.readNullable<String>('market');
      final rowDate = row.readNullable<DateTime>('date');
      if (market == null || rowDate == null) continue;

      byMarket.putIfAbsent(market, () => []).add((
        date: rowDate,
        advance: row.readNullable<int>('advance') ?? 0,
        decline: row.readNullable<int>('decline') ?? 0,
        unchanged: row.readNullable<int>('unchanged') ?? 0,
        upTurnover: row.readNullable<double>('up_turnover') ?? 0,
        downTurnover: row.readNullable<double>('down_turnover') ?? 0,
      ));
    }

    for (final key in byMarket.keys) {
      final list = byMarket[key]!;
      if (list.length > days) {
        byMarket[key] = list.sublist(0, days);
      }
    }

    return byMarket;
  }

  /// 取得各市場 52 週新高/新低家數（依市場分組）
  ///
  /// 對每檔個股，比較最近一個收盤與最近 [lookbackDays] 個收盤（含自己）的
  /// 最高、最低：close ≥ 最高 ⇒ 創 52 週新高、close ≤ 最低 ⇒ 創 52 週新低，
  /// 依 market 分組計數。為廣度趨勢（market breadth trend）指標。
  ///
  /// 停牌分割、減資過的股票，之前的收盤價先換算成後來的價位（[PriceRestorer]）
  /// 再比，不然分割會算成新低、減資會算成新高。整個市場的收盤價讀出來要好幾秒，
  /// 所以 SQL 一次算完原始價的結果，順便挑出可能換過價位的幾百檔，只有那些讀
  /// 出來重算。除權息不換算。
  ///
  /// 日期範圍 start = date − lookbackDays×2 日（寬鬆，確保涵蓋 252 個交易
  /// 日）、end = date+1 日。
  ///
  /// [minHistoryDays]（預設 [kNewHighLowMinHistoryDays]）為最低歷史交易日
  /// 門檻：只比對 DB 內實存交易日，故薄歷史個股（僅數十日）會被誤判
  /// 創高/創低，個股歷史筆數未達此門檻者排除，避免 over-count。
  ///
  /// 回傳 `Map<String, ({int newHighs, int newLows})>`
  Future<Map<String, ({int newHighs, int newLows})>>
  getNewHighLowCountsByMarket(
    DateTime date, {
    int lookbackDays = kNewHighLowLookbackDays,
    int minHistoryDays = kNewHighLowMinHistoryDays,
  }) async {
    final endOfDay = DateContext.normalize(date).add(const Duration(days: 1));
    // 寬鬆回看：以日曆日 lookbackDays×2 涵蓋約 lookbackDays 個交易日
    final startDate = DateContext.normalize(
      date,
    ).subtract(Duration(days: lookbackDays * 2));

    // may_restore 挑得比 [PriceRestorer] 寬：停牌至少連續缺 3 個交易日，前後兩
    // 個收盤一定隔 4 天以上；連假前後、好幾天沒成交的也會挑進來，由它判斷
    const query = '''
    WITH closes AS (
      SELECT symbol, date, close, close - price_change AS base,
        ROW_NUMBER() OVER w AS rn,
        LEAD(close) OVER w AS prev_close,
        LEAD(date) OVER w AS prev_date
      FROM daily_price
      WHERE close IS NOT NULL AND date > ? AND date < ?
      WINDOW w AS (PARTITION BY symbol ORDER BY date DESC)),
    stats AS (
      SELECT symbol, COUNT(*) AS days,
        MAX(CASE WHEN rn = 1 THEN close END) AS close,
        MAX(CASE WHEN rn <= ? THEN close END) AS hi,
        MIN(CASE WHEN rn <= ? THEN close END) AS lo,
        MAX(CASE WHEN ABS(base - prev_close) > 0.005
          THEN julianday(substr(date, 1, 10))
            - julianday(substr(prev_date, 1, 10)) >= 4
          ELSE 0 END) AS may_restore
      FROM closes GROUP BY symbol)
    SELECT s.symbol, sm.market, s.close >= s.hi AS is_high,
      s.close <= s.lo AS is_low, s.may_restore
    FROM stats s INNER JOIN stock_master sm ON sm.symbol = s.symbol
    WHERE s.days >= ?
  ''';

    final results = await customSelect(
      query,
      variables: [
        Variable.withDateTime(startDate),
        Variable.withDateTime(endOfDay),
        Variable.withInt(lookbackDays),
        Variable.withInt(lookbackDays),
        Variable.withInt(minHistoryDays),
      ],
      readsFrom: {dailyPrice, stockMaster},
    ).get();

    final restored = await _restoredHighLow(
      [
        for (final row in results)
          if (row.read<bool>('may_restore')) row.read<String>('symbol'),
      ],
      after: startDate,
      before: endOfDay,
      lookbackDays: lookbackDays,
    );

    final byMarket = <String, ({int newHighs, int newLows})>{};
    for (final row in results) {
      final market = row.read<String>('market');
      final (:isHigh, :isLow) =
          restored[row.read<String>('symbol')] ??
          (isHigh: row.read<bool>('is_high'), isLow: row.read<bool>('is_low'));
      final counts = byMarket[market] ?? (newHighs: 0, newLows: 0);
      byMarket[market] = (
        newHighs: counts.newHighs + (isHigh ? 1 : 0),
        newLows: counts.newLows + (isLow ? 1 : 0),
      );
    }

    return byMarket;
  }

  /// [symbols] 中真的換過價位的，用換算過的收盤價判斷是不是新高、新低；沒換過的
  /// 不在回傳裡。[after]、[before] 都不含
  Future<Map<String, ({bool isHigh, bool isLow})>> _restoredHighLow(
    List<String> symbols, {
    required DateTime after,
    required DateTime before,
    required int lookbackDays,
  }) async {
    if (symbols.isEmpty) return const {};
    // 沒成交的列也要讀，少了會被當成停牌
    final rows =
        await (select(dailyPrice)
              ..where(
                (t) =>
                    t.symbol.isIn(symbols) &
                    t.date.isBiggerThanValue(after) &
                    t.date.isSmallerThanValue(before),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.date)]))
            .get();

    final result = <String, ({bool isHigh, bool isLow})>{};
    final bySymbol = BatchQueryHelper.groupBySymbol(rows, (p) => p.symbol);
    for (final MapEntry(key: symbol, value: prices) in bySymbol.entries) {
      final restored = PriceRestorer.restore(prices);
      if (identical(restored, prices)) continue;
      // 最新的在前
      final closes = lastN([for (final p in restored) ?p.close], lookbackDays);
      result[symbol] = (
        isHigh: closes.every((c) => closes.first >= c),
        isLow: closes.every((c) => closes.first <= c),
      );
    }
    return result;
  }

  /// 取得指定日期的產業表現統計（指定市場）
  ///
  /// 依平均漲跌幅降序排列。
  ///
  /// [minStockCount]（預設 [kIndustryMinStockCount]）為產業納入排名的最低
  /// 個股數門檻：單一/雙股「產業」的平均漲跌幅即那一兩檔的個別波動，不構成
  /// 有意義的類股平均，卻可能憑單檔接近漲停竄上排行第一，故以 `HAVING
  /// COUNT(*) >= ?` 在 per-industry（已先以 `sm.market = ?` 過濾）層級剔除。
  /// 個股數本身仍回傳於 [({int stockCount})]，不影響既有
  /// avg/advance/decline 計算。
  Future<
    List<
      ({
        String industry,
        int stockCount,
        double avgChangePct,
        int advance,
        int decline,
      })
    >
  >
  getIndustrySummaryByMarket(
    DateTime date,
    String market, {
    int minStockCount = kIndustryMinStockCount,
  }) async {
    final startOfDay = DateContext.normalize(date);
    final endOfDay = startOfDay.add(const Duration(days: 1));

    const query =
        '''
    SELECT sm.industry, COUNT(*) as stock_count,
      AVG(dp.price_change / (dp.close - dp.price_change) * 100) as avg_change_pct,
      SUM(CASE WHEN dp.price_change > 0 AND $_notExDividend THEN 1 ELSE 0 END)
        as advance,
      SUM(CASE WHEN dp.price_change < 0 AND $_notExDividend THEN 1 ELSE 0 END)
        as decline
    FROM daily_price dp
    INNER JOIN stock_master sm ON dp.symbol = sm.symbol
    WHERE dp.date >= ? AND dp.date < ? AND sm.market = ?
      AND dp.close IS NOT NULL AND dp.price_change IS NOT NULL
      AND (dp.close - dp.price_change) != 0
      AND sm.industry IS NOT NULL
    GROUP BY sm.industry
    HAVING COUNT(*) >= ?
    ORDER BY avg_change_pct DESC
  ''';

    final results = await customSelect(
      query,
      variables: [
        Variable.withDateTime(startOfDay),
        Variable.withDateTime(endOfDay),
        Variable.withString(market),
        Variable.withInt(minStockCount),
      ],
      readsFrom: {dailyPrice, stockMaster, dividendDistribution},
    ).get();

    return results.map((row) {
      return (
        industry: row.readNullable<String>('industry') ?? '',
        stockCount: row.readNullable<int>('stock_count') ?? 0,
        avgChangePct: row.readNullable<double>('avg_change_pct') ?? 0.0,
        advance: row.readNullable<int>('advance') ?? 0,
        decline: row.readNullable<int>('decline') ?? 0,
      );
    }).toList();
  }
}
