import 'dart:math' show min;

import 'package:drift/drift.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/stock_patterns.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/financial_compare_client.dart';
import 'package:daredevil/data/remote/mops_client.dart';

/// 財報同步器：單季損益五項與過去各季的權益總計，寫進 `financial_data`。
///
/// 最新一季的權益由全市場資產負債表（t187ap07）每輪寫入，不在這裡。
///
/// 要補什麼看資料的來源標記（`originName`）：不是這裡寫的就換掉，所以別的
/// 來源留下的值會被官方值取代，寫過的不再查。
///
/// 來源沒有單季值的季寫成空值，不留別的來源的數字（多半是半年或全年合計）。
///
/// 失敗一律不以 [RateLimitException] 拋出：這兩個網站跟每日行情不同主機，
/// 被擋時不該中止整輪更新。
class FinancialStatementSyncer {
  const FinancialStatementSyncer({
    required AppDatabase database,
    required FinancialCompareClient compareClient,
    required MopsClient mopsClient,
    Duration requestDelay = const Duration(
      milliseconds: ApiConfig.financialRequestDelayMs,
    ),
  }) : _db = database,
       _compare = compareClient,
       _mops = mopsClient,
       _requestDelay = requestDelay;

  final AppDatabase _db;
  final FinancialCompareClient _compare;
  final MopsClient _mops;
  final Duration _requestDelay;

  static const _tag = 'FinancialSyncer';

  /// 少於這麼多家就不從「全部不對」推論網站壞了
  static const _minSample = 5;

  static const incomeOrigin = '財務比較(mopsfin)';
  static const equityOrigin = '官方季報(t163sb05)';

  /// 補單季損益，回傳寫入的公司數。
  ///
  /// 對象是 [date] 有成交、或已申報最新一季的公司；已申報的要有最新一季，
  /// 還沒申報的有前一季就夠。[priority]（自選＋熱門）排最前面，一次最多
  /// [maxBatches] 批，其餘下一次接續。
  ///
  /// 網站比公開資訊觀測站晚一天，剛申報的公司當晚查不到，隔天才補上。申報
  /// 期限過後還缺很多家、這一輪又沒有寫入時拋 [ParseException]。
  ///
  /// [shouldStop] 每批開始前問一次，喊停時已寫的留著。[onProgress] 每查完一批
  /// 回報（查了幾家, 共幾家），網站上查不到的也算查過。
  Future<int> syncMissingIncome({
    required DateTime date,
    Set<String> priority = const {},
    int maxBatches = ApiConfig.financialMaxBatchesPerRun,
    bool Function()? shouldStop,
    void Function(int done, int total)? onProgress,
  }) async {
    final latest = await _db.getLatestReportedQuarter();
    if (latest == null) return 0;
    final latestEnd = DateContext.quarterEnd(latest.year, latest.quarter);
    final previousEnd = DateContext.quarterEnd(latest.year, latest.quarter - 1);

    final reported = await _db.getReportedNetIncome(
      latest.year,
      latest.quarter,
    );
    final traded = await _tradedCompanies(date);
    final synced = await _db.getLatestEpsDatesByOrigin(incomeOrigin);
    final missing = [
      for (final symbol in {...traded, ...reported.keys}.toList()..sort())
        if (synced[symbol]?.isBefore(
              reported.containsKey(symbol) ? latestEnd : previousEnd,
            ) ??
            true)
          symbol,
    ];

    final targets = [
      ...missing.where(priority.contains),
      ...missing.where((s) => !priority.contains(s)),
    ];
    final (:companies, rows: _, :error) = await _syncIncomeBatches(
      targets.take(ApiConfig.financialBatchSize * maxBatches).toList(),
      since: DateContext.quarterEnd(
        latest.year - ApiConfig.financialHistoryYears,
        latest.quarter,
      ),
      synced: synced,
      reported: (quarterEnd: latestEnd, netIncome: reported),
      shouldStop: shouldStop,
      onProgress: onProgress,
    );
    AppLogger.info(_tag, '單季財報: 缺 ${missing.length} 家，寫入 $companies 家');
    if (error != null) throw error;
    if (companies == 0) _checkUpToDate(date, traded, synced);
    return companies;
  }

  /// 申報期限過後，有成交的公司應該幾乎都有那一季。
  ///
  /// 網站或季報清單停在舊的一季時，每一次請求都成功、也沒有公司要補，只有
  /// 這裡看得出來。
  static void _checkUpToDate(
    DateTime date,
    Set<String> traded,
    Map<String, DateTime> synced,
  ) {
    final due = TaiwanCalendar.latestDueReportQuarterEnd(date);
    final covered = traded.where((s) => !(synced[s]?.isBefore(due) ?? true));
    if (covered.length < traded.length * ApiConfig.financialMinCoverageRatio) {
      throw ParseException(
        '${due.year}Q${due.month ~/ 3} 財報的申報期限已過，'
        '${traded.length} 家只有 ${covered.length} 家有資料，疑似來源停止更新',
      );
    }
  }

  /// 重抓 [symbols] 自 [since]（季末日）起的單季損益，不管手上有沒有；
  /// 回傳寫入的公司數與列數，有一批的內容不對時附上第一個錯誤
  Future<({int companies, int rows, ParseException? error})> syncIncome(
    List<String> symbols, {
    required DateTime since,
  }) => _syncIncomeBatches(symbols, since: since);

  /// 一批失敗時：網路問題直接拋出、不再查下一批；內容不對則繼續下一批，
  /// 免得一批有問題就卡住後面所有公司。
  Future<({int companies, int rows, ParseException? error})> _syncIncomeBatches(
    List<String> symbols, {
    required DateTime since,
    Map<String, DateTime> synced = const {},
    ({DateTime quarterEnd, Map<String, double?> netIncome})? reported,
    bool Function()? shouldStop,
    void Function(int done, int total)? onProgress,
  }) async {
    var companies = 0;
    var rows = 0;
    ParseException? firstError;
    const size = ApiConfig.financialBatchSize;
    for (var i = 0; i < symbols.length; i += size) {
      if (shouldStop?.call() ?? false) break;
      try {
        final batch = await _syncIncomeBatch(
          symbols.skip(i).take(size).toList(),
          since: since,
          synced: synced,
          reported: reported,
        );
        companies += batch.companies;
        rows += batch.rows;
      } on ParseException catch (e) {
        AppLogger.warning(_tag, '單季財報有一批不收，其餘照抓', e);
        firstError ??= e;
      }
      onProgress?.call(min(i + size, symbols.length), symbols.length);
    }
    return (companies: companies, rows: rows, error: firstError);
  }

  Future<({int companies, int rows})> _syncIncomeBatch(
    List<String> symbols, {
    required DateTime since,
    required Map<String, DateTime> synced,
    required ({DateTime quarterEnd, Map<String, double?> netIncome})? reported,
  }) async {
    Future<Map<String, Map<DateTime, double?>>> fetch(
      FinancialCompareItem item,
      List<String> symbols,
    ) => _request(() => _compare.getQuarterly(item, symbols));

    // 先查 EPS：網站有比手上新的季，才值得查其餘四項
    final eps = await fetch(FinancialCompareItem.eps, symbols);
    if (eps.isEmpty && reported != null) {
      final filed = symbols.where(reported.netIncome.containsKey).length;
      if (filed >= _minSample) throw ParseException('$filed 家已申報的公司，網站一家都查不到');
    }
    final ready = [
      for (final MapEntry(key: symbol, value: quarters) in eps.entries)
        if (quarters.keys.any(
          (q) => !q.isBefore(since) && (synced[symbol]?.isBefore(q) ?? true),
        ))
          symbol,
    ];
    if (ready.isEmpty) return (companies: 0, rows: 0);

    final series = {FinancialCompareItem.eps: eps};
    for (final item in FinancialCompareItem.values) {
      if (item == FinancialCompareItem.eps) continue;
      series[item] = await fetch(item, ready);
    }
    if (reported != null) {
      _checkAgainstReported(
        series[FinancialCompareItem.netIncome]!,
        reported.netIncome,
        reported.quarterEnd,
      );
    }

    final entries = [
      for (final MapEntry(key: item, value: companies) in series.entries)
        for (final symbol in ready)
          for (final quarter in eps[symbol]!.keys)
            if (!quarter.isBefore(since))
              FinancialDataCompanion.insert(
                symbol: symbol,
                date: quarter,
                statementType: 'INCOME',
                dataType: item.dataType,
                value: Value(companies[symbol]?[quarter]),
                originName: const Value(incomeOrigin),
              ),
    ];
    await _db.insertFinancialData(entries);
    return (companies: ready.length, rows: entries.length);
  }

  /// 單季淨利從第一季加到 [quarterEnd]，應該等於官方的累計淨利（仟元）。
  ///
  /// 個別公司自己申報的單季與累計對不上是常態（不到 1%），過半對不上就是
  /// 網站的單位或口徑變了，整批不收。一批裡能比對的不到 [_minSample] 家時不
  /// 判斷。
  static void _checkAgainstReported(
    Map<String, Map<DateTime, double?>> netIncome,
    Map<String, double?> reported,
    DateTime quarterEnd,
  ) {
    final quarters = [
      for (var q = 1; q <= quarterEnd.month ~/ 3; q++)
        DateContext.quarterEnd(quarterEnd.year, q),
    ];
    var compared = 0;
    var mismatched = 0;
    for (final MapEntry(key: symbol, value: series) in netIncome.entries) {
      final expected = reported[symbol];
      final values = [for (final q in quarters) ?series[q]];
      if (expected == null || values.length < quarters.length) continue;
      final total = values.fold(0.0, (sum, value) => sum + value);
      compared++;
      // 三季各自捨入到仟元，合計最多差 2 仟元
      if ((total / 1000 - expected).abs() > 2) mismatched++;
    }
    if (compared >= _minSample && mismatched * 2 > compared) {
      throw ParseException('單季淨利與官方累計對不上（$mismatched/$compared 家），疑似單位或口徑變了');
    }
  }

  /// 補過去各季的權益總計，回傳寫入的季數。
  ///
  /// 範圍跟單季損益一樣（最新一季往回兩年），由近到遠，一輪最多
  /// [ApiConfig.equityHistoryMaxQuartersPerRun] 季。每季只抓一次；檔數已經
  /// 夠的（當季由 t187ap07 寫過）不抓。
  Future<int> syncEquityHistory({required DateTime date}) async {
    final latest = await _db.getLatestReportedQuarter();
    if (latest == null) return 0;
    final enough =
        (await _tradedCompanies(date)).length *
        ApiConfig.financialMinCoverageRatio;
    final known = {
      for (final stock in await _db.getAllActiveStocks()) stock.symbol,
    };

    var written = 0;
    for (var back = 1; back <= ApiConfig.financialHistoryYears * 4; back++) {
      if (written == ApiConfig.equityHistoryMaxQuartersPerRun) break;
      final quarterEnd = DateContext.quarterEnd(
        latest.year,
        latest.quarter - back,
      );
      final origins = await _db.countEquityByOrigin(quarterEnd);
      if (origins.containsKey(equityOrigin)) continue;
      if (origins.values.fold(0, (sum, n) => sum + n) >= enough) continue;

      final equity = <String, double>{};
      for (final market in MopsMarket.values) {
        final rows = await _request(
          () => _mops.getTotalEquity(
            year: quarterEnd.year,
            quarter: quarterEnd.month ~/ 3,
            market: market,
          ),
        );
        if (rows.isEmpty) {
          throw ParseException(
            '權益總計 ${DateContext.formatYmd(quarterEnd)}(${market.name}) 沒有資料',
          );
        }
        equity.addAll(rows);
      }
      await _db.insertFinancialData([
        for (final MapEntry(key: symbol, :value) in equity.entries)
          if (known.contains(symbol))
            FinancialDataCompanion.insert(
              symbol: symbol,
              date: quarterEnd,
              statementType: 'BALANCE',
              dataType: 'Equity',
              value: Value(value),
              originName: const Value(equityOrigin),
            ),
      ]);
      written++;
    }
    if (written > 0) AppLogger.info(_tag, '過去的權益總計: 補 $written 季');
    return written;
  }

  /// [date] 有成交的公司（四碼、不含 ETF）
  Future<Set<String>> _tradedCompanies(DateTime date) async => {
    for (final price in await _db.getPricesForDate(date))
      if (StockPatterns.isValidCode(price.symbol) &&
          !StockPatterns.isEtfCode(price.symbol))
        price.symbol,
  };

  Future<T> _request<T>(Future<T> Function() send) async {
    try {
      return await send();
    } catch (e) {
      if (e is! RateLimitException && e is! NetworkException) rethrow;
      // 不帶原因：設定頁用訊息文字判斷每日行情的來源有沒有被限流，網路錯誤
      // 的原因裡也可能有 429
      AppLogger.warning(_tag, '財報來源連不上', e);
      throw const NetworkException('財報來源連不上');
    } finally {
      await Future<void>.delayed(_requestDelay);
    }
  }
}
