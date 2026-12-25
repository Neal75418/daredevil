import 'package:dio/dio.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/api_endpoints.dart';
import 'package:daredevil/core/constants/market_index_names.dart';
import 'package:daredevil/core/constants/stock_patterns.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/core/utils/lru_cache.dart';
import 'package:daredevil/core/utils/tw_parse_utils.dart';
import 'package:daredevil/data/models/tpex/models.dart';
import 'package:daredevil/data/models/twse/exright_preannouncement.dart';
import 'package:daredevil/data/models/twse/exright_result.dart';
import 'package:daredevil/data/models/twse/market_wide_financial.dart';
import 'package:daredevil/data/models/twse/quarterly_report_entry.dart';
import 'package:daredevil/data/models/twse/twse_market_index.dart';
import 'package:daredevil/data/remote/company_roster.dart';
import 'package:daredevil/data/remote/insider_holding_aggregator.dart';
import 'package:daredevil/data/remote/market_client_mixin.dart';

export 'package:daredevil/data/models/tpex/models.dart';

/// 台灣證券櫃檯買賣中心 (TPEX/OTC) API 客戶端
///
/// 提供免費存取上櫃股票市場資料。
/// 與 TwseClient 架構一致，用於取得上櫃股票的價格和法人資料。
/// 無需認證。
///
/// API 來源:
/// - 每日股價: https://www.tpex.org.tw/web/stock/aftertrading/daily_close_quotes/stk_quote_result.php
/// - 法人買賣: https://www.tpex.org.tw/web/stock/3insti/daily_trade/3itrade_hedge_result.php
class TpexClient {
  TpexClient({Dio? dio, AppClock clock = const SystemClock()})
    : _dio = dio ?? MarketClientMixin.createDio(ApiEndpoints.tpexBaseUrl),
      _clock = clock;

  /// 當沖凍結偵測的時間來源。可注入：守衛比對「資料日 vs 現在」，測試用
  /// 固定 payload（存檔的真實回應）時牆鐘一走過 stale 窗就整批變紅——
  /// 2026-08-29 實發：8/23 寫的測試因 fixture 日期滿 8 天全數炸掉。
  final AppClock _clock;

  static const String _tag = 'TPEX';

  /// 「回應未帶日期」的哨兵值——每日價格、法人、融資券共用的追蹤日期
  /// fail-closed 防線（見 [getAllDailyPrices]、[getAllInstitutionalData]、
  /// [getAllMarginTradingData]）：解析不到回應日期時退回此哨兵值，讓下游一律
  /// 判定為「缺日期」整批丟棄，不落回請求日或今天。
  /// 刻意選一個不可能是交易日的日期，讓「回應沒帶日期」與「日期不符」收斂到
  /// 同一條 fail-closed 路徑。
  static final DateTime _unknownDateSentinel = DateTime.utc(1970);

  final Dio _dio;
  final LruCache<String, dynamic> _cache = LruCache(
    maxSize: CacheConfig.marketClientCacheMaxSize,
    ttl: const Duration(minutes: CacheConfig.marketClientCacheTtlMin),
  );

  /// 歷史全市場行情（`/www/zh-tw/afterTrading/dailyQuotes`；回補與未定案重抓用）
  ///
  /// 口徑與每日端點 daily_close_quotes 相同（含定價交易、含零股，＝官方
  /// 個股日成交資訊）。舊的 `afterTrading/otc` 是「不含定價、整張」口徑，
  /// 只有官方的 91–98%，已停用（2026-09-26 實測）。
  Future<List<TpexDailyPrice>> getAllDailyPricesHistorical(DateTime date) {
    return MarketClientMixin.executeRequest(_tag, '歷史全市場價格', () async {
      final dateStr = TwParseUtils.formatDateSlash(date);
      final cacheKey = 'dailyQuotesHist:$dateStr';
      final cached = _cache.get(cacheKey) as List<TpexDailyPrice>?;
      if (cached != null) return cached;

      final response = await _dio.get(
        '/www/zh-tw/afterTrading/dailyQuotes',
        queryParameters: {'date': dateStr, 'response': 'json'},
      );
      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag API error: ${response.statusCode}',
          response.statusCode,
        );
      }
      final data = MarketClientMixin.decodeResponseData(
        response.data,
        _tag,
        '歷史全市場價格',
      );
      if (data == null) return <TpexDailyPrice>[];

      final result = parseDailyQuotesPrices(data, date);
      if (result.isNotEmpty) _cache.put(cacheKey, result);
      return result;
    });
  }

  /// dailyQuotes 回應 → 行情列。頂層 `date`（YYYYMMDD）≠ 請求日期就整批
  /// 丟棄（端點失效防護）。刻意不走 `extractTpexTable`：它在回應沒帶日期時
  /// 會退回請求日期（fail-open）。public 供測試。
  static List<TpexDailyPrice> parseDailyQuotesPrices(
    Map<dynamic, dynamic> json,
    DateTime requestedDate,
  ) {
    final expected = TwParseUtils.formatDateCompact(requestedDate);
    if (json['date']?.toString() != expected) return const [];

    final tables = json['tables'];
    if (tables is! List || tables.isEmpty) return const [];
    final first = tables.first;
    if (first is! Map) return const [];
    final rows = first['data'];
    if (rows is! List) return const [];

    final day = DateContext.normalize(requestedDate);
    final result = <TpexDailyPrice>[];
    for (final raw in rows) {
      if (raw is! List) continue;
      final parsed = parseDailyPriceRow(raw, day);
      if (parsed != null) result.add(parsed);
    }
    return result;
  }

  /// 取得最新交易日所有上櫃股票價格（OHLCV）
  ///
  /// 端點: [ApiEndpoints.tpexDailyPricesAll]（daily_close_quotes）。
  /// ⚠️ date 參數自 2026-06 起被端點忽略（永遠回最新日）——歷史回補
  /// 走 [getAllDailyPricesHistorical]。
  Future<List<TpexDailyPrice>> getAllDailyPrices({DateTime? date}) {
    return MarketClientMixin.executeRequest(_tag, '全市場價格', () async {
      final cacheKey = date != null
          ? 'dailyPrices:${TwParseUtils.formatDateCompact(date)}'
          : 'dailyPrices';
      final cached = _cache.get(cacheKey) as List<TpexDailyPrice>?;
      if (cached != null) return cached;

      final targetDate = date ?? _clock.now();
      final rocDateStr = TwParseUtils.toRocDateString(targetDate);

      final response = await _dio.get(
        ApiEndpoints.tpexDailyPricesAll,
        queryParameters: {'l': 'zh-tw', 'd': rocDateStr, 'o': 'json'},
      );

      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag API error: ${response.statusCode}',
          response.statusCode,
        );
      }

      final data = MarketClientMixin.decodeResponseData(
        response.data,
        _tag,
        '全市場價格',
      );
      if (data == null) return [];

      final table = MarketClientMixin.extractTpexTable(
        data,
        _unknownDateSentinel,
        _tag,
        '全市場價格',
      );
      if (table == null) return [];

      // 端點無視請求日期，寫入日期只能信回應；回應沒帶日期就整批丟棄，
      // 不可退回請求日期（fail-closed）
      if (table.date == _unknownDateSentinel) {
        AppLogger.warning(_tag, '全市場價格回應缺日期，整批丟棄');
        return [];
      }

      final result = MarketClientMixin.parseRows(
        rows: table.rows,
        parser: (row) => parseDailyPriceRow(row, table.date),
        tag: _tag,
        operation: '全市場價格',
        date: table.date,
      );
      _cache.put(cacheKey, result);
      return result;
    });
  }

  /// 解析每日行情列（daily_close_quotes 與 dailyQuotes 共用，兩者欄位相同）
  ///
  /// 列格式: [代號, 名稱, 收盤, 漲跌, 開盤, 最高, 最低, 均價, 成交股數, 成交金額, 成交筆數, 最後買價, 最後買量, 最後賣價, 最後賣量, 發行股數, 次日參考價, 次日漲停價, 次日跌停價]
  static TpexDailyPrice? parseDailyPriceRow(List<dynamic> row, DateTime date) {
    return MarketClientMixin.safeParseRow(
      row: row,
      minLength: 11,
      tag: _tag,
      operation: '每日價格',
      parser: () {
        final code = row[0]?.toString().trim() ?? '';
        // isTpexPriceCode：含上櫃 ETF（2026-07-23 稽核修復，與歷史回補一致）
        if (code.isEmpty || !StockPatterns.isTpexPriceCode(code)) return null;
        final rawChange = row[3]?.toString().trim() ?? '';
        final change = TwParseUtils.parseFormattedDouble(rawChange);
        return TpexDailyPrice(
          date: date,
          code: code,
          name: row[1]?.toString().trim() ?? '',
          close: TwParseUtils.parsePrice(row[2]),
          change: change,
          // 文字（除息／除權／除權息）＝不比價；`---`、`--`、空白是沒成交
          noComparison:
              change == null &&
              rawChange.isNotEmpty &&
              rawChange != '---' &&
              rawChange != '--',
          open: TwParseUtils.parsePrice(row[4]),
          high: TwParseUtils.parsePrice(row[5]),
          low: TwParseUtils.parsePrice(row[6]),
          volume: TwParseUtils.parseFormattedDouble(row[8]),
          turnover: TwParseUtils.parseFormattedDouble(row[9]),
        );
      },
    );
  }

  /// 取得所有上櫃股票的法人買賣超資料
  ///
  /// 端點: /web/stock/3insti/daily_trade/3itrade_hedge_result.php
  Future<List<TpexInstitutional>> getAllInstitutionalData({DateTime? date}) {
    return MarketClientMixin.executeRequest(_tag, '法人資料', () async {
      final cacheKey = date != null
          ? 'institutional:${TwParseUtils.formatDateCompact(date)}'
          : 'institutional';
      final cached = _cache.get(cacheKey) as List<TpexInstitutional>?;
      if (cached != null) return cached;

      final targetDate = date ?? _clock.now();
      final rocDateStr = TwParseUtils.toRocDateString(targetDate);

      final response = await _dio.get(
        ApiEndpoints.tpexInstitutional,
        queryParameters: {'l': 'zh-tw', 'd': rocDateStr, 't': 'D', 'o': 'json'},
      );

      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag API error: ${response.statusCode}',
          response.statusCode,
        );
      }

      final data = MarketClientMixin.decodeResponseData(
        response.data,
        _tag,
        '法人資料',
      );
      if (data == null) return [];

      final table = MarketClientMixin.extractTpexTable(
        data,
        _unknownDateSentinel,
        _tag,
        '法人資料',
      );
      if (table == null) return [];

      if (table.date == _unknownDateSentinel ||
          (date != null && !DateContext.isSameDay(table.date, date))) {
        AppLogger.warning(_tag, '法人回應日期 ${table.date} 缺失或 ≠ 請求 $date，整批丟棄');
        return [];
      }

      final result = MarketClientMixin.parseRows(
        rows: table.rows,
        parser: (row) => _parseInstitutionalRow(row, table.date),
        tag: _tag,
        operation: '法人資料',
        date: table.date,
      );
      _cache.put(cacheKey, result);
      return result;
    });
  }

  /// 解析法人資料列
  ///
  /// TPEX 欄位格式 (24 欄):
  /// [0] 代號, [1] 名稱
  /// [2-4] 外資及陸資(不含外資自營商) 買/賣/淨
  /// [5-7] 外資自營商 買/賣/淨
  /// [8-10] 外資及陸資(合計) 買/賣/淨
  /// [11-13] 投信 買/賣/淨
  /// [14-16] 自營商(自行) 買/賣/淨（[16] → dealerSelfNet，不含避險）
  /// [17-19] 自營商(避險) 買/賣/淨
  /// [20-22] 自營商(合計) 買/賣/淨
  /// [23] 三大法人買賣超股數合計
  ///
  /// 注意：TPEX API 回傳的是「股數」，直接以股落庫、不轉張
  TpexInstitutional? _parseInstitutionalRow(List<dynamic> row, DateTime date) {
    return MarketClientMixin.safeParseRow(
      row: row,
      minLength: 24,
      tag: _tag,
      operation: '法人資料',
      parser: () {
        final code = row[0]?.toString().trim() ?? '';
        if (code.isEmpty || !StockPatterns.isTpexCode(code)) return null;
        return TpexInstitutional(
          date: date,
          code: code,
          name: row[1]?.toString().trim() ?? '',
          // [2-4] 外陸資(不含外資自營)——與 TWSE T86 主欄位同口徑
          // （2026-07-23 稽核修復：原取 [8-10] 合計含外資自營，造成同一
          // DB 欄上市/上櫃兩種口徑靜默不一致）
          foreignBuy: TwParseUtils.parseFormattedDouble(row[2]) ?? 0,
          foreignSell: TwParseUtils.parseFormattedDouble(row[3]) ?? 0,
          foreignNet: TwParseUtils.parseFormattedDouble(row[4]) ?? 0,
          investmentTrustBuy: TwParseUtils.parseFormattedDouble(row[11]) ?? 0,
          investmentTrustSell: TwParseUtils.parseFormattedDouble(row[12]) ?? 0,
          investmentTrustNet: TwParseUtils.parseFormattedDouble(row[13]) ?? 0,
          dealerBuy: TwParseUtils.parseFormattedDouble(row[20]) ?? 0,
          dealerSell: TwParseUtils.parseFormattedDouble(row[21]) ?? 0,
          dealerNet: TwParseUtils.parseFormattedDouble(row[22]) ?? 0,
          // [16] 自營商(自行) 買賣超 — 不含避險，供真實主動方向 streak
          dealerSelfNet: TwParseUtils.parseFormattedDouble(row[16]) ?? 0,
          totalNet: TwParseUtils.parseFormattedDouble(row[23]) ?? 0,
        );
      },
    );
  }

  /// 取得三大法人買賣金額統計（市場總計）
  ///
  /// 端點: /web/stock/3insti/3insti_summary/3itrdsum_result.php
  /// 回傳外資、投信、自營商的買賣金額（元），可用於大盤總覽顯示
  ///
  /// [date] 可選，指定日期。省略則取最新。
  Future<TpexInstitutionalAmounts?> getInstitutionalAmounts({DateTime? date}) {
    return MarketClientMixin.executeRequest(_tag, '法人金額統計', () async {
      final targetDate = date ?? _clock.now();
      final rocDateStr = TwParseUtils.toRocDateString(targetDate);

      final response = await _dio.get(
        ApiEndpoints.tpexInstitutionalAmounts,
        queryParameters: {'l': 'zh-tw', 'd': rocDateStr, 't': 'D', 'o': 'json'},
      );

      if (response.statusCode != 200) return null;

      final data = MarketClientMixin.decodeResponseData(
        response.data,
        _tag,
        '法人金額統計',
      );
      if (data == null) return null;

      final table = MarketClientMixin.extractTpexTable(
        data,
        targetDate,
        _tag,
        '法人金額統計',
      );
      if (table == null) return null;

      final actualDate = table.date;
      final rows = table.rows;

      // data 結構:
      // [["外資及陸資合計", "買進金額", "賣出金額", "買賣超"],
      //  ["　外資及陸資(不含自營商)", ...],
      //  ["　外資自營商", ...],
      //  ["投信", ...],
      //  ["自營商合計", ...], ...]
      double foreignNet = 0;
      double trustNet = 0;
      double dealerNet = 0;

      for (final row in rows) {
        if (row is! List || row.length < 4) continue;
        final name = row[0]?.toString().trim() ?? '';
        final netAmount = TwParseUtils.parseFormattedDouble(row[3]) ?? 0;

        // 使用「外資及陸資(不含自營商)」而非合計，與 TWSE 一致
        if (name.contains('外資及陸資') && name.contains('不含')) {
          foreignNet = netAmount;
        } else if (name == '投信') {
          trustNet = netAmount;
        } else if (name == '自營商合計') {
          dealerNet = netAmount;
        }
      }

      return TpexInstitutionalAmounts(
        date: actualDate,
        foreignNet: foreignNet,
        trustNet: trustNet,
        dealerNet: dealerNet,
      );
    });
  }

  /// 取得所有上櫃股票的估值資料（本益比、股價淨值比、殖利率）
  ///
  /// 使用 TPEX OpenAPI，免費無限制。
  /// 端點: /openapi/v1/tpex_mainboard_peratio_analysis
  ///
  /// 回傳所有上櫃股票的估值資料，一次 API 呼叫取得全市場。
  Future<List<TpexValuation>> getAllValuation({DateTime? date}) {
    return MarketClientMixin.executeRequest(_tag, '估值資料', () async {
      const cacheKey = 'valuation';
      final cached = _cache.get(cacheKey) as List<TpexValuation>?;
      if (cached != null) return cached;

      // 估值 API 不回傳統一交易日，且過去 fallback 用 _clock.now()（含時間戳）→
      // 同日多次同步會產生不同 PK、無法去重。正規化到當日 00:00（同 daily_price 口徑）。
      final targetDate = DateContext.normalize(date ?? _clock.now());

      // TPEX OpenAPI 只回傳最新資料，不接受日期參數
      final response = await _dio.get(
        ApiEndpoints.tpexValuation,
        options: Options(headers: {'Accept': 'application/json'}),
      );

      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag OpenAPI error: ${response.statusCode}',
          response.statusCode,
        );
      }

      final data = response.data;
      if (data is! List) {
        AppLogger.warning(_tag, '估值資料: 非預期資料型別 (expected List)');
        return [];
      }

      final results = <TpexValuation>[];
      for (final item in data) {
        if (item is! Map<String, dynamic>) continue;
        final parsed = _parseValuationItem(item, targetDate);
        if (parsed != null) results.add(parsed);
      }

      // 估值 API 不回傳統一日期欄位，使用第一筆資料的日期或 targetDate
      final effectiveDate = results.isNotEmpty
          ? results.first.date
          : targetDate;
      final dateFormatted = TwParseUtils.formatDateYmd(effectiveDate);
      AppLogger.info(_tag, '估值資料: ${results.length} 筆 ($dateFormatted)');
      _cache.put(cacheKey, results);
      return results;
    });
  }

  /// 指定日期的上櫃估值（`afterTrading/peQryDate`；校準工具用）
  ///
  /// 休市日回空清單；回應的狀態、日期、筆數或欄位不對時拋 [ParseException]。
  Future<List<TpexValuation>> getValuationForDate(DateTime date) {
    return MarketClientMixin.executeRequest(_tag, '歷史估值', () async {
      final response = await _dio.get(
        ApiEndpoints.tpexValuationByDate,
        queryParameters: {
          'date': TwParseUtils.formatDateSlash(date),
          'response': 'json',
        },
      );
      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag API error: ${response.statusCode}',
          response.statusCode,
        );
      }
      final data = MarketClientMixin.decodeResponseData(
        response.data,
        _tag,
        '歷史估值',
      );
      final results = data == null ? null : _parseValuationForDate(data, date);
      if (results == null) {
        throw ParseException('上櫃 ${TwParseUtils.formatDateYmd(date)} 估值的回應不可信');
      }
      return results;
    });
  }

  static List<TpexValuation>? _parseValuationForDate(
    Map<dynamic, dynamic> json,
    DateTime date,
  ) {
    if (json['stat']?.toString().toLowerCase() != 'ok') return null;
    if (json['date']?.toString() != TwParseUtils.formatDateCompact(date)) {
      return null;
    }
    final tables = json['tables'];
    if (tables is! List || tables.isEmpty || tables.first is! Map) return null;
    final table = tables.first as Map<dynamic, dynamic>;
    final rawFields = table['fields'];
    final rows = table['data'];
    if (rawFields is! List || rows is! List) return null;
    if (int.tryParse(table['totalCount']?.toString() ?? '') != rows.length) {
      return null;
    }
    final fields = rawFields.map((f) => f.toString().trim()).toList();
    final [code, per, yieldRate, pbr] = [
      for (final name in const ['股票代號', '本益比', '殖利率(%)', '股價淨值比'])
        fields.indexOf(name),
    ];
    if ([code, per, yieldRate, pbr].any((i) => i < 0)) return null;
    // 整批都短時略過會變成 0 筆，跟休市日分不出來
    if (rows.any((r) => r is! List || r.length < fields.length)) return null;

    final day = DateContext.normalize(date);
    return [
      for (final row in rows)
        TpexValuation(
          date: day,
          code: row[code].toString().trim(),
          name: '',
          // 沒有本益比時是 N/A
          per: TwParseUtils.parseFormattedDouble(row[per]),
          pbr: TwParseUtils.parseFormattedDouble(row[pbr]),
          dividendYield: TwParseUtils.parseFormattedDouble(row[yieldRate]),
        ),
    ];
  }

  /// 解析估值資料項目
  ///
  /// JSON 格式:
  /// {
  ///   "Date": "1150126",           // 民國年月日 YYYMMDD
  ///   "SecuritiesCompanyCode": "1240",
  ///   "CompanyName": "茂達",
  ///   "PriceEarningRatio": "12.34",
  ///   "DividendPerShare": "2.50",
  ///   "YieldRatio": "3.45",
  ///   "PriceBookRatio": "1.23"
  /// }
  TpexValuation? _parseValuationItem(
    Map<String, dynamic> json,
    DateTime fallbackDate,
  ) {
    try {
      final code = json['SecuritiesCompanyCode']?.toString().trim() ?? '';
      if (code.isEmpty) return null;

      // 過濾非股票代碼（上櫃股票為 4 碼數字）
      if (!StockPatterns.isTpexCode(code)) return null;

      // 解析日期（使用共用驗證方法，無效時使用 fallback）
      final actualDate =
          TwParseUtils.parseCompactRocDate(json['Date']?.toString()) ??
          fallbackDate;

      // 解析數值（"N/A" 視為 null）
      double? parsePer(dynamic value) {
        if (value == null || value == 'N/A' || value == '') return null;
        return double.tryParse(value.toString());
      }

      return TpexValuation(
        date: actualDate,
        code: code,
        name: json['CompanyName']?.toString().trim() ?? '',
        per: parsePer(json['PriceEarningRatio']),
        pbr: parsePer(json['PriceBookRatio']),
        dividendYield: parsePer(json['YieldRatio']),
      );
    } catch (e) {
      AppLogger.warning(_tag, '解析估值資料失敗', e);
      return null;
    }
  }

  /// 取得所有上櫃股票的融資融券資料
  ///
  /// 端點: /web/stock/margin_trading/margin_sbl/margin_sbl_result.php
  Future<List<TpexMarginTrading>> getAllMarginTradingData({DateTime? date}) {
    return MarketClientMixin.executeRequest(_tag, '融資融券', () async {
      final cacheKey = date != null
          ? 'marginTrading:${TwParseUtils.formatDateCompact(date)}'
          : 'marginTrading';
      final cached = _cache.get(cacheKey) as List<TpexMarginTrading>?;
      if (cached != null) return cached;

      final queryParams = <String, String>{'l': 'zh-tw', 'o': 'json'};
      if (date != null) {
        queryParams['d'] = TwParseUtils.toRocDateString(date);
      }

      final response = await _dio.get(
        ApiEndpoints.tpexMarginTrading,
        queryParameters: queryParams,
      );

      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag API error: ${response.statusCode}',
          response.statusCode,
        );
      }

      final data = MarketClientMixin.decodeResponseData(
        response.data,
        _tag,
        '融資融券',
      );
      if (data == null) return [];

      // extractTpexTable 在回應缺日期表頭時會 fallback 到傳入的日期。一律傳
      // sentinel（不分是否帶請求日期）：拿請求日期或 _clock.now() 當
      // fallback，都會把「回應沒帶日期」的列蓋上一個看似合法的日期、騙過
      // 下游的日期過濾（fail open）。改傳 sentinel 後，回應沒帶日期
      // → table.date == sentinel，下方守衛直接擋掉，不落庫。
      final table = MarketClientMixin.extractTpexTable(
        data,
        _unknownDateSentinel,
        _tag,
        '融資融券',
      );
      if (table == null) return [];

      if (table.date == _unknownDateSentinel) {
        AppLogger.warning(_tag, '融資融券回應缺日期，整批丟棄');
        return [];
      }

      // 端點失效防護（fail closed）：回應日期不符或無從判定 → 整批丟棄
      if (date != null && !DateContext.isSameDay(table.date, date)) {
        AppLogger.warning(_tag, '融資融券回應日期 ${table.date} ≠ 請求 $date，丟棄');
        return [];
      }

      final result = MarketClientMixin.parseRows(
        rows: table.rows,
        parser: (row) => _parseMarginTradingRow(row, table.date),
        tag: _tag,
        operation: '融資融券',
        date: table.date,
      );
      _cache.put(cacheKey, result);
      return result;
    });
  }

  /// 解析融資融券資料列
  ///
  /// margin_balance 端點欄位格式 (20 欄，單位：張):
  /// [0] 代號, [1] 名稱
  /// [2] 前資餘額, [3] 資買, [4] 資賣, [5] 現償, [6] 資餘額,
  /// [7] 資屬證金, [8] 資使用率(%), [9] 資限額
  /// [10] 前券餘額, [11] 券賣, [12] 券買, [13] 券償, [14] 券餘額,
  /// [15] 券屬證金, [16] 券使用率(%), [17] 券限額
  /// [18] 資券相抵(張), [19] 備註
  ///
  /// 單位與 TWSE 相同（張），無需額外轉換。
  TpexMarginTrading? _parseMarginTradingRow(List<dynamic> row, DateTime date) {
    return MarketClientMixin.safeParseRow(
      row: row,
      minLength: 15,
      tag: _tag,
      operation: '融資融券',
      parser: () {
        final code = row[0]?.toString().trim() ?? '';
        if (code.isEmpty || !StockPatterns.isTpexCode(code)) return null;
        return TpexMarginTrading(
          date: date,
          code: code,
          name: row[1]?.toString().trim() ?? '',
          marginBuy: TwParseUtils.parseFormattedDouble(row[3]) ?? 0,
          marginSell: TwParseUtils.parseFormattedDouble(row[4]) ?? 0,
          marginBalance: TwParseUtils.parseFormattedDouble(row[6]) ?? 0,
          shortBuy: TwParseUtils.parseFormattedDouble(row[12]) ?? 0,
          shortSell: TwParseUtils.parseFormattedDouble(row[11]) ?? 0,
          shortBalance: TwParseUtils.parseFormattedDouble(row[14]) ?? 0,
        );
      },
    );
  }

  // ==================================================
  // Killer Features API (免費 OpenAPI)
  // ==================================================

  /// 取得上櫃注意股票清單
  ///
  /// 使用 TPEX OpenAPI，免費無限制。
  /// 端點: /openapi/v1/tpex_trading_warning_information
  ///
  /// 回傳交易量異常、價格異常波動的股票清單。
  Future<List<TpexTradingWarning>> getTradingWarnings() {
    return MarketClientMixin.executeRequest(_tag, '注意股票', () async {
      final response = await _dio.get(
        ApiEndpoints.tpexTradingWarning,
        options: Options(headers: {'Accept': 'application/json'}),
      );

      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag OpenAPI error: ${response.statusCode}',
          response.statusCode,
        );
      }

      final data = response.data;
      if (data is! List) {
        AppLogger.warning(_tag, '注意股票: 非預期資料型別');
        return [];
      }

      final results = <TpexTradingWarning>[];
      for (final item in data) {
        if (item is! Map<String, dynamic>) continue;
        final parsed = _parseTradingWarningItem(item);
        if (parsed != null) results.add(parsed);
      }

      AppLogger.info(_tag, '注意股票: ${results.length} 筆');
      return results;
    });
  }

  /// 解析注意股票項目
  ///
  /// 無效日期時回傳 null，避免污染資料庫。
  TpexTradingWarning? _parseTradingWarningItem(Map<String, dynamic> json) {
    try {
      final code = json['SecuritiesCompanyCode']?.toString().trim() ?? '';
      if (code.isEmpty) return null;

      // 解析公告日期（格式: "1150126" -> 民國 115 年 01 月 26 日）
      // TPEX OpenAPI 使用 "Date" 欄位
      final dateStr = json['Date']?.toString();
      final date = TwParseUtils.parseCompactRocDate(dateStr);
      if (date == null) {
        AppLogger.debug(_tag, '注意股票日期解析失敗: code=$code, date=$dateStr');
        return null;
      }

      return TpexTradingWarning(
        date: date,
        code: code,
        // TPEX OpenAPI 欄位: TradingInformation（交易資訊說明）
        reasonDescription: json['TradingInformation']?.toString().trim(),
        warningType: 'ATTENTION',
      );
    } catch (e) {
      AppLogger.debug(_tag, '注意股票項目解析失敗: $e');
      return null;
    }
  }

  /// 上櫃除權除息預告表（tpex_exright_prepost,免額度)——帶確定交易日
  ///
  /// 與 TWSE TWT48U_ALL 同構,為行事曆除權息事件的上櫃資料源。
  Future<List<ExRightPreannouncement>> getExRightPreannouncements() {
    return MarketClientMixin.executeRequest(_tag, '除權息預告', () async {
      final response = await _dio.get(
        ApiEndpoints.tpexExRightPreannouncement,
        options: Options(headers: {'Accept': 'application/json'}),
      );
      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag OpenAPI error: ${response.statusCode}',
          response.statusCode,
        );
      }
      final data = response.data;
      if (data is! List) {
        AppLogger.warning(_tag, '除權息預告: 非預期資料型別');
        return <ExRightPreannouncement>[];
      }
      final results = data
          .whereType<Map<String, dynamic>>()
          .map(ExRightPreannouncement.tryFromTpexJson)
          .whereType<ExRightPreannouncement>()
          .toList();
      AppLogger.info(_tag, '除權息預告: ${results.length} 筆');
      return results;
    });
  }

  /// 上櫃除權除息計算結果（exDailyQ）：[startDate]～[endDate] 每次除權息一列
  ///
  /// 回應不可信（區間與請求不符、筆數與 totalCount 不符、欄位缺漏）時拋
  /// [ApiException]，不回空清單。
  Future<List<ExRightResult>> getExRightResults({
    required DateTime startDate,
    required DateTime endDate,
  }) {
    return MarketClientMixin.executeRequest(_tag, '除權除息計算結果', () async {
      final response = await _dio.get(
        ApiEndpoints.tpexExRightResults,
        queryParameters: {
          'startDate': TwParseUtils.formatDateSlash(startDate),
          'endDate': TwParseUtils.formatDateSlash(endDate),
          'response': 'json',
        },
      );
      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag API error: ${response.statusCode}',
          response.statusCode,
        );
      }
      final data = MarketClientMixin.decodeResponseData(
        response.data,
        _tag,
        '除權除息計算結果',
      );
      final results = data == null
          ? null
          : parseExRightResults(data, startDate: startDate, endDate: endDate);
      final range =
          '${TwParseUtils.formatDateYmd(startDate)}~'
          '${TwParseUtils.formatDateYmd(endDate)}';
      if (results == null) {
        throw ApiException(
          '$_tag 除權除息計算結果: 回應不可信 ($range)',
          response.statusCode,
        );
      }
      AppLogger.info(_tag, '除權除息計算結果: ${results.length} 筆 ($range)');
      return results;
    });
  }

  /// exDailyQ 回應 → 除權除息結果。依欄位名取值，現金股利與每仟股無償配股
  /// 直接取分欄。
  ///
  /// 回傳 `[]`＝區間內沒有除權息；`null`＝回應不可信：stat 異常、頂層
  /// `date`（`YYYYMMDD~YYYYMMDD`）與請求不符、缺必要欄位、筆數與
  /// `totalCount` 不符（可能被分頁截斷，部分清單看起來會像完整的），或
  /// **任何一列**解析不了。不略過單列，理由同 TWSE
  /// `TwseClient.parseExRightResults`。前收盤與除權息參考價為必要欄位；
  /// 單列缺值時照收、存 null（理由同 TWSE）。
  static List<ExRightResult>? parseExRightResults(
    Map<dynamic, dynamic> json, {
    required DateTime startDate,
    required DateTime endDate,
  }) {
    if (json['stat']?.toString().toLowerCase() != 'ok') return null;
    final expectedRange =
        '${TwParseUtils.formatDateCompact(startDate)}~'
        '${TwParseUtils.formatDateCompact(endDate)}';
    if (json['date']?.toString() != expectedRange) return null;

    final tables = json['tables'];
    if (tables is! List || tables.isEmpty || tables.first is! Map) return null;
    final table = tables.first as Map<dynamic, dynamic>;
    final rawFields = table['fields'];
    final rows = table['data'];
    if (rawFields is! List || rows is! List) return null;
    final fields = rawFields.map((f) => f.toString().trim()).toList();
    if (int.tryParse(table['totalCount']?.toString() ?? '') != rows.length) {
      return null;
    }
    final dateCol = fields.indexOf('除權息日期');
    final codeCol = fields.indexOf('代號');
    final cashCol = fields.indexOf('現金股利');
    final sharesCol = fields.indexOf('每仟股無償配股');
    final closeCol = fields.indexOf('除權息前收盤價');
    final referenceCol = fields.indexOf('除權息參考價');
    final cols = [dateCol, codeCol, cashCol, sharesCol, closeCol, referenceCol];
    if (cols.any((i) => i < 0)) return null;
    final minLength = cols.reduce((a, b) => a > b ? a : b) + 1;
    // 開始交易基準價（除權息日的平盤價）是可選欄：沒有這欄或單列解析不了
    // 都存 null、不拒收——它只服務漲跌修正，不能拖垮股利同步
    final baseCol = fields.indexOf('開始交易基準價');

    ExRightResult? parseRow(List<dynamic> row) {
      final exDate = TwParseUtils.parseSlashRocDate(
        row[dateCol]?.toString().trim() ?? '',
      );
      final code = row[codeCol]?.toString().trim() ?? '';
      final cash = TwParseUtils.parseFormattedDouble(row[cashCol]);
      final shares = TwParseUtils.parseFormattedDouble(row[sharesCol]);
      if (exDate == null || code.isEmpty || cash == null || shares == null) {
        return null;
      }
      return ExRightResult(
        symbol: code,
        exDate: exDate,
        cashDividend: cash,
        stockSharesPerThousand: shares,
        closeBefore: TwParseUtils.parseFormattedDouble(row[closeCol]),
        referencePrice: TwParseUtils.parseFormattedDouble(row[referenceCol]),
        tradingBasePrice: baseCol >= 0 && row.length > baseCol
            ? TwParseUtils.parseFormattedDouble(row[baseCol])
            : null,
      );
    }

    final results = <ExRightResult>[];
    for (final row in rows) {
      final parsed = row is List && row.length >= minLength
          ? parseRow(row)
          : null;
      if (parsed == null) {
        AppLogger.warning(_tag, '除權除息計算結果: 無法解析的列，整批拒收: $row');
        return null;
      }
      results.add(parsed);
    }
    return results;
  }

  /// 取得上櫃處置股票清單
  ///
  /// 使用 TPEX OpenAPI，免費無限制。
  /// 端點: /openapi/v1/tpex_disposal_information
  ///
  /// 回傳交易受限制的股票清單。
  Future<List<TpexTradingWarning>> getDisposalInfo() {
    return MarketClientMixin.executeRequest(_tag, '處置股票', () async {
      final response = await _dio.get(
        ApiEndpoints.tpexDisposal,
        options: Options(headers: {'Accept': 'application/json'}),
      );

      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag OpenAPI error: ${response.statusCode}',
          response.statusCode,
        );
      }

      final data = response.data;
      if (data is! List) {
        AppLogger.warning(_tag, '處置股票: 非預期資料型別');
        return [];
      }

      final results = <TpexTradingWarning>[];
      for (final item in data) {
        if (item is! Map<String, dynamic>) continue;
        final parsed = _parseDisposalItem(item);
        if (parsed != null) results.add(parsed);
      }

      AppLogger.info(_tag, '處置股票: ${results.length} 筆');
      return results;
    });
  }

  /// 解析處置股票項目
  ///
  /// 無效日期時回傳 null，避免污染資料庫。
  TpexTradingWarning? _parseDisposalItem(Map<String, dynamic> json) {
    try {
      final code = json['SecuritiesCompanyCode']?.toString().trim() ?? '';
      if (code.isEmpty) return null;

      // 解析公告日期（必要欄位）
      // TPEX OpenAPI 使用 "Date" 欄位
      final dateStr = json['Date']?.toString();
      final date = TwParseUtils.parseCompactRocDate(dateStr);
      if (date == null) {
        AppLogger.debug(_tag, '處置股票日期解析失敗: code=$code, date=$dateStr');
        return null;
      }

      // 解析處置起訖日期（從 DispositionPeriod 欄位，格式: "1150126~1150206"）
      DateTime? startDate;
      DateTime? endDate;
      final periodStr = json['DispositionPeriod']?.toString();
      if (periodStr != null && periodStr.contains('~')) {
        final parts = periodStr.split('~');
        if (parts.length == 2) {
          startDate = TwParseUtils.parseCompactRocDate(parts[0].trim());
          endDate = TwParseUtils.parseCompactRocDate(parts[1].trim());
        }
      }

      return TpexTradingWarning(
        date: date,
        code: code,
        // TPEX OpenAPI 欄位: DispositionReasons（處置原因）
        reasonDescription: json['DispositionReasons']?.toString().trim(),
        // TPEX OpenAPI 欄位: DisposalCondition（處置措施說明）
        disposalMeasures: json['DisposalCondition']?.toString().trim(),
        disposalStartDate: startDate,
        disposalEndDate: endDate,
        warningType: 'DISPOSAL',
      );
    } catch (e) {
      AppLogger.debug(_tag, '處置股票項目解析失敗: $e');
      return null;
    }
  }

  /// 上櫃公司名冊（mopsfin_t187ap03_O）：代號、簡稱、產業別代碼
  Future<List<CompanyListing>> getCompanyRoster() => CompanyRoster.fetch(
    dio: _dio,
    tag: _tag,
    url: ApiEndpoints.tpexStockInfo,
    codeKey: 'SecuritiesCompanyCode',
    nameKey: 'CompanyAbbreviation',
    industryKey: 'SecuritiesIndustryCode',
  );

  /// 取得上櫃董監持股資料（彙總版）
  ///
  /// 使用 TPEX OpenAPI，免費無限制。
  /// 1. 從 mopsfin_t187ap03_O 取得已發行股數
  /// 2. 從 mopsfin_t187ap11_O 取得個別董監持股記錄
  /// 3. 彙總計算每家公司的董監持股比例和質押比例
  ///
  /// 回傳彙總後的董監事持股資料（每家公司一筆）。
  Future<List<TpexInsiderHolding>> getInsiderHoldings() {
    return MarketClientMixin.executeRequest(_tag, '董監持股', () async {
      // 1. 取得已發行股數
      final stockInfoResponse = await _dio.get(
        ApiEndpoints.tpexStockInfo,
        options: Options(headers: {'Accept': 'application/json'}),
      );

      final issuedSharesMap = stockInfoResponse.statusCode == 200
          ? InsiderHoldingAggregator.parseIssuedShares(
              stockInfoResponse.data,
              codeKey: 'SecuritiesCompanyCode',
              sharesKey: 'IssueShares',
            )
          : <String, double>{};

      AppLogger.debug(_tag, '已發行股數: ${issuedSharesMap.length} 家公司');

      // 2. 取得個別董監持股記錄
      final response = await _dio.get(
        ApiEndpoints.tpexInsiderHolding,
        options: Options(headers: {'Accept': 'application/json'}),
      );

      if (response.statusCode == 200) {
        // 董監持股 API 回傳 List（Dio responseType: json 會自動解析）
        final data = response.data;
        if (data is! List) {
          AppLogger.warning(_tag, '董監持股: 非預期資料型別');
          return [];
        }

        // 3-4. 彙總 + 比例計算（共用 aggregator，與 TWSE 同一套業務規則）
        final companyData = InsiderHoldingAggregator.aggregateRecords(
          data,
          codeFilter: StockPatterns.isTpexCode,
        );
        final results =
            InsiderHoldingAggregator.buildRatios(companyData, issuedSharesMap)
                .map(
                  (r) => TpexInsiderHolding(
                    date: r.date,
                    code: r.code,
                    dataYear: r.dataYear,
                    dataMonth: r.dataMonth,
                    insiderRatio: r.insiderRatio,
                    pledgeRatio: r.pledgeRatio,
                    sharesIssued: r.sharesIssued,
                  ),
                )
                .toList();

        AppLogger.info(_tag, '董監持股彙總: ${results.length} 家公司');
        return results;
      }

      throw ApiException(
        '$_tag OpenAPI error: ${response.statusCode}',
        response.statusCode,
      );
    });
  }

  /// 取得櫃買指數歷史資料
  ///
  /// 使用 TPEX OpenAPI `/v1/tpex_index`，免費無需認證。
  /// 回傳近月每日 OHLC + Change 資料，轉換為 `TwseMarketIndex` 複用現有 model。
  ///
  /// JSON 格式：
  /// ```json
  /// [{"Date":"20260312","Open":"293.80","High":"295.00","Low":"290.50",
  ///   "Close":"291.20","Change":"-2.60",...}]
  /// ```
  Future<List<TwseMarketIndex>> getTpexIndex() {
    return MarketClientMixin.executeRequest(_tag, '櫃買指數', () async {
      const cacheKey = 'tpexIndex';
      final cached = _cache.get(cacheKey) as List<TwseMarketIndex>?;
      if (cached != null) return cached;

      final response = await _dio.get(
        ApiEndpoints.tpexIndex,
        options: Options(headers: {'Accept': 'application/json'}),
      );

      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag OpenAPI error: ${response.statusCode}',
          response.statusCode,
        );
      }

      final data = response.data;
      if (data is! List) {
        AppLogger.warning(_tag, '櫃買指數: 非預期資料型別');
        return [];
      }

      final results = <TwseMarketIndex>[];
      for (final item in data) {
        if (item is! Map<String, dynamic>) continue;
        final parsed = _parseTpexIndexItem(item);
        if (parsed != null) results.add(parsed);
      }

      // 按日期升序排列（最舊在前），與 TWSE index history 一致
      results.sort((a, b) => a.date.compareTo(b.date));

      AppLogger.info(_tag, '櫃買指數: ${results.length} 筆');
      _cache.put(cacheKey, results);
      return results;
    });
  }

  /// 解析櫃買指數項目
  TwseMarketIndex? _parseTpexIndexItem(Map<String, dynamic> json) {
    try {
      final dateStr = json['Date']?.toString();
      if (dateStr == null || dateStr.length != 8) return null;

      final year = int.tryParse(dateStr.substring(0, 4));
      final month = int.tryParse(dateStr.substring(4, 6));
      final day = int.tryParse(dateStr.substring(6, 8));
      if (year == null || month == null || day == null) return null;

      final date = DateTime(year, month, day);
      final close = double.tryParse(json['Close']?.toString() ?? '');
      final change = double.tryParse(json['Change']?.toString() ?? '');
      if (close == null) return null;

      return _tpexIndexEntry(date, close, change ?? 0);
    } catch (e) {
      AppLogger.debug(_tag, '解析櫃買指數項目失敗: $e');
      return null;
    }
  }

  static TwseMarketIndex _tpexIndexEntry(
    DateTime date,
    double close,
    double change,
  ) {
    final prevClose = close - change;
    return TwseMarketIndex(
      date: date,
      name: MarketIndexNames.tpexIndex,
      close: close,
      change: change,
      changePercent: prevClose != 0 ? change / prevClose * 100 : 0,
    );
  }

  /// [month] 那個月的櫃買指數，舊到新；沒有資料的月份回空清單
  ///
  /// 回應不可信（不是要的那個月、筆數與 totalCount 不符、缺欄位、有任何
  /// 一列讀不懂）時拋 [ApiException]，不回半套。
  Future<List<TwseMarketIndex>> getTpexIndexMonth(DateTime month) {
    return MarketClientMixin.executeRequest(_tag, '櫃買指數月查詢', () async {
      final first = DateTime(month.year, month.month);
      final response = await _dio.get(
        ApiEndpoints.tpexIndexMonth,
        queryParameters: {
          'date': TwParseUtils.formatDateSlash(first),
          'response': 'json',
        },
      );
      final data = response.statusCode == 200
          ? MarketClientMixin.decodeResponseData(response.data, _tag, '櫃買指數月查詢')
          : null;
      final results = data == null ? null : _parseTpexIndexMonth(data, first);
      if (results == null) {
        throw ApiException(
          '$_tag 櫃買指數月查詢: 回應不可信 (${TwParseUtils.formatDateYmd(first)})',
          response.statusCode,
        );
      }
      return results;
    });
  }

  static List<TwseMarketIndex>? _parseTpexIndexMonth(
    Map<dynamic, dynamic> json,
    DateTime first,
  ) {
    if (json['stat']?.toString().toLowerCase() != 'ok') return null;
    if (json['date']?.toString() != TwParseUtils.formatDateCompact(first)) {
      return null;
    }
    final tables = json['tables'];
    if (tables is! List || tables.isEmpty || tables.first is! Map) return null;
    final table = tables.first as Map<dynamic, dynamic>;
    final rawFields = table['fields'];
    final rows = table['data'];
    if (rawFields is! List || rows is! List) return null;
    if (int.tryParse(table['totalCount']?.toString() ?? '') != rows.length) {
      return null;
    }
    final fields = rawFields.map((f) => f.toString().trim()).toList();
    final cols = [
      for (final name in const ['日期', '收市', '漲/跌']) fields.indexOf(name),
    ];
    if (cols.any((i) => i < 0)) return null;

    final results = <TwseMarketIndex>[];
    for (final row in rows) {
      if (row is! List || row.length < fields.length) return null;
      final date = TwParseUtils.parseAdDateOrNull(
        row[cols[0]].toString().replaceAll('/', ''),
      );
      final close = TwParseUtils.parsePrice(row[cols[1]]);
      final change = TwParseUtils.parseFormattedDouble(row[cols[2]]);
      if (date == null || close == null || change == null) return null;
      if (date.year != first.year || date.month != first.month) return null;
      results.add(_tpexIndexEntry(date, close, change));
    }
    return results..sort((a, b) => a.date.compareTo(b.date));
  }

  /// 取得上櫃公司每月營業收入彙總表
  ///
  /// 使用 TPEX OpenAPI，免費無限制。
  /// 端點: /openapi/v1/mopsfin_t187ap05_O
  ///
  /// 回傳所有上櫃公司的月營收資料，包含月增率和年增率。
  /// 一次 API 呼叫取得全市場資料，取代 FinMind 批次 API。
  Future<List<TpexMonthlyRevenue>> getAllMonthlyRevenue() {
    return MarketClientMixin.executeRequest(_tag, '月營收', () async {
      const cacheKey = 'monthlyRevenue';
      final cached = _cache.get(cacheKey) as List<TpexMonthlyRevenue>?;
      if (cached != null) return cached;

      final response = await _dio.get(
        ApiEndpoints.tpexMonthlyRevenue,
        options: Options(headers: {'Accept': 'application/json'}),
      );

      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag OpenAPI error: ${response.statusCode}',
          response.statusCode,
        );
      }

      final data = response.data;
      if (data is! List) {
        AppLogger.warning(_tag, '月營收: 非預期資料型別');
        return [];
      }

      final results = <TpexMonthlyRevenue>[];
      for (final item in data) {
        if (item is! Map<String, dynamic>) continue;
        final parsed = _parseMonthlyRevenueItem(item);
        if (parsed != null) results.add(parsed);
      }

      AppLogger.info(_tag, '月營收: ${results.length} 筆');
      _cache.put(cacheKey, results);
      return results;
    });
  }

  /// 解析月營收項目
  ///
  /// JSON 格式:
  /// {
  ///   "出表日期": "1150117",
  ///   "資料年月": "11412",           // 民國年月 YYYMM
  ///   "公司代號": "1240",
  ///   "公司名稱": "茂生農經",
  ///   "營業收入-當月營收": "240962",  // 千元
  ///   "營業收入-上月比較增減(%)": "8.26",
  ///   "營業收入-去年同月增減(%)": "-7.42",
  ///   ...
  /// }
  TpexMonthlyRevenue? _parseMonthlyRevenueItem(Map<String, dynamic> json) {
    // 解析邏輯已搬入 model(2026-08-13,含累計年增的自洽政策),
    // 這裡只留 try/catch 與記錄——model 對壞形狀回 null 不丟
    try {
      return TpexMonthlyRevenue.fromJson(json);
    } catch (e) {
      AppLogger.debug(_tag, '月營收項目解析失敗: $e');
      return null;
    }
  }

  /// 取得上櫃內部人股權轉讓申報資料
  ///
  /// 使用 TPEX OpenAPI (t187ap12_O)。
  /// 回傳董監事、經理人、大股東的股權轉讓申報記錄。
  Future<List<TpexInsiderTransfer>> getInsiderTransfers() {
    return MarketClientMixin.executeRequest(_tag, '內部人轉讓', () async {
      const cacheKey = 'insiderTransfer';
      final cached = _cache.get(cacheKey) as List<TpexInsiderTransfer>?;
      if (cached != null) return cached;

      final response = await _dio.get(
        ApiEndpoints.tpexInsiderTransfer,
        options: Options(headers: {'Accept': 'application/json'}),
      );

      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag OpenAPI error: ${response.statusCode}',
          response.statusCode,
        );
      }

      final data = response.data;
      if (data is! List) {
        AppLogger.warning(_tag, '內部人轉讓: 非預期資料型別');
        return [];
      }

      final results = <TpexInsiderTransfer>[];
      for (final item in data) {
        if (item is! Map<String, dynamic>) continue;
        final parsed = TpexInsiderTransfer.tryFromJson(item);
        if (parsed != null) results.add(parsed);
      }

      AppLogger.info(_tag, '內部人轉讓: ${results.length} 筆');
      _cache.put(cacheKey, results);
      return results;
    });
  }

  /// 上櫃全市場資產負債表(mopsfin_t187ap07_O_*,六業別合併)
  ///
  /// 與 [TwseClient.getAllBalanceSheets] 同構。
  /// ⚠️ 金額單位千元,由 model 轉成元。
  Future<List<MarketWideFinancial>> getAllBalanceSheets() {
    return MarketClientMixin.executeRequest(_tag, '資產負債表', () async {
      const cacheKey = 'balanceSheets';
      final cached = _cache.get(cacheKey) as List<MarketWideFinancial>?;
      if (cached != null) return cached;

      final results = await MarketClientMixin.fetchIndustryVariants(
        tag: _tag,
        label: '資產負債表',
        dio: _dio,
        suffixes: ApiEndpoints.quarterlyReportIndustrySuffixes,
        endpointFor: ApiEndpoints.tpexBalanceSheet,
        parseRow: MarketWideFinancial.parseBalance,
        options: Options(headers: const {'Accept': 'application/json'}),
      );
      _cache.put(cacheKey, results);
      return results;
    });
  }

  /// 取得上櫃最新一季綜合損益表(mopsfin_t187ap06_O_*,六業別合併)。
  ///
  /// 語意與 [TwseClient.getQuarterlyReports] 完全同構(欄名差異由
  /// QuarterlyReportEntry 的雙 key fallback 吸收);per-variant 隔離
  /// 同款:單業別失敗照收其餘、全滅才拋、RateLimit 直接 rethrow。
  Future<List<QuarterlyReportEntry>> getQuarterlyReports() {
    return MarketClientMixin.executeRequest(_tag, '季報', () async {
      const cacheKey = 'quarterlyReports';
      final cached = _cache.get(cacheKey) as List<QuarterlyReportEntry>?;
      if (cached != null) return cached;

      final results = await MarketClientMixin.fetchIndustryVariants(
        tag: _tag,
        label: '季報',
        dio: _dio,
        suffixes: ApiEndpoints.quarterlyReportIndustrySuffixes,
        endpointFor: ApiEndpoints.tpexQuarterlyReport,
        parseRow: (row) {
          final parsed = QuarterlyReportEntry.tryFromJson(row);
          return parsed == null ? const <QuarterlyReportEntry>[] : [parsed];
        },
        options: Options(headers: const {'Accept': 'application/json'}),
      );
      _cache.put(cacheKey, results);
      return results;
    });
  }

  /// 取得上櫃融券賣出排行
  ///
  /// 使用 TPEX OpenAPI (tpex_margin_trading_short_sell)。
  /// 回傳融券賣出排名 Top 20，含前日餘額、當日餘額及融券賣出量。
  Future<List<TpexShortSellRanking>> getShortSellRanking() {
    return MarketClientMixin.executeRequest(_tag, '融券排行', () async {
      const cacheKey = 'shortSellRanking';
      final cached = _cache.get(cacheKey) as List<TpexShortSellRanking>?;
      if (cached != null) return cached;

      final response = await _dio.get(
        ApiEndpoints.tpexShortSellRanking,
        options: Options(headers: {'Accept': 'application/json'}),
      );

      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag OpenAPI error: ${response.statusCode}',
          response.statusCode,
        );
      }

      final data = response.data;
      if (data is! List) {
        AppLogger.warning(_tag, '融券排行: 非預期資料型別');
        return [];
      }

      final results = <TpexShortSellRanking>[];
      for (final item in data) {
        if (item is! Map<String, dynamic>) continue;
        final parsed = TpexShortSellRanking.tryFromJson(item);
        if (parsed != null) results.add(parsed);
      }

      // 按排名排序
      results.sort((a, b) => a.rank.compareTo(b.rank));

      AppLogger.info(_tag, '融券排行: ${results.length} 筆');
      _cache.put(cacheKey, results);
      return results;
    });
  }

  /// 取得上櫃股東會日程
  ///
  /// 使用 TPEX OpenAPI (t187ap41_O)。
  /// 回傳股東會開會日期、地點、是否改選董監、電子投票。
  Future<List<TpexShareholderMeeting>> getShareholderMeetings() {
    return MarketClientMixin.executeRequest(_tag, '股東會日程', () async {
      const cacheKey = 'shareholderMeeting';
      final cached = _cache.get(cacheKey) as List<TpexShareholderMeeting>?;
      if (cached != null) return cached;

      final response = await _dio.get(
        ApiEndpoints.tpexShareholderMeeting,
        options: Options(headers: {'Accept': 'application/json'}),
      );

      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag OpenAPI error: ${response.statusCode}',
          response.statusCode,
        );
      }

      final data = response.data;
      if (data is! List) {
        AppLogger.warning(_tag, '股東會日程: 非預期資料型別');
        return [];
      }

      final results = <TpexShareholderMeeting>[];
      for (final item in data) {
        if (item is! Map<String, dynamic>) continue;
        final parsed = TpexShareholderMeeting.tryFromJson(item);
        if (parsed != null) results.add(parsed);
      }

      AppLogger.info(_tag, '股東會日程: ${results.length} 筆');
      _cache.put(cacheKey, results);
      return results;
    });
  }

  /// 取得上櫃產業別 EPS 資料
  ///
  /// 使用 TPEX OpenAPI (mopsfin_t187ap14_O)。
  /// 回傳各產業公司的基本每股盈餘、營收、營業利益、稅後淨利。
  /// 為季報資料，每季更新一次。
  Future<List<TpexIndustryEps>> getIndustryEps() {
    return MarketClientMixin.executeRequest(_tag, '產業EPS', () async {
      const cacheKey = 'industryEps';
      final cached = _cache.get(cacheKey) as List<TpexIndustryEps>?;
      if (cached != null) return cached;

      final response = await _dio.get(
        ApiEndpoints.tpexIndustryEps,
        options: Options(headers: {'Accept': 'application/json'}),
      );

      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag OpenAPI error: ${response.statusCode}',
          response.statusCode,
        );
      }

      final data = response.data;
      if (data is! List) {
        AppLogger.warning(_tag, '產業EPS: 非預期資料型別');
        return [];
      }

      final results = <TpexIndustryEps>[];
      for (final item in data) {
        if (item is! Map<String, dynamic>) continue;
        final parsed = TpexIndustryEps.tryFromJson(item);
        if (parsed != null) results.add(parsed);
      }

      AppLogger.info(_tag, '產業EPS: ${results.length} 筆');
      _cache.put(cacheKey, results);
      return results;
    });
  }

  /// 釋放底層 Dio HTTP 連線資源與 LRU 回應快取。
  ///
  /// 由 Riverpod provider 的 `ref.onDispose` 呼叫；ad-hoc 流程
  /// （如 `BackgroundUpdateService`）也應在 `try/finally` 中呼叫。
  void close() {
    _dio.close(force: false);
    _cache.clear();
  }

  /// 清除回應快取（每輪更新開始時呼叫，理由同 TwseClient.clearCache）
  void clearCache() => _cache.clear();

  /// 上櫃現股當沖交易統計（逐檔）
  ///
  /// 帶 `date=YYYY/MM/DD` 回指定日（實測回到 2017-01）；不帶時回
  /// 最新交易日。
  ///
  /// 回應含兩張表：第一張是全市場彙總，**逐檔在第二張**——不可重用只取
  /// `tables.first` 的既有 helper。`stat` 是小寫 `ok`（上市是大寫 `OK`）。
  Future<List<TpexDayTrading>> getAllDayTradingData({DateTime? date}) {
    return MarketClientMixin.executeRequest(_tag, '當沖資料', () async {
      final cacheKey = date == null
          ? 'tpexDayTrading'
          : 'tpexDayTrading:${TwParseUtils.formatDateCompact(date)}';
      final cached = _cache.get(cacheKey) as List<TpexDayTrading>?;
      if (cached != null) return cached;

      final response = await _dio.get(
        ApiEndpoints.tpexDayTrading,
        queryParameters: {
          'type': 'Daily',
          'response': 'json',
          if (date != null) 'date': TwParseUtils.formatDateSlash(date),
        },
        options: Options(headers: {'Accept': 'application/json'}),
      );

      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag API error: ${response.statusCode}',
          response.statusCode,
        );
      }

      final data = MarketClientMixin.decodeResponseData(
        response.data,
        _tag,
        '當沖資料',
      );
      if (data == null) return const <TpexDayTrading>[];

      if (data['stat']?.toString().toLowerCase() != 'ok') {
        return const <TpexDayTrading>[];
      }

      // 資料日期：無從驗證就整批丟棄——寫錯日期比沒資料糟。
      final dataDate = TwParseUtils.parseAdDateOrNull(data['date']?.toString());
      if (dataDate == null) {
        AppLogger.warning(_tag, '當沖回應缺 date 欄位，整批丟棄');
        return const <TpexDayTrading>[];
      }

      if (date != null) {
        // 帶日期請求：回應日期必須相等（與上市 TWTB4U 相同的守衛）
        if (!DateContext.isSameDay(dataDate, date)) {
          AppLogger.warning(_tag, '當沖回應日期 $dataDate ≠ 請求 $date，整批丟棄');
          return const <TpexDayTrading>[];
        }
      } else {
        // 不帶日期時沒有請求日期可比，以未來／過期守衛兼任端點凍結偵測。
        //
        // 日期上下界:parseAdDateOrNull 只擋 year < 2000，本路徑另補下界——
        // 本檔已有兩個端點靜默凍在某一天的前例，過期守衛同時兼任「端點凍結
        // 偵測器」；未來日期一律拒收（會寫出永遠讀不到的列）。
        final now = DateContext.normalize(_clock.now());
        if (dataDate.isAfter(now)) {
          AppLogger.warning(_tag, '當沖回應日期 $dataDate 在未來，整批丟棄');
          return const <TpexDayTrading>[];
        }
        final staleDays = now.difference(dataDate).inDays;
        if (staleDays > ApiConfig.tpexDayTradingMaxStaleDays) {
          AppLogger.warning(
            _tag,
            '當沖回應日期 $dataDate 已過期 $staleDays 天（端點可能凍結），整批丟棄',
          );
          return const <TpexDayTrading>[];
        }
      }

      // 逐檔在第二張表：**兩張表都是 6 欄**，不能用欄數判別（早期版本正是
      // 這樣寫，選到彙總表回 0 筆、不報錯、還被快取 30 分鐘）。改以 `fields`
      // 是否含「證券代號」判斷——比照 TwseClient 以 title 判別的做法。
      final tables = data['tables'];
      if (tables is! List) return const <TpexDayTrading>[];
      List<dynamic>? rows;
      for (final t in tables) {
        if (t is! Map) continue;
        final fields = t['fields'];
        if (fields is! List || !fields.contains('證券代號')) continue;
        final d = t['data'];
        if (d is List) {
          rows = d;
          break;
        }
      }
      if (rows == null) {
        AppLogger.warning(_tag, '當沖回應找不到逐檔表（fields 無「證券代號」），整批丟棄');
        return const <TpexDayTrading>[];
      }

      final result = <TpexDayTrading>[];
      for (final raw in rows) {
        if (raw is! List || raw.length < 6) continue;
        final code = raw[0]?.toString().trim() ?? '';
        // ETF／債券等非個股代號一併排除（比照上市路徑）
        if (!StockPatterns.isValidCode(code)) continue;

        // 千分位逗號、全形空白、`--` 哨兵一併處理；解析不出來就跳過該列，
        // 不落 0——0 在當沖語意下是合法值（無當沖），不可與「讀不到」混淆。
        final volume = TwParseUtils.parseFormattedDouble(raw[3]);
        final buy = TwParseUtils.parseFormattedDouble(raw[4]);
        final sell = TwParseUtils.parseFormattedDouble(raw[5]);
        if (volume == null || buy == null || sell == null) continue;

        result.add(
          TpexDayTrading(
            date: dataDate,
            code: code,
            name: raw[1]?.toString().trim() ?? '',
            buyVolume: buy,
            sellVolume: sell,
            totalVolume: volume,
          ),
        );
      }

      // 「找到表但解析出 0 筆」與「休市」在回傳值上無法區分，而它正是判別法
      // 出錯時的樣子——不快取、且出聲，否則錯誤會被凍結一個 TTL。
      if (result.isEmpty) {
        AppLogger.warning(_tag, '當沖逐檔表有 ${rows.length} 列但解析出 0 筆，不快取');
        return result;
      }

      AppLogger.info(_tag, '當沖資料: ${result.length} 筆 (上櫃, $dataDate)');
      _cache.put(cacheKey, result);
      return result;
    });
  }

  /// 上櫃股票的外資及陸資持股（全市場，不含 ETF；ETF 見
  /// `MopsClient.getOtcEtfForeignShareholding`）
  ///
  /// 休市或還沒公布回空清單；回應日期不等於 [date] 時整批丟棄。格式不符
  /// （stat、欄位名稱）拋 [ApiException]，不當成沒資料。
  Future<List<TpexForeignShareholding>> getAllForeignShareholding({
    required DateTime date,
  }) {
    const operation = '上櫃外資持股';
    return MarketClientMixin.executeRequest(_tag, operation, () async {
      final response = await _dio.get<dynamic>(
        ApiEndpoints.tpexForeignShareholding,
        queryParameters: {
          'date': TwParseUtils.formatDateSlash(date),
          'response': 'json',
        },
        options: Options(headers: {'Accept': 'application/json'}),
      );
      final data = MarketClientMixin.decodeResponseData(
        response.data,
        _tag,
        operation,
      );
      final tables = data?['tables'];
      final table = tables is List && tables.isNotEmpty ? tables.first : null;
      if (response.statusCode != 200 ||
          data?['stat']?.toString().toLowerCase() != 'ok' ||
          table is! Map ||
          table['data'] is! List) {
        throw ApiException(
          '$_tag $operation: 回應格式不符 (stat=${data?['stat']})',
          response.statusCode,
        );
      }

      final rows = table['data'] as List;
      if (rows.isEmpty) {
        AppLogger.info(_tag, '$operation: 無資料（休市或還沒公布）');
        return const <TpexForeignShareholding>[];
      }

      final dataDate = TwParseUtils.parseSlashRocDate('${table['date']}');
      if (dataDate == null || !DateContext.isSameDay(dataDate, date)) {
        AppLogger.warning(
          _tag,
          '$operation: 回應日期 ${table['date']} ≠ 請求 '
          '${DateContext.formatYmd(date)}，整批丟棄',
        );
        return const <TpexForeignShareholding>[];
      }

      // 用欄位名稱找欄：「尚可投資比率」與「持股比率」相加約等於 100，欄位
      // 換了位置時照位置取會整個相反，而且看不出來
      final fields = [
        for (final f in table['fields'] as List? ?? const []) '$f',
      ];
      int column(String prefix) {
        final i = fields.indexWhere((f) => f.startsWith(prefix));
        if (i < 0) {
          throw ApiException('$_tag $operation: 找不到欄位「$prefix」', null);
        }
        return i;
      }

      final symbol = column('代號');
      final issued = column('發行股數');
      final remaining = column('僑外資及陸資尚可投資股數');
      final ratio = column('僑外資及陸資持股比率');
      final upperLimit = column('法令投資上限比率');

      // 略過短列的話，整批都短時會變成 0 筆，看起來像還沒公布
      if (rows.any((r) => r is! List || r.length < fields.length)) {
        throw const ApiException('$_tag $operation: 有資料列的欄位比欄名少', null);
      }

      double? number(Object? v) =>
          TwParseUtils.parseFormattedDouble('$v'.replaceAll('%', ''));
      return MarketClientMixin.parseRows(
        rows: rows,
        parser: (row) => TpexForeignShareholding(
          symbol: '${row[symbol]}'.trim(),
          date: dataDate,
          sharesIssued: number(row[issued]),
          foreignRemainingShares: number(row[remaining]),
          foreignSharesRatio: number(row[ratio]),
          foreignUpperLimitRatio: number(row[upperLimit]),
        ),
        tag: _tag,
        operation: operation,
        date: dataDate,
      );
    });
  }
}
