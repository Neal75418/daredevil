// 上櫃指定日期估值（櫃買中心 afterTrading/peQryDate）的解析
//
// 回應形狀照 2024/01/02 與 2020/07/01 的實際回應：代號與名稱帶尾端空白、
// 沒有本益比時是 N/A、休市日回 stat ok、0 列。
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/remote/tpex_client.dart';

class MockDio extends Mock implements Dio {}

const _fields = ['股票代號', '公司名稱', '本益比', '每股股利', '股利年度', '殖利率(%)', '股價淨值比'];
const _rows = [
  ['1240', '茂生農經        ', '17.13', '2.70000000', 112, '2.50', '1.48'],
  ['1258', '其祥-KY         ', 'N/A', '0.00000000', 108, '0.00', '0.88'],
];

void main() {
  late MockDio dio;
  late TpexClient client;
  final day = DateTime(2024, 1, 2);

  setUp(() {
    dio = MockDio();
    client = TpexClient(dio: dio);
  });

  void respond({
    String stat = 'ok',
    String date = '20240102',
    int? totalCount,
    int statusCode = 200,
    List<String> fields = _fields,
    List<List<Object>> rows = _rows,
  }) {
    when(
      () => dio.get<dynamic>(
        any(),
        queryParameters: any(named: 'queryParameters'),
        options: any(named: 'options'),
      ),
    ).thenAnswer(
      (_) async => Response<dynamic>(
        requestOptions: RequestOptions(),
        statusCode: statusCode,
        data: {
          'stat': stat,
          'date': date,
          'tables': [
            {
              'date': '113/01/02',
              'totalCount': totalCount ?? rows.length,
              'fields': fields,
              'data': rows,
            },
          ],
        },
      ),
    );
  }

  test('三個比率照欄位名取值、日期是查詢的那天；N/A 是空值，殖利率 0 照存', () async {
    respond();

    final result = await client.getValuationForDate(day);

    expect(result, hasLength(2));
    final [first, second] = result;
    expect(
      (first.code, first.date, first.per, first.pbr, first.dividendYield),
      ('1240', day, 17.13, 1.48, 2.5),
    );
    expect((second.per, second.pbr, second.dividendYield), (null, 0.88, 0.0));
  });

  test('數字帶千分位也讀得到', () async {
    respond(
      rows: [
        ['1240', '茂生農經', '1,475.00', '0', 112, '2.50', '1.48'],
      ],
    );

    expect((await client.getValuationForDate(day)).single.per, 1475);
  });

  test('欄位換位置 → 仍照欄位名取對', () async {
    respond(
      fields: ['股價淨值比', '殖利率(%)', '本益比', '股票代號'],
      rows: [
        ['1.48', '2.50', '17.13', '1240'],
      ],
    );

    final row = (await client.getValuationForDate(day)).single;

    expect(
      (row.code, row.per, row.pbr, row.dividendYield),
      ('1240', 17.13, 1.48, 2.5),
    );
  });

  test('請求帶查詢的那天', () async {
    respond();

    await client.getValuationForDate(day);

    final params = verify(
      () => dio.get<dynamic>(
        any(),
        queryParameters: captureAny(named: 'queryParameters'),
        options: any(named: 'options'),
      ),
    ).captured.single;
    expect(params, containsPair('date', '2024/01/02'));
  });

  test('狀態碼不是 200 → 拋 ApiException，不當成那天沒有資料', () async {
    respond(statusCode: 204);
    await expectLater(
      client.getValuationForDate(day),
      throwsA(isA<ApiException>()),
    );
  });

  test('休市日（0 列）→ 空的', () async {
    respond(rows: const []);
    expect(await client.getValuationForDate(day), isEmpty);
  });

  // 不能跟休市日混在一起：回空的話那天會被當成沒有資料，沒有人知道漏了
  for (final (label, arrange) in [
    ('回的是別天', () => respond(date: '20240103')),
    ('查詢失敗', () => respond(stat: '參數輸入錯誤')),
    ('少了一個欄位', () => respond(fields: [..._fields]..[2] = '改名')),
    ('筆數對不上', () => respond(totalCount: 800)),
    (
      '有一列少了欄位',
      () => respond(
        rows: [
          ['1240', '茂生農經'],
          _rows.last,
        ],
      ),
    ),
  ]) {
    test('$label → 拋 ParseException', () async {
      arrange();
      await expectLater(
        client.getValuationForDate(day),
        throwsA(isA<ParseException>()),
      );
    });
  }
}
