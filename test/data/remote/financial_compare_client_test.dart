// 證交所「財務比較 e 點通」的單季財報
//
// fixture 是 2026-12-24 的真實回應（拿掉重複一份內容的 json 欄）：
// - mopsfin_eps：請求 2881、9999（不存在）、2330、1101，回應只有三家
// - mopsfin_gross_profit：金融業沒有毛利，值是 null
// - mopsfin_unknown_item：項目名稱不存在時，網站照樣回 200、序列是空的
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/remote/financial_compare_client.dart';

class MockDio extends Mock implements Dio {}

void main() {
  Map<String, dynamic> fixture(String name) =>
      jsonDecode(File('test/fixtures/$name.json').readAsStringSync())
          as Map<String, dynamic>;

  late MockDio dio;
  late FinancialCompareClient client;

  setUp(() {
    dio = MockDio();
    client = FinancialCompareClient(dio: dio);
  });

  void respond(Object? data, {int statusCode = 200}) {
    when(
      () => dio.post<Object?>(
        any(),
        data: any(named: 'data'),
        options: any(named: 'options'),
      ),
    ).thenAnswer(
      (_) async => Response(
        requestOptions: RequestOptions(),
        statusCode: statusCode,
        data: data,
      ),
    );
  }

  Future<Map<String, Map<DateTime, double?>>> fetchEps([
    List<String> symbols = const ['2881', '9999', '2330', '1101'],
  ]) => client.getQuarterly(FinancialCompareItem.eps, symbols);

  test('依代號對應：中間有查不到的代號時，後面的公司不會錯位', () async {
    respond(fixture('mopsfin_eps'));
    final result = await fetchEps();
    expect(result.keys, unorderedEquals(['2881', '2330', '1101']));
    expect(result['2881']![DateTime(2026, 9, 30)], 2.13);
    expect(result['2330']![DateTime(2026, 9, 30)], 29.43);
    expect(result['1101']![DateTime(2026, 9, 30)], 0.24);
  });

  test('季別換成季末日，最早到 2013 年第一季', () async {
    respond(fixture('mopsfin_eps'));
    final series = (await fetchEps())['2330']!;
    expect(series, hasLength(55));
    expect(
      series.keys,
      containsAll([
        DateTime(2013, 3, 31),
        DateTime(2026, 6, 30),
        DateTime(2025, 12, 31),
      ]),
    );
  });

  test('金額由仟元換成元；公司沒有這個項目時是空的', () async {
    respond(fixture('mopsfin_gross_profit'));
    final result = await client.getQuarterly(FinancialCompareItem.grossProfit, [
      '2881',
      '2330',
    ]);
    expect(result['2330']![DateTime(2026, 9, 30)], 992378650000);
    expect(result['2881'], isEmpty);
  });

  group('那一季的數字不是單季', () {
    /// 2330 的 EPS，拿掉 [labels] 這幾季的值
    Future<Map<DateTime, double?>> without(List<String> labels) async {
      final data = fixture('mopsfin_eps');
      final axis = data['xaxisList'] as List;
      final series = (data['graphData'] as List)[1] as Map<String, dynamic>;
      for (final label in labels) {
        final points = series['data'] as List;
        points[axis.indexOf(label)] = [axis.indexOf(label), null];
      }
      respond(data);
      return (await fetchEps())['2330']!;
    }

    test('只申報半年報：第二季是上半年、第四季是下半年，都不收', () async {
      final series = await without(['2025Q1', '2025Q3']);
      expect(series[DateTime(2025, 3, 31)], isNull);
      expect(series[DateTime(2025, 6, 30)], isNull);
      expect(series[DateTime(2025, 9, 30)], isNull);
      expect(series[DateTime(2025, 12, 31)], isNull);
      expect(series.keys, contains(DateTime(2025, 12, 31)));
    });

    test('缺第一季：第二季不收，第三、四季是單季', () async {
      final series = await without(['2025Q1']);
      expect(series[DateTime(2025, 6, 30)], isNull);
      expect(series[DateTime(2025, 9, 30)], isNotNull);
      expect(series[DateTime(2025, 12, 31)], isNotNull);
    });

    test('去年第四季沒有值，不影響今年第一季', () async {
      final series = await without(['2024Q4']);
      expect(series[DateTime(2025, 3, 31)], isNotNull);
    });

    test('還沒公布的季不在結果裡，中間缺的季是 null', () async {
      final series = await without(['2026Q3', '2024Q1']);
      expect(series.keys, isNot(contains(DateTime(2026, 9, 30))));
      expect(series.keys, contains(DateTime(2024, 3, 31)));
      expect(series[DateTime(2024, 3, 31)], isNull);
    });
  });

  test('整批都沒有值是正常的（只查到金融業的毛利）', () async {
    final data = fixture('mopsfin_gross_profit');
    (data['checkedNameList'] as List).removeLast();
    (data['graphData'] as List).removeLast();
    respond(data);
    final result = await client.getQuarterly(FinancialCompareItem.grossProfit, [
      '2881',
    ]);
    expect(result, {'2881': isEmpty});
  });

  test('以表單送出：單季、每家一個 companyId', () async {
    respond(fixture('mopsfin_eps'));
    await fetchEps();
    final captured = verify(
      () => dio.post<Object?>(
        captureAny(),
        data: captureAny(named: 'data'),
        options: captureAny(named: 'options'),
      ),
    ).captured;
    expect(captured[0], '/compare/data');
    expect(captured[1], containsPair('compareItem', 'EPS'));
    expect(captured[1], containsPair('quarter', 'true'));
    expect(
      captured[1],
      containsPair('companyId', ['2881', '9999', '2330', '1101']),
    );
    final options = captured[2] as Options;
    expect(options.contentType, Headers.formUrlEncodedContentType);
    expect(options.listFormat, ListFormat.multi);
  });

  test('全部代號都查不到：回空的，不當成錯誤', () async {
    respond({'message': '至少需要輸入一個正確的股號或股名!'});
    expect(await fetchEps(['9999']), isEmpty);
  });

  group('格式不對就整批不收', () {
    test('項目不存在：網站照樣回 200，公司的序列是空的', () async {
      respond(fixture('mopsfin_unknown_item'));
      await expectLater(fetchEps(['2330']), throwsA(isA<ParseException>()));
    });

    test('公司清單和資料的家數不同', () async {
      for (final list in ['checkedNameList', 'graphData']) {
        final data = fixture('mopsfin_eps');
        (data[list] as List).removeLast();
        respond(data);
        await expectLater(fetchEps(), throwsA(isA<ParseException>()));
      }
    });

    test('公司清單和資料的順序不同', () async {
      final data = fixture('mopsfin_eps');
      final names = data['checkedNameList'] as List;
      data['checkedNameList'] = [names[1], names[0], names[2]];
      respond(data);
      await expectLater(fetchEps(), throwsA(isA<ParseException>()));
    });

    test('回了沒有請求的公司', () async {
      respond(fixture('mopsfin_eps'));
      await expectLater(
        fetchEps(['2881', '2330']),
        throwsA(isA<ParseException>()),
      );
    });

    test('季別的寫法變了', () async {
      final data = fixture('mopsfin_eps');
      (data['xaxisList'] as List)[54] = '2026/3';
      respond(data);
      await expectLater(fetchEps(), throwsA(isA<ParseException>()));
    });

    test('沒有資料欄，訊息也不是查無代號', () async {
      respond({'xaxisList': <String>[]});
      await expectLater(fetchEps(), throwsA(isA<ParseException>()));
      respond({'message': '系統維護中'});
      await expectLater(fetchEps(), throwsA(isA<ParseException>()));
    });

    test('回的是網頁', () async {
      respond('<!DOCTYPE html><html></html>');
      await expectLater(fetchEps(), throwsA(isA<ParseException>()));
    });
  });

  test('狀態碼不是 200：拋 ApiException', () async {
    respond(null, statusCode: 204);
    await expectLater(fetchEps(), throwsA(isA<ApiException>()));
  });

  test('沒有代號就不發請求', () async {
    expect(await fetchEps([]), isEmpty);
    verifyZeroInteractions(dio);
  });
}
