// 櫃買指數月查詢（櫃買中心 indexInfo/inx）的解析
//
// 回應形狀照 2025/12 的實際回應：值都是字串、日期是西元、一個月一張表。
// 沒有資料的月份（太早或還沒到）回 stat ok、0 列。
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/market_index_names.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/remote/tpex_client.dart';

class MockDio extends Mock implements Dio {}

const _fields = ['日期', '開市', '最高', '最低', '收市', '漲/跌'];
const _rows = [
  ['2025/12/01', '262.20', '263.25', '259.60', '259.72', '-2.56'],
  ['2025/12/02', '259.81', '261.23', '259.13', '259.13', '-0.59'],
  ['2025/12/03', '259.47', '261.92', '259.47', '260.55', '1.42'],
];

void main() {
  late MockDio dio;
  late TpexClient client;
  final month = DateTime(2025, 12);

  setUp(() {
    dio = MockDio();
    client = TpexClient(dio: dio);
  });

  void respond({
    String stat = 'ok',
    String date = '20251201',
    int? totalCount,
    List<String> fields = _fields,
    List<List<String>> rows = _rows,
    int statusCode = 200,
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
              'title': '櫃買指數(月查詢)',
              'date': '114/12',
              'totalCount': totalCount ?? rows.length,
              'fields': fields,
              'data': rows,
            },
          ],
        },
      ),
    );
  }

  test('回應的列不照日期排 → 回傳仍是舊到新', () async {
    respond(rows: _rows.reversed.toList());

    final result = await client.getTpexIndexMonth(month);

    expect(result.map((r) => r.date.day), [1, 2, 3]);
  });

  test('一個月一次請求，收盤與漲跌照抄、漲跌幅用前一日收盤算', () async {
    respond();

    // 傳月中的日子也查整個月
    final result = await client.getTpexIndexMonth(DateTime(2025, 12, 19));

    expect(result.map((r) => r.date), [
      DateTime(2025, 12),
      DateTime(2025, 12, 2),
      DateTime(2025, 12, 3),
    ]);
    expect(result.map((r) => r.name).toSet(), {MarketIndexNames.tpexIndex});
    expect(result.first.close, 259.72);
    expect(result.first.change, -2.56);
    // 前一日收盤 262.28
    expect(result.first.changePercent, closeTo(-2.56 / 262.28 * 100, 1e-9));
    final call = verify(
      () => dio.get<dynamic>(
        captureAny(),
        queryParameters: captureAny(named: 'queryParameters'),
        options: any(named: 'options'),
      ),
    )..called(1);
    expect(call.captured.first, '/www/zh-tw/indexInfo/inx');
    expect(call.captured.last, {'date': '2025/12/01', 'response': 'json'});
  });

  test('沒有資料的月份回空清單', () async {
    respond(rows: const []);
    expect(await client.getTpexIndexMonth(month), isEmpty);
  });

  group('回應不可信就拋錯，不回半套', () {
    Future<void> expectRejected() => expectLater(
      client.getTpexIndexMonth(month),
      throwsA(isA<ApiException>()),
    );

    test('狀態碼不是 200', () async {
      respond(statusCode: 204);
      await expectRejected();
    });

    test('stat 不是 ok', () async {
      respond(stat: '參數輸入錯誤');
      await expectRejected();
    });

    test('回的不是要的那個月', () async {
      respond(date: '20261201');
      await expectRejected();
    });

    for (final day in const ['2025/11/28', '2026/12/01']) {
      test('列裡有別的月份（$day）', () async {
        respond(
          rows: [
            ..._rows,
            [day, '262.20', '263.25', '259.60', '259.72', '-2.56'],
          ],
        );
        await expectRejected();
      });
    }

    test('筆數與 totalCount 不符', () async {
      respond(totalCount: 22);
      await expectRejected();
    });

    test('少了要用的欄位', () async {
      respond(fields: const ['日期', '開市', '最高', '最低', '收盤', '漲/跌']);
      await expectRejected();
    });

    for (final (name, row) in const [
      ('收市', ['2025/12/04', '1', '1', '1', '--', '0.69']),
      ('漲跌', ['2025/12/04', '1', '1', '1', '259.86', '--']),
      ('日期', ['114/12/04', '1', '1', '1', '259.86', '0.69']),
      ('欄數', ['2025/12/04', '1', '1']),
    ]) {
      test('有一列的$name讀不懂', () async {
        respond(rows: [..._rows, row]);
        await expectRejected();
      });
    }
  });
}
