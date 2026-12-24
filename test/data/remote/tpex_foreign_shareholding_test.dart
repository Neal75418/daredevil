// 上櫃全市場外資持股（櫃買中心 insti/qfii）的解析
//
// 回應形狀照 2026-12-22 的實際回應：所有值都是字串、股數有千分位、比率帶
// 「%」。「尚可投資比率」與「持股比率」相加約等於 100，取錯欄會讓幾乎每檔
// 都像「外資持股 95%」——方向完全相反。
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/remote/tpex_client.dart';

class MockDio extends Mock implements Dio {}

const _fields = [
  '排行',
  '代號',
  '名稱',
  '發行股數(A)',
  '僑外資及陸資尚可投資股數B=A*F-C',
  '僑外資及陸資持有股數(C)',
  '僑外資及陸資尚可投資比率(D=B/A)',
  '僑外資及陸資持股比率(E=C/A)',
  '法令投資上限比率(F)',
  '備註',
];

const _row = [
  '1',
  '9911',
  '測試甲',
  '1,000,000',
  '740,000',
  '260,000',
  '74.00%',
  '26.00%',
  '100.00%',
  '',
];

void main() {
  late MockDio dio;
  late TpexClient client;
  final date = DateTime(2026, 12, 22);

  setUp(() {
    dio = MockDio();
    client = TpexClient(dio: dio);
  });

  void respond({
    String stat = 'ok',
    String? tableDate = '115/12/22',
    List<String> fields = _fields,
    Object? rows = const [_row],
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
        statusCode: 200,
        data: {
          'stat': stat,
          'date': '20261222',
          'tables': [
            {'date': ?tableDate, 'fields': fields, 'data': rows},
          ],
        },
      ),
    );
  }

  test('四個欄位各自取對，資料日取自回應', () async {
    respond();
    final r = (await client.getAllForeignShareholding(date: date)).single;
    expect(r.symbol, '9911');
    expect(r.date, date);
    expect(r.sharesIssued, 1000000);
    expect(r.foreignRemainingShares, 740000);
    expect(r.foreignSharesRatio, 26.0);
    expect(r.foreignUpperLimitRatio, 100.0);
  });

  test('請求帶西元斜線日期', () async {
    respond();
    await client.getAllForeignShareholding(date: date);
    final params =
        verify(
              () => dio.get<dynamic>(
                any(),
                queryParameters: captureAny(named: 'queryParameters'),
                options: any(named: 'options'),
              ),
            ).captured.single
            as Map<String, dynamic>;
    expect(params['date'], '2026/12/22');
  });

  test('欄位換了位置仍取到對的欄', () async {
    respond(
      fields: [..._fields.reversed],
      rows: [
        [..._row.reversed],
      ],
    );
    final r = (await client.getAllForeignShareholding(date: date)).single;
    expect(r.symbol, '9911');
    expect(r.foreignSharesRatio, 26.0);
  });

  test('讀不到的數值是 null，不是 0', () async {
    respond(
      rows: [
        [..._row]..[7] = '--',
      ],
    );
    final r = (await client.getAllForeignShareholding(date: date)).single;
    expect(r.foreignSharesRatio, isNull);
    expect(r.sharesIssued, 1000000);
  });

  test('休市或還沒公布（0 列）回空清單', () async {
    respond(rows: const []);
    expect(await client.getAllForeignShareholding(date: date), isEmpty);
  });

  test('回應日期不是請求的那天：整批丟棄', () async {
    respond(tableDate: '115/12/21');
    expect(await client.getAllForeignShareholding(date: date), isEmpty);
  });

  test('有資料卻沒有日期：無從驗證，整批丟棄', () async {
    respond(tableDate: null);
    expect(await client.getAllForeignShareholding(date: date), isEmpty);
  });

  for (final name in ['代號', '發行股數(A)', '僑外資及陸資持股比率(E=C/A)', '法令投資上限比率(F)']) {
    test('少了「$name」欄：拋例外，不當成沒資料', () async {
      respond(fields: [for (final f in _fields) f == name ? '改名了' : f]);
      await expectLater(
        client.getAllForeignShareholding(date: date),
        throwsA(isA<ApiException>()),
      );
    });
  }

  test('有一列的欄位比欄名少：拋例外，不略過那一列', () async {
    respond(rows: [_row, _row.sublist(0, 9)]);
    await expectLater(
      client.getAllForeignShareholding(date: date),
      throwsA(isA<ApiException>()),
    );
  });

  test('資料不是清單：拋例外，不當成沒資料', () async {
    respond(rows: null);
    await expectLater(
      client.getAllForeignShareholding(date: date),
      throwsA(isA<ApiException>()),
    );
  });

  test('stat 不是 ok：拋例外', () async {
    respond(stat: 'error');
    await expectLater(
      client.getAllForeignShareholding(date: date),
      throwsA(isA<ApiException>()),
    );
  });
}
