// 公開資訊觀測站 t163sb05：過去某一季的全市場資產負債彙總表（只取權益總計）
//
// fixture 是上市 2025 年第一季的真實頁面，三種表頭各留兩家；另一份是查還沒
// 公布的季拿到的完整回應。
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/remote/mops_client.dart';

class MockDio extends Mock implements Dio {}

void main() {
  final page = File(
    'test/fixtures/mops_t163sb05_balance_summary.html',
  ).readAsStringSync();
  final noData = File(
    'test/fixtures/mops_t163sb05_no_data.html',
  ).readAsStringSync();
  final waf = File(
    'test/fixtures/mops_waf_security_page.html',
  ).readAsBytesSync();

  Map<String, double> parse(
    String html, {
    int quarter = 1,
    MopsMarket market = MopsMarket.sii,
  }) => MopsClient.parseTotalEquity(
    utf8.encode(html),
    quarter: quarter,
    market: market,
  );

  /// 換掉頁面上的一段文字；頁面沒有那段文字就讓測試失敗
  String edited(String from, String to) {
    expect(page, contains(from));
    return page.replaceFirst(from, to);
  }

  final rejected = throwsA(isA<ApiException>());

  test('三種表頭（總額、總計、兩者混用）都取權益總計，仟元換成元', () {
    expect(parse(page), {
      '2801': 225976725000,
      '2812': 93585219000,
      '2855': 41880051000,
      '6005': 52892275000,
      '1409': 53131346000,
      '1718': 93668660000,
    });
  });

  test('表格後面的說明列不當成公司', () {
    const notes = '<table><tr><td>註：依證券交易法第36條</td></tr></table>';
    expect(parse(edited('</body>', '$notes</body>')), hasLength(6));
  });

  test('還沒公布的季：回空的', () {
    expect(parse(noData), isEmpty);
  });

  test('WAF 安全頁：拋例外並寫明是被擋', () {
    expect(
      () =>
          MopsClient.parseTotalEquity(waf, quarter: 1, market: MopsMarket.sii),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          contains('WAF'),
        ),
      ),
    );
  });

  group('頁面不對就整批不收', () {
    test('季別跟請求不同', () {
      expect(() => parse(page, quarter: 2), rejected);
    });

    test('市場跟請求不同', () {
      expect(() => parse(page, market: MopsMarket.otc), rejected);
    });

    test('有一家的資產不等於負債加權益（欄位錯位）', () {
      expect(() => parse(edited('3,481,563,454', '3,481,563,554')), rejected);
    });

    test('其中一張表找不到權益總計欄', () {
      expect(() => parse(edited('權益總計', '權益小計')), rejected);
    });

    test('標題對、但沒有任何公司', () {
      expect(() => parse('<html><body>上市公司第一季資料</body></html>'), rejected);
    });

    test('換成別的網頁', () {
      expect(() => parse('<html><body>moved</body></html>'), rejected);
    });
  });

  test('以表單送出民國年、兩位數的季、市場別', () async {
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
        data: utf8.encode(page),
      ),
    );
    final equity = await MopsClient(
      dio: dio,
    ).getTotalEquity(year: 2025, quarter: 1, market: MopsMarket.sii);
    expect(equity, hasLength(6));

    final captured = verify(
      () => dio.post<List<int>>(
        captureAny(),
        data: captureAny(named: 'data'),
        options: any(named: 'options'),
      ),
    ).captured;
    expect(captured[0], '/mops/web/ajax_t163sb05');
    expect(captured[1], containsPair('TYPEK', 'sii'));
    expect(captured[1], containsPair('year', '114'));
    expect(captured[1], containsPair('season', '01'));
  });
}
