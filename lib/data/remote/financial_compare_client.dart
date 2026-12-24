import 'package:dio/dio.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/remote/market_client_mixin.dart';

/// 可以查的單季項目
enum FinancialCompareItem {
  eps(code: 'EPS', dataType: 'EPS', yLabel: '元', unit: 1),
  netIncome(code: 'NetProfit', dataType: 'IncomeAfterTaxes'),
  revenue(code: 'Revenue', dataType: 'Revenue'),
  grossProfit(code: 'GrossProfit', dataType: 'GrossProfit'),
  operatingIncome(code: 'OperatingIncome', dataType: 'OperatingIncome');

  const FinancialCompareItem({
    required this.code,
    required this.dataType,
    this.yLabel = '仟元',
    this.unit = 1000,
  });

  /// 網站的項目代碼
  final String code;

  /// 寫進 `financial_data` 的 dataType
  final String dataType;

  final String yLabel;

  /// 網站的數字乘上這個倍數等於元
  final int unit;
}

/// 證交所「財務比較 e 點通」：上市櫃公司的單季財報，2013 年起。
///
/// 前三季是公司申報的單季值，第四季是全年減前三季。官方 openapi 的季報
/// （t187ap06）是年度累計，相減得到的單季 EPS 約一成的公司跟申報值對不上
/// （股數變動會追溯調整），所以單季走這裡。每天更新一次，比公開資訊觀測站
/// 晚一天。
///
/// 只申報半年報的公司，第二季是上半年合計、第四季是下半年合計：同一年的
/// 前一季沒有值時就不回傳。
///
/// 一次查一個項目、多家公司。查不到的代號會被**默默略過**、後面的往前移，
/// 所以公司一律用回應裡的代號對應，不靠請求的順序。
class FinancialCompareClient {
  FinancialCompareClient({Dio? dio})
    : _dio = dio ?? MarketClientMixin.createDio(ApiConfig.financialCompareUrl);

  final Dio _dio;

  static const _tag = 'MOPSFIN';

  /// 代號全部查不到時回應裡唯一的內容
  static const _unknownSymbolsMessage = '至少需要輸入一個正確的股號';

  static final _quarterLabel = RegExp(r'^(\d{4})Q([1-4])$');

  /// 代號 → 季末日 → 單季值（元），列到公司最新有值的那一季為止；沒有值、
  /// 或數字不是單季的季是 null。查不到的代號不在結果裡。
  ///
  /// 回應的格式跟預期不同時拋 [ParseException]，整批不收。
  Future<Map<String, Map<DateTime, double?>>> getQuarterly(
    FinancialCompareItem item,
    List<String> symbols,
  ) async {
    if (symbols.isEmpty) return const {};
    return MarketClientMixin.executeRequest(_tag, '單季 ${item.code}', () async {
      final response = await _dio.post<Object?>(
        '/compare/data',
        data: {
          'compareItem': item.code,
          'quarter': 'true',
          'ylabel': item.yLabel,
          'ys': '0',
          'revenue': 'true',
          'bcodeAvg': 'false',
          'companyAvg': 'false',
          'qnumber': '',
          'companyId': symbols,
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          listFormat: ListFormat.multi,
          headers: {
            'Referer': '${ApiConfig.financialCompareUrl}/',
            'X-Requested-With': 'XMLHttpRequest',
          },
        ),
      );
      if (response.statusCode != 200) {
        throw ApiException(
          '$_tag ${item.code} error: ${response.statusCode}',
          response.statusCode,
        );
      }
      final result = _parse(response.data, item, symbols.toSet());
      AppLogger.info(
        _tag,
        '單季 ${item.code}: ${result.length} 家（查 ${symbols.length} 家）',
      );
      return result;
    });
  }

  static Map<String, Map<DateTime, double?>> _parse(
    Object? data,
    FinancialCompareItem item,
    Set<String> requested,
  ) {
    Never reject(String reason) =>
        throw ParseException('$_tag ${item.code}: $reason');

    if (data is! Map<String, dynamic>) reject('回應不是 JSON 物件');
    if ('${data['message']}'.contains(_unknownSymbolsMessage)) return const {};

    final (labels, names, series) = switch (data) {
      {
        'xaxisList': final List<dynamic> labels,
        'checkedNameList': final List<dynamic> names,
        'graphData': final List<dynamic> series,
      } =>
        (labels, names, series),
      _ => reject('回應缺少欄位'),
    };
    final quarters = [
      for (final label in labels)
        switch (_quarterLabel.firstMatch('$label')) {
          final m? => DateContext.quarterEnd(
            int.parse(m[1]!),
            int.parse(m[2]!),
          ),
          null => reject('看不懂的季別 $label'),
        },
    ];
    if (names.length != series.length) {
      reject('公司清單 ${names.length} 家、資料 ${series.length} 家');
    }

    final result = <String, Map<DateTime, double?>>{};
    for (var i = 0; i < names.length; i++) {
      final name = '${names[i]}';
      final symbol = name.split(' ').first;
      if (series[i] case {
        'label': final label,
        'data': final List<dynamic> points,
      } when requested.contains(symbol) && name.startsWith('$symbol $label ')) {
        // 公司沒有這個項目時每一季都是 null；項目不存在時是空的
        if (points.isEmpty) reject('項目不存在');
        result[symbol] = _singleQuarters(quarters, {
          for (final point in points)
            if (point case [final int quarter, final num value, ...])
              quarters[quarter]: value.toDouble() * item.unit,
        });
      } else {
        reject('公司清單和資料對不起來');
      }
    }
    return result;
  }

  /// 同一年的前一季沒有值，這一季就是好幾季的合計，不能當單季
  static Map<DateTime, double?> _singleQuarters(
    List<DateTime> quarters,
    Map<DateTime, double> values,
  ) {
    bool isSingle(DateTime quarter) =>
        quarter.month == 3 ||
        values.containsKey(
          DateContext.quarterEnd(quarter.year, quarter.month ~/ 3 - 1),
        );

    final latest = quarters.lastIndexWhere(values.containsKey);
    return {
      for (final quarter in quarters.take(latest + 1))
        quarter: isSingle(quarter) ? values[quarter] : null,
    };
  }
}
