// 上櫃 ETF 外資持股（公開資訊觀測站舊站 t13sa150_otc）的解析
//
// fixture 是 2026-12-22 的真實頁面剪到剩 3 檔（Big5 名稱用 latin-1 讀會是亂碼，
// 但要用的欄位都是 ASCII）；另一份是查休市日拿到的完整回應。
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/remote/mops_client.dart';

class MockDio extends Mock implements Dio {}

void main() {
  final page = File(
    'test/fixtures/mops_t13sa150_otc_etf.html',
  ).readAsBytesSync();
  final noData = File(
    'test/fixtures/mops_t13sa150_otc_no_data.html',
  ).readAsBytesSync();
  final waf = File(
    'test/fixtures/mops_waf_security_page.html',
  ).readAsBytesSync();
  final date = DateTime(2026, 12, 22);

  /// 把真實頁面的一段 ASCII 換掉（沒換到就讓測試失敗）
  List<int> edited(String from, String to) {
    final text = latin1.decode(page);
    expect(text, contains(from));
    return latin1.encode(text.replaceAll(from, to));
  }

  test('真實頁面：代號、日期與四個數值', () {
    final rows = MopsClient.parseOtcEtfForeignShareholding(page, date: date);
    expect([for (final r in rows) r.symbol], ['00411A', '006201', '00679B']);
    final r = rows.first;
    expect(r.date, date);
    expect(r.sharesIssued, 477576000);
    expect(r.foreignRemainingShares, 470770019);
    expect(r.foreignSharesRatio, 1.42);
    expect(r.foreignUpperLimitRatio, 100);
  });

  test('「查無所需資料」（休市或還沒公布）回空清單', () {
    expect(
      MopsClient.parseOtcEtfForeignShareholding(noData, date: date),
      isEmpty,
    );
  });

  test('WAF 安全頁：拋例外並寫明是被擋，跟關站分得出來', () {
    expect(
      () => MopsClient.parseOtcEtfForeignShareholding(waf, date: date),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          contains('WAF'),
        ),
      ),
    );
  });

  test('頁首日期不是請求的那天：拋例外', () {
    expect(
      () => MopsClient.parseOtcEtfForeignShareholding(
        page,
        date: DateTime(2026, 12, 21),
      ),
      throwsA(isA<ApiException>()),
    );
  });

  test('沒有頁首日期：拋例外', () {
    // 每列最後一欄也是民國日期，不能拿來當頁面日期
    expect(
      () => MopsClient.parseOtcEtfForeignShareholding(
        edited('115/12/22', ''),
        date: DateTime(2026, 8, 26),
      ),
      throwsA(isA<ApiException>()),
    );
  });

  test('持有 ÷ 發行跟持股比率對不上：整批不收', () {
    // 把一檔的「尚可投資比率」與「持股比率」對調，等於欄位順序變了
    expect(
      () => MopsClient.parseOtcEtfForeignShareholding(
        edited('>1.42&nbsp;', '>98.57&nbsp;'),
        date: date,
      ),
      throwsA(isA<ApiException>()),
    );
  });

  test('有頁首但一列都解析不出來：拋例外，不當成沒資料', () {
    expect(
      () => MopsClient.parseOtcEtfForeignShareholding(
        edited('</td>', '</td><td></td>'),
        date: date,
      ),
      throwsA(isA<ApiException>()),
    );
  });

  test('關站後回一般網頁：拋例外，但不當成程式錯誤回報', () async {
    // 非 AppException 會被 executeRequest 記成 error 並送 Sentry
    final captured = <Object>[];
    AppLogger.setSentryDelegates(
      capture: (error, _, _, _) => captured.add(error),
    );
    addTearDown(AppLogger.setSentryDelegates);
    final dio = MockDio();
    when(
      () => dio.post<List<int>>(
        any(),
        data: any(named: 'data'),
        options: any(named: 'options'),
      ),
    ).thenAnswer(
      (_) async => Response(
        requestOptions: RequestOptions(),
        statusCode: 200,
        data: latin1.encode('<html><body>moved</body></html>'),
      ),
    );
    await expectLater(
      MopsClient(dio: dio).getOtcEtfForeignShareholding(date: date),
      throwsA(isA<ApiException>()),
    );
    expect(captured, isEmpty);
  });

  test('以表單送出西元年月日，只要 ETF', () async {
    final dio = MockDio();
    when(
      () => dio.post<List<int>>(
        any(),
        data: any(named: 'data'),
        options: any(named: 'options'),
      ),
    ).thenAnswer(
      (_) async => Response(
        requestOptions: RequestOptions(),
        statusCode: 200,
        data: page,
      ),
    );
    final rows = await MopsClient(
      dio: dio,
    ).getOtcEtfForeignShareholding(date: DateTime(2026, 12, 22));
    expect(rows, hasLength(3));
    final captured = verify(
      () => dio.post<List<int>>(
        any(),
        data: captureAny(named: 'data'),
        options: captureAny(named: 'options'),
      ),
    ).captured;
    expect(captured[0], {
      'years': '2026',
      'months': '12',
      'days': '22',
      'bcode': 'ETF',
      'step': '2',
    });
    expect(
      (captured[1] as Options).contentType,
      Headers.formUrlEncodedContentType,
    );
  });
}
