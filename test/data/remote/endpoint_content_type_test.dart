import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/api_endpoints.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/remote/tdcc_client.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';

/// 路徑含 [broken] 的請求回 [body]，其餘回空清單
class _Adapter implements HttpClientAdapter {
  _Adapter({
    this.broken = '',
    this.body = '{"message":"error"}',
    this.contentType = 'application/json',
  });

  final String broken;
  final String body;
  final String contentType;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    '${options.uri}'.contains(broken) ? body : '[]',
    200,
    headers: {
      'content-type': [contentType],
    },
  );

  @override
  void close({bool force = false}) {}
}

Dio _dio(HttpClientAdapter adapter) =>
    Dio(BaseOptions(baseUrl: 'https://example.com'))
      ..httpClientAdapter = adapter;

bool _isEmpty(Object? result) => switch (result) {
  null => true,
  Map(:final isEmpty) || Iterable(:final isEmpty) => isEmpty,
  _ => false,
};

/// 官方把內容換成別的格式時，回空的會被當成「今天沒有資料」：畫面與更新
/// 結果都看不出來，先刪再寫的事件還會被清掉
void main() {
  final day = DateTime(2026, 9, 24);
  final twse = <String, Future<Object> Function(TwseClient)>{
    '上市估值': (c) => c.getAllStockValuation(),
    '重大訊息': (c) => c.getMaterialInformation(),
    '停券預告': (c) => c.getShortSellingSuspensions(),
    '上市除權息預告': (c) => c.getExRightPreannouncements(),
    '上市內部人轉讓': (c) => c.getInsiderTransfers(),
    '上市月營收': (c) => c.getAllMonthlyRevenue(),
    '已宣告股利': (c) => c.getDeclaredDividends(),
  };
  final tpex = <String, Future<Object> Function(TpexClient)>{
    '上櫃估值': (c) => c.getAllValuation(),
    '上櫃注意股': (c) => c.getTradingWarnings(),
    '上櫃除權息預告': (c) => c.getExRightPreannouncements(),
    '上櫃處置股': (c) => c.getDisposalInfo(),
    '櫃買指數': (c) => c.getTpexIndex(),
    '上櫃月營收': (c) => c.getAllMonthlyRevenue(),
    '上櫃內部人轉讓': (c) => c.getInsiderTransfers(),
    '融券排行': (c) => c.getShortSellRanking(),
    '股東會': (c) => c.getShareholderMeetings(),
    '產業 EPS': (c) => c.getIndustryEps(),
  };

  final calls = <String, Future<Object> Function(Dio)>{
    for (final MapEntry(:key, value: call) in twse.entries)
      key: (dio) => call(TwseClient(dio: dio)),
    for (final MapEntry(:key, value: call) in tpex.entries)
      key: (dio) => call(TpexClient(dio: dio)),
    '股權分散表': (dio) => TdccClient(dio: dio).getAllHoldingDistribution(),
  };

  for (final MapEntry(key: name, value: call) in calls.entries) {
    test('$name：內容不是清單 → 拋 ParseException', () async {
      await expectLater(call(_dio(_Adapter())), throwsA(isA<ParseException>()));
    });

    test('$name：空清單是合法的「沒有資料」', () async {
      final result = await call(_dio(_Adapter(body: '[]')));
      expect(result is Map ? result.values : result, isEmpty);
    });
  }

  // 董監持股要兩份清單：股本（算比例的分母）與持股
  for (final (name, broken, call) in [
    (
      '上市股本',
      ApiEndpoints.twseStockInfo,
      (Dio dio) => TwseClient(dio: dio).getInsiderHoldings() as Future<Object>,
    ),
    (
      '上市董監持股',
      ApiEndpoints.twseInsiderHolding,
      (Dio dio) => TwseClient(dio: dio).getInsiderHoldings(),
    ),
    (
      '上櫃股本',
      ApiEndpoints.tpexStockInfo,
      (Dio dio) => TpexClient(dio: dio).getInsiderHoldings(),
    ),
    (
      '上櫃董監持股',
      ApiEndpoints.tpexInsiderHolding,
      (Dio dio) => TpexClient(dio: dio).getInsiderHoldings(),
    ),
  ]) {
    test('$name：內容不是清單 → 拋 ParseException', () async {
      await expectLater(
        call(_dio(_Adapter(broken: broken))),
        throwsA(isA<ParseException>()),
      );
    });
  }

  // 回物件的端點
  final mapCalls = <String, Future<Object?> Function(Dio)>{
    '上市每日行情': (dio) => TwseClient(dio: dio).getAllDailyPrices(),
    '上市歷史行情': (dio) => TwseClient(dio: dio).getAllDailyPricesHistorical(day),
    '上市法人': (dio) => TwseClient(dio: dio).getAllInstitutionalData(),
    '上市外資持股': (dio) => TwseClient(dio: dio).getAllForeignShareholding(),
    '上市月價格': (dio) => TwseClient(
      dio: dio,
    ).getStockMonthlyPrices(code: '2330', year: 2026, month: 9),
    '上市融資融券': (dio) => TwseClient(dio: dio).getAllMarginTradingData(),
    '上市當沖': (dio) => TwseClient(dio: dio).getAllDayTradingData(date: day),
    '加權指數': (dio) => TwseClient(dio: dio).getMarketIndices(),
    '含息報酬指數': (dio) => TwseClient(dio: dio).getTotalReturnIndex(day),
    '上市法人金額': (dio) => TwseClient(dio: dio).getInstitutionalAmounts(),
    '上市注意股': (dio) => TwseClient(dio: dio).getTradingWarnings(),
    '上市處置股': (dio) => TwseClient(dio: dio).getDisposalInfo(),
    '上櫃歷史行情': (dio) => TpexClient(dio: dio).getAllDailyPricesHistorical(day),
    '上櫃每日行情': (dio) => TpexClient(dio: dio).getAllDailyPrices(),
    '上櫃法人': (dio) => TpexClient(dio: dio).getAllInstitutionalData(),
    '上櫃法人金額': (dio) => TpexClient(dio: dio).getInstitutionalAmounts(),
    '上櫃融資融券': (dio) => TpexClient(dio: dio).getAllMarginTradingData(),
    '上櫃當沖': (dio) => TpexClient(dio: dio).getAllDayTradingData(date: day),
  };

  for (final MapEntry(key: name, value: call) in mapCalls.entries) {
    test('$name：內容不是物件 → 拋 ParseException', () async {
      await expectLater(
        call(_dio(_Adapter(body: '[]'))),
        throwsA(isA<ParseException>()),
      );
    });

    test('$name：不是 JSON 的文字 → 拋 ParseException', () async {
      await expectLater(
        call(_dio(_Adapter(body: '系統維護中', contentType: 'text/plain'))),
        throwsA(isA<ParseException>()),
      );
    });

    // 休市日兩站實際的回法，不能當成失敗
    test('$name：官方回「沒有資料」→ 空的，不拋', () async {
      final result = await call(
        _dio(
          _Adapter(
            body: name.startsWith('上櫃')
                ? '{"date":"20260924","stat":"ok","tables":[{"title":"",'
                      '"date":"115/09/24","totalCount":"0","fields":["證券代號"],"data":[]}]}'
                : '{"stat":"很抱歉，沒有符合條件的資料!"}',
          ),
        ),
      );
      expect(_isEmpty(result), isTrue, reason: '$result');
    });
  }

  test('股權分散表：不是 JSON → 拋 ParseException', () async {
    await expectLater(
      TdccClient(
        dio: _dio(_Adapter(body: '"<html></html>"')),
      ).getAllHoldingDistribution(),
      throwsA(isA<ParseException>()),
    );
  });
}
