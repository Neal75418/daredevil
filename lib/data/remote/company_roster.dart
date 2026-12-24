import 'package:dio/dio.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/remote/market_client_mixin.dart';

/// 官方名冊上的一家公司
///
/// [industryCode] 是兩碼的產業別代碼（名稱見 `IndustryNames.nameForCode`），
/// 來源沒填時是空字串。
typedef CompanyListing = ({String code, String name, String industryCode});

/// 上市、上櫃「公司基本資料」名冊的共用抓取與解析
///
/// 兩份是同一套申報資料，只差欄位名（上市中文、上櫃英文）。只有公司，
/// 沒有 ETF，也沒有興櫃。
abstract final class CompanyRoster {
  static Future<List<CompanyListing>> fetch({
    required Dio dio,
    required String tag,
    required String url,
    required String codeKey,
    required String nameKey,
    required String industryKey,
  }) {
    const operation = '公司名冊';
    return MarketClientMixin.executeRequest(tag, operation, () async {
      final response = await dio.get(
        url,
        options: Options(headers: {'Accept': 'application/json'}),
      );
      if (response.statusCode != 200) {
        throw ApiException(
          '$tag $operation: HTTP ${response.statusCode}',
          response.statusCode,
        );
      }
      final data = response.data;
      if (data is! List) {
        // 被擋時回的是網頁：由 decodeResponseData 認出來並拋 RateLimitException
        MarketClientMixin.decodeResponseData(data, tag, operation);
        throw ApiException('$tag $operation: 不是清單', response.statusCode);
      }
      final companies = parse(
        data,
        codeKey: codeKey,
        nameKey: nameKey,
        industryKey: industryKey,
      );
      AppLogger.info(tag, '$operation: ${companies.length} 家');
      return companies;
    });
  }

  /// 缺代號或簡稱的列跳過；缺產業別的列留著
  static List<CompanyListing> parse(
    List<dynamic> rows, {
    required String codeKey,
    required String nameKey,
    required String industryKey,
  }) {
    final companies = <CompanyListing>[];
    for (final row in rows) {
      if (row is! Map) continue;
      String field(String key) => row[key]?.toString().trim() ?? '';
      final code = field(codeKey);
      final name = field(nameKey);
      if (code.isEmpty || name.isEmpty) continue;
      companies.add((code: code, name: name, industryCode: field(industryKey)));
    }
    return companies;
  }
}
