// 含息報酬指數（證交所 MFI94U）的解析
//
// 回應形狀照 2026-12-24 的實際回應：一次一整個月，日期是民國斜線、數值有
// 千分位。
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/api_endpoints.dart';
import 'package:daredevil/data/remote/twse_client.dart';

class MockDio extends Mock implements Dio {}

void main() {
  late MockDio dio;
  late TwseClient client;
  final month = DateTime(2026, 12);

  setUp(() {
    dio = MockDio();
    client = TwseClient(dio: dio);
  });

  void respond(Map<String, dynamic> body) {
    when(
      () => dio.get<dynamic>(
        any(),
        queryParameters: any(named: 'queryParameters'),
      ),
    ).thenAnswer(
      (_) async => Response<dynamic>(
        requestOptions: RequestOptions(),
        statusCode: 200,
        data: body,
      ),
    );
  }

  Map<String, dynamic> body({
    List<String> fields = const ['日　期', '發行量加權股價報酬指數'],
    required List<List<String>> rows,
  }) => {
    'stat': 'OK',
    'title': '115年12月 發行量加權股價報酬指數',
    'date': '20261201',
    'fields': fields,
    'data': rows,
    'total': rows.length,
  };

  test('整個月逐日解析：民國日期、千分位', () async {
    respond(
      body(
        rows: [
          ['115/12/23', '86,319.12'],
          ['115/12/24', '88,099.85'],
        ],
      ),
    );

    expect(await client.getTotalReturnIndex(month), {
      DateTime(2026, 12, 23): 86319.12,
      DateTime(2026, 12, 24): 88099.85,
    });
  });

  test('請求帶當月 1 日', () async {
    respond(
      body(
        rows: [
          ['115/12/24', '88,099.85'],
        ],
      ),
    );

    await client.getTotalReturnIndex(DateTime(2026, 12, 24));

    final [path, params] = verify(
      () => dio.get<dynamic>(
        captureAny(),
        queryParameters: captureAny(named: 'queryParameters'),
      ),
    ).captured;
    expect(path, ApiEndpoints.twseTotalReturnIndex);
    expect(params, {'response': 'json', 'date': '20261201'});
  });

  test('數值欄用名稱找：前面多一欄也取得到對的值', () async {
    respond(
      body(
        fields: ['日　期', '發行量加權股價指數', '發行量加權股價報酬指數'],
        rows: [
          ['115/12/24', '38,040.02', '88,099.85'],
        ],
      ),
    );

    expect(await client.getTotalReturnIndex(month), {
      DateTime(2026, 12, 24): 88099.85,
    });
  });

  test('找不到數值欄 → 整批不收', () async {
    respond(
      body(
        fields: ['日　期', '發行量加權股價指數'],
        rows: [
          ['115/12/24', '38,040.02'],
        ],
      ),
    );

    expect(await client.getTotalReturnIndex(month), isEmpty);
  });

  test('日期或數值讀不懂、數值是 0、少欄的列略過，其餘照收', () async {
    respond(
      body(
        rows: [
          ['合計', '1.00'],
          ['115/12/21', '--'],
          ['115/12/22', '0.00'],
          ['115/12/23'],
          ['115/12/24', '88,099.85'],
        ],
      ),
    );

    expect(await client.getTotalReturnIndex(month), {
      DateTime(2026, 12, 24): 88099.85,
    });
  });

  test('不是請求那個月的列略過', () async {
    respond(
      body(
        rows: [
          ['115/11/30', '95,092.00'],
          ['114/12/24', '60,000.00'],
          // 民國年欄位改成西元時會算出 3937 年
          ['2026/12/23', '86,319.12'],
          ['115/12/24', '88,099.85'],
        ],
      ),
    );

    expect(await client.getTotalReturnIndex(month), {
      DateTime(2026, 12, 24): 88099.85,
    });
  });

  test('當月還沒有資料（stat 不是 OK）→ 空的', () async {
    respond({'stat': '很抱歉，沒有符合條件的資料!', 'total': 0});

    expect(await client.getTotalReturnIndex(month), isEmpty);
  });
}
