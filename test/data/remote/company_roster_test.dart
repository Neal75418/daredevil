// 官方公司名冊（上市 t187ap03_L、上櫃 mopsfin_t187ap03_O）的抓取與解析
//
// 欄位名與值的形狀照 2026-12-25 的實際回應：上市是中文欄名、上櫃是英文欄名，
// 產業別都是兩碼代碼。
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/api_endpoints.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/remote/company_roster.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';

class MockDio extends Mock implements Dio {}

void main() {
  setUpAll(() => registerFallbackValue(Options()));

  late MockDio dio;

  setUp(() => dio = MockDio());

  void respond(String url, Object? body, {int status = 200}) {
    when(
      () => dio.get<dynamic>(url, options: any(named: 'options')),
    ).thenAnswer(
      (_) async => Response<dynamic>(
        requestOptions: RequestOptions(),
        statusCode: status,
        data: body,
      ),
    );
  }

  const twseRow = {
    '出表日期': '1151223',
    '公司代號': '2330',
    '公司名稱': '台灣積體電路製造股份有限公司',
    '公司簡稱': '台積電',
    '產業別': '24',
  };
  const tpexRow = {
    'Date': '1151224',
    'SecuritiesCompanyCode': '5483',
    'CompanyName': '中美矽晶製品股份有限公司',
    'CompanyAbbreviation': '中美晶',
    'SecuritiesIndustryCode': '24',
  };

  test('上市：代號、簡稱、產業代碼', () async {
    respond(ApiEndpoints.twseStockInfo, [twseRow]);
    expect(await TwseClient(dio: dio).getCompanyRoster(), [
      (code: '2330', name: '台積電', industryCode: '24'),
    ]);
  });

  test('上櫃：代號、簡稱、產業代碼', () async {
    respond(ApiEndpoints.tpexStockInfo, [tpexRow]);
    expect(await TpexClient(dio: dio).getCompanyRoster(), [
      (code: '5483', name: '中美晶', industryCode: '24'),
    ]);
  });

  test('前後空白去掉；缺代號或簡稱的列跳過、缺產業別的列留著', () {
    List<CompanyListing> parse(List<Object?> rows) =>
        CompanyRoster.parse(rows, codeKey: 'c', nameKey: 'n', industryKey: 'i');
    expect(
      parse([
        {'c': ' 1101 ', 'n': ' 台泥 ', 'i': ' 01 '},
        {'c': '1102', 'n': '亞泥'},
        {'c': '', 'n': '沒有代號', 'i': '01'},
        {'c': '1103', 'n': ' ', 'i': '01'},
        'not-a-map',
      ]),
      [
        (code: '1101', name: '台泥', industryCode: '01'),
        (code: '1102', name: '亞泥', industryCode: ''),
      ],
    );
  });

  test('回網頁（端點下架或被擋）拋 RateLimitException，不當成空名冊', () async {
    respond(ApiEndpoints.twseStockInfo, '<!DOCTYPE html><html></html>');
    await expectLater(
      TwseClient(dio: dio).getCompanyRoster(),
      throwsA(isA<RateLimitException>()),
    );
  });

  test('不是清單、狀態碼不是 200 都拋 ApiException', () async {
    respond(ApiEndpoints.tpexStockInfo, {'error': 'x'});
    await expectLater(
      TpexClient(dio: dio).getCompanyRoster(),
      throwsA(isA<ApiException>()),
    );
    respond(ApiEndpoints.tpexStockInfo, [tpexRow], status: 500);
    await expectLater(
      TpexClient(dio: dio).getCompanyRoster(),
      throwsA(isA<ApiException>()),
    );
  });
}
