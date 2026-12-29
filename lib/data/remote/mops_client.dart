import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:meta/meta.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/stock_patterns.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/tw_parse_utils.dart';
import 'package:daredevil/data/models/shared/ytd_yoy_parser.dart';
import 'package:daredevil/data/models/tpex/tpex_foreign_shareholding.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/remote/market_client_mixin.dart';

/// MOPS(公開資訊觀測站,舊版 mopsov)月營收 CSV 的市場別
enum MopsMarket {
  sii('上市'),
  otc('上櫃');

  const MopsMarket(this.label);

  final String label;
}

/// MOPS 月營收單筆資料
class MopsMonthlyRevenue {
  const MopsMonthlyRevenue({
    required this.code,
    required this.year,
    required this.month,
    required this.revenue,
    this.momGrowth,
    this.yoyGrowth,
    this.ytdYoyGrowth,
  });

  final String code;

  /// 西元年
  final int year;
  final int month;

  /// 當月營收(千元,與 TWSE openapi t187ap05_L 同單位——2026-08-03 以
  /// 台泥 6 月值逐位元對帳驗證)
  final double revenue;
  final double? momGrowth;
  final double? yoyGrowth;

  /// 累計年增率 %(CSV [10..12] 欄;自洽失配或舊版式缺欄為 null)
  final double? ytdYoyGrowth;
}

/// 公開資訊觀測站(舊版 `mopsov.twse.com.tw`)client:月營收、上櫃 ETF 外資持股、
/// 過去各季的權益總計。
///
/// **月營收為什麼走這裡**：openapi 的彙總表只有最新一個月，申報期（每月 1～10
/// 日）結束後才換月；這裡的 t21sc03 每個月一個檔案，從 2013 年 1 月到現在，
/// 申報期間逐日增加。舊月份的檔案也會一直更新：補申報、更正，還有新掛牌公司
/// 掛牌之前的月份。
///
/// **已知風險**：mopsov 是官方舊版過渡站，可能關站；新版的靜態頁已下架（404）。
/// 關站後最新月的營收退回 openapi。
///
/// **解析策略**：t21sc03 是帶 BOM 的 UTF-8、t13sa150 是 Big5，需要的欄位（代號、
/// 年月、數字）都是 ASCII，所以一律用 latin-1 解碼（不會拋錯）；中文欄變亂碼
/// 但不讀，名稱主檔本來就有。
class MopsClient {
  MopsClient({Dio? dio})
    : _dio =
          dio ??
          (MarketClientMixin.createDio(ApiConfig.mopsBaseUrl)
            ..options.responseType = ResponseType.bytes
            // 不帶瀏覽器 UA 會被 WAF 擋(回安全頁),2026-08-03 實測
            ..options.headers['User-Agent'] = ApiConfig.mopsUserAgent);

  final Dio _dio;

  static const _tag = 'MOPS';

  /// 某個月整個市場的月營收。申報期間只有已申報的公司；還沒有人申報（檔案
  /// 只有標題列）或沒有這個檔案（404）時回空清單。
  Future<List<MopsMonthlyRevenue>> getMonthlyRevenue({
    required int year,
    required int month,
    required MopsMarket market,
  }) {
    return MarketClientMixin.executeRequest(_tag, '月營收', () async {
      final path = '/nas/t21/${market.name}/t21sc03_${year - 1911}_$month.csv';
      final response = await _dio.get<List<int>>(
        path,
        options: Options(
          validateStatus: (status) => status == 200 || status == 404,
        ),
      );
      if (response.statusCode == 404) return const [];
      if (response.data == null) {
        throw ApiException('$_tag CSV error: empty body', response.statusCode);
      }
      final rows = parseRevenueCsv(response.data!, year: year, month: month);
      AppLogger.debug(
        _tag,
        '月營收 $year/$month(${market.name}): ${rows.length} 家',
      );
      return rows;
    });
  }

  /// 解析 t21sc03 CSV(純函式,供測試直接餵 bytes)。
  ///
  /// 資料檢核(壞資料一律拒收,絕不寫入錯位值):
  /// 1. WAF 安全頁/HTML → [ApiException](整批拒收)
  /// 2. 逐列:欄數不足、資料年月 ≠ 目標月、代號非 4 位、營收非數字 → 剔除
  /// 3. **自洽檢核(主防線)**:每列用「當月/上月/去年同月營收」重算
  ///    MoM%/YoY% 與 CSV 給的值比對——欄序漂移時重算必對不上,失配列
  ///    超過容忍度即 [FormatException] 整批拒收。這驗的是語意不是形狀,
  ///    任何欄位錯位都逃不掉。
  ///
  /// 證券、投資公司的月營收可以是負的；增減率一律除以基期的絕對值（2013～
  /// 2026 年全部檔案的五十八萬個增減率都符合）。
  @visibleForTesting
  static List<MopsMonthlyRevenue> parseRevenueCsv(
    List<int> bytes, {
    required int year,
    required int month,
  }) {
    final text = latin1.decode(bytes);
    final trimmed = text.trimLeft();
    if (trimmed.startsWith('<') || text.contains('SECURITY REASONS')) {
      throw const ApiException(_mopsWafMessage, null);
    }

    final expectedYm = '${year - 1911}/$month';
    final byCode = <String, MopsMonthlyRevenue>{};
    var inconsistent = 0;
    var checked = 0;

    for (final line in text.split('\n')) {
      final fields = _splitQuotedCsvLine(line);
      if (fields.length < 10) continue;
      if (fields[1].trim() != expectedYm) continue;
      final code = fields[2].trim();
      if (!RegExp(r'^\d{4}$').hasMatch(code)) continue;
      final revenue = double.tryParse(fields[5]);
      if (revenue == null) continue;

      final prevRevenue = double.tryParse(fields[6]);
      final lastYearRevenue = double.tryParse(fields[7]);
      final mom = double.tryParse(fields[8]);
      final yoy = double.tryParse(fields[9]);

      // 自洽檢核:重算增減率 vs CSV 給的值(容忍浮點誤差 0.5 個百分點)
      var rowInconsistent = 0;
      for (final (base, given) in [
        (prevRevenue, mom),
        (lastYearRevenue, yoy),
      ]) {
        if (base == null || base == 0 || given == null) continue;
        checked++;
        final expected = (revenue - base) / base.abs() * 100;
        if ((expected - given).abs() > 0.5) rowInconsistent++;
      }
      inconsistent += rowInconsistent;
      // 逐列剔除(2026-08-05 複審 Low #3):MoM 與 YoY **雙雙**失配的列
      // 自證損毀(欄序漂移打到該列),不落庫——補上批次拒收在小樣本
      // (失配 ≤2 筆)時的失守窗;單一失配仍容忍(個股特例)。
      if (rowInconsistent >= 2) continue;

      // 累計欄([10]當月累計/[11]去年累計/[12]前期比較增減%):
      // 自洽政策與單月欄一致,但失配只廢累計欄不廢整列——
      // 累計欄壞不該拖累完好的單月資料(舊版式 <13 欄= null)
      final double? ytdYoy = fields.length >= 13
          ? parseSelfCheckedYtdYoy(
              ytdCurrent: double.tryParse(fields[10]),
              ytdPrior: double.tryParse(fields[11]),
              ytdPct: double.tryParse(fields[12]),
            )
          : null;

      byCode.putIfAbsent(
        code,
        () => MopsMonthlyRevenue(
          code: code,
          year: year,
          month: month,
          revenue: revenue,
          momGrowth: mom,
          yoyGrowth: yoy,
          ytdYoyGrowth: ytdYoy,
        ),
      );
    }

    // 失配超過「2 筆且 5%」即整批拒收——單筆異常可能是個股特例,
    // 系統性失配只會是欄序漂移
    if (checked > 0 && inconsistent > 2 && inconsistent / checked > 0.05) {
      throw FormatException(
        'MOPS CSV 欄位自洽檢核失敗($inconsistent/$checked)——'
        '疑似欄序漂移,整批拒收',
      );
    }

    return byCode.values.toList();
  }

  /// 上櫃 ETF 的外資及陸資持股（櫃買中心的全市場表不含 ETF，只有這裡有）
  ///
  /// 休市或還沒公布回空清單；頁面格式不符一律拋 [ApiException]，由呼叫端決定
  /// 怎麼處理。
  Future<List<TpexForeignShareholding>> getOtcEtfForeignShareholding({
    required DateTime date,
  }) {
    return MarketClientMixin.executeRequest(_tag, '上櫃 ETF 外資持股', () async {
      final response = await _dio.post<List<int>>(
        '/server-java/t13sa150_otc',
        data: {
          'years': '${date.year}',
          'months': '${date.month}'.padLeft(2, '0'),
          'days': '${date.day}'.padLeft(2, '0'),
          'bcode': 'ETF',
          'step': '2',
        },
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
      if (response.statusCode != 200 || response.data == null) {
        throw ApiException(
          '$_tag 上櫃 ETF 外資持股: HTTP ${response.statusCode}',
          response.statusCode,
        );
      }
      final rows = parseOtcEtfForeignShareholding(response.data!, date: date);
      AppLogger.info(
        _tag,
        '上櫃 ETF 外資持股 ${DateContext.formatYmd(date)}: ${rows.length} 筆',
      );
      return rows;
    });
  }

  /// 「查無所需資料」開頭兩個字的 Big5 bytes
  static final _noDataMark = String.fromCharCodes([0xAC, 0x64, 0xB5, 0x4C]);

  static final _etfCell = RegExp('<td[^>]*>(.*?)</td>', dotAll: true);
  static final _etfMarkup = RegExp(r'<[^>]*>|&nbsp;|\s');

  /// 解析 t13sa150_otc 的 HTML 表格（純函式，供測試直接餵 bytes）
  ///
  /// 11 欄：[0] 代號 [1] 名稱 [2] 發行股數 [3] 尚可投資股數 [4] 持有股數
  /// [5] 尚可投資比率 [6] 持股比率 [7] 投資上限比率 [8] 陸資上限比率
  /// [9] 異動原因 [10] 最近申報日期。
  ///
  /// 表頭是中文、沒解碼，所以不靠欄名：逐列驗「持有股數 ÷ 發行股數 ＝ 持股
  /// 比率」，有一列對不上就整批不收（實測 40 天、4 萬多列全部對得上，差距
  /// 不超過 0.01 個百分點）。
  @visibleForTesting
  static List<TpexForeignShareholding> parseOtcEtfForeignShareholding(
    List<int> bytes, {
    required DateTime date,
  }) {
    final text = latin1.decode(bytes);
    if (text.contains('SECURITY REASONS')) {
      throw const ApiException('MOPS 回應是 WAF 安全頁', null);
    }
    if (text.contains(_noDataMark)) return const [];

    // 頁面日期在表頭；資料列最後一欄也是民國日期，不能混進來比
    final header = text.split('<td').first;
    final pageDate = RegExp(r'\d{3}/\d{2}/\d{2}').firstMatch(header)?[0];
    final dataDate = pageDate == null
        ? null
        : TwParseUtils.parseSlashRocDate(pageDate);
    if (dataDate == null || !DateContext.isSameDay(dataDate, date)) {
      throw ApiException(
        'MOPS 上櫃 ETF 外資持股: 頁面日期 $pageDate ≠ 請求 '
        '${DateContext.formatYmd(date)}',
        null,
      );
    }

    final result = <TpexForeignShareholding>[];
    for (final row in text.split('<tr')) {
      final cells = [
        for (final m in _etfCell.allMatches(row))
          m[1]!.replaceAll(_etfMarkup, ''),
      ];
      if (cells.length != 11) continue;
      final issued = TwParseUtils.parseFormattedDouble(cells[2]);
      final held = TwParseUtils.parseFormattedDouble(cells[4]);
      final ratio = TwParseUtils.parseFormattedDouble(cells[6]);
      if (issued == null || issued <= 0 || held == null || ratio == null) {
        continue;
      }
      if ((held / issued * 100 - ratio).abs() > 0.02) {
        throw ApiException(
          'MOPS 上櫃 ETF 外資持股: ${cells[0]} 持股比率對不上，疑似欄位順序變了',
          null,
        );
      }
      result.add(
        TpexForeignShareholding(
          symbol: cells[0],
          date: dataDate,
          sharesIssued: issued,
          foreignRemainingShares: TwParseUtils.parseFormattedDouble(cells[3]),
          foreignSharesRatio: ratio,
          foreignUpperLimitRatio: TwParseUtils.parseFormattedDouble(cells[7]),
        ),
      );
    }
    if (result.isEmpty) {
      throw const ApiException('MOPS 上櫃 ETF 外資持股: 頁面沒有可用的資料列', null);
    }
    return result;
  }

  /// 某一季全市場的權益總計（元），代號 → 值。
  ///
  /// openapi 的資產負債表（t187ap07）只有最新一季，過去的季走這裡。那一季
  /// 還沒公布時回空的；頁面格式不符拋 [ApiException]、整批不收。
  Future<Map<String, double>> getTotalEquity({
    required int year,
    required int quarter,
    required MopsMarket market,
  }) {
    return MarketClientMixin.executeRequest(_tag, '權益總計', () async {
      final response = await _dio.post<List<int>>(
        '/mops/web/ajax_t163sb05',
        data: {
          'encodeURIComponent': '1',
          'step': '1',
          'firstin': '1',
          'off': '1',
          'isQuery': 'Y',
          'TYPEK': market.name,
          'year': '${year - 1911}',
          'season': '$quarter'.padLeft(2, '0'),
        },
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
      if (response.statusCode != 200 || response.data == null) {
        throw ApiException(
          '$_tag 權益總計: HTTP ${response.statusCode}',
          response.statusCode,
        );
      }
      final equity = parseTotalEquity(
        response.data!,
        quarter: quarter,
        market: market,
      );
      AppLogger.info(
        _tag,
        '權益總計 $year Q$quarter(${market.name}): ${equity.length} 家',
      );
      return equity;
    });
  }

  static final _tableRow = RegExp('<tr[^>]*>(.*?)</tr>', dotAll: true);
  static final _tableCell = RegExp('<t[hd][^>]*>(.*?)</t[hd]>', dotAll: true);

  /// 解析 t163sb05 的 HTML（純函式，供測試直接餵 bytes）
  ///
  /// 頁面依業別分成幾張表，欄數與欄名各不相同（權益叫「權益總計」或「權益
  /// 總額」），所以每張表照自己的表頭找欄位。逐列驗「資產＝負債＋權益」，有
  /// 一列對不上就整批不收（實測上市櫃八季、一萬五千多列全部相等）。
  ///
  /// 標題只有市場和季別、沒有年度，年度無從核對。
  @visibleForTesting
  static Map<String, double> parseTotalEquity(
    List<int> bytes, {
    required int quarter,
    required MopsMarket market,
  }) {
    final text = utf8.decode(bytes, allowMalformed: true);
    if (text.contains('SECURITY REASONS')) {
      throw const ApiException('MOPS 回應是 WAF 安全頁', null);
    }
    if (text.contains('查詢無資料')) return const {};

    final title =
        '${market == MopsMarket.sii ? '上市' : '上櫃'}公司第'
        '${const ['一', '二', '三', '四'][quarter - 1]}季資料';
    if (!text.contains(title)) {
      throw ApiException('MOPS 權益總計: 頁面標題不是「$title」', null);
    }

    final result = <String, double>{};
    (int, int, int)? columns;
    for (final row in _tableRow.allMatches(text)) {
      final cells = [
        for (final cell in _tableCell.allMatches(row[1]!))
          cell[1]!.replaceAll(_etfMarkup, ''),
      ];
      if (cells.isEmpty) continue;
      if (cells.first == '公司代號') {
        final [assets, liabilities, equity] = [
          for (final name in const ['資產', '負債', '權益'])
            cells.indexWhere((c) => c == '$name總計' || c == '$name總額'),
        ];
        if (assets < 0 || liabilities < 0 || equity < 0) {
          throw const ApiException('MOPS 權益總計: 表頭找不到需要的欄位', null);
        }
        columns = (assets, liabilities, equity);
        continue;
      }
      if (columns == null || !StockPatterns.isValidCode(cells.first)) continue;

      final (assetsAt, liabilitiesAt, equityAt) = columns;
      final assets = TwParseUtils.parseFormattedDouble(cells[assetsAt]);
      final liabilities = TwParseUtils.parseFormattedDouble(
        cells[liabilitiesAt],
      );
      final equity = TwParseUtils.parseFormattedDouble(cells[equityAt]);
      if (assets == null ||
          liabilities == null ||
          equity == null ||
          (assets - liabilities - equity).abs() > 1) {
        throw ApiException(
          'MOPS 權益總計: ${cells.first} 的資產不等於負債加權益，疑似欄位錯位',
          null,
        );
      }
      result[cells.first] = equity * 1000;
    }
    if (result.isEmpty) {
      throw const ApiException('MOPS 權益總計: 頁面沒有可用的資料列', null);
    }
    return result;
  }

  static const _mopsWafMessage = 'MOPS 回應非 CSV(WAF 安全頁/HTML)';

  /// 解析一行 quoted CSV(欄值不含跳脫引號,MOPS 格式實測如此)
  static List<String> _splitQuotedCsvLine(String line) {
    final fields = <String>[];
    final buf = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        inQuotes = !inQuotes;
      } else if (ch == ',' && !inQuotes) {
        fields.add(buf.toString());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    fields.add(buf.toString());
    return fields;
  }
}
