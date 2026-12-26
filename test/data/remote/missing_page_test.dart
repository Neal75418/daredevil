import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/remote/market_client_mixin.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';

const _html = '<!DOCTYPE html><html><head><title>404</title></head></html>';

/// 路徑含 [missing] 任一字串的請求轉到 [target]、回 [body]；其餘回空清單。
/// 走真的 Dio，只換掉連線
class _RedirectAdapter implements HttpClientAdapter {
  _RedirectAdapter({
    this.target,
    this.missing = const [''],
    this.body = _html,
    this.contentType = 'text/html',
  });

  /// null＝不轉址，直接在原網址回 [body]
  final String? target;
  final List<String> missing;
  final String body;
  final String contentType;
  final paths = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.add(options.uri.path);
    if (!missing.any(options.uri.path.contains)) {
      return ResponseBody.fromString(
        '[]',
        200,
        headers: {
          'content-type': ['application/json'],
        },
      );
    }
    return ResponseBody.fromString(
        body,
        200,
        headers: {
          'content-type': [contentType],
        },
      )
      ..redirects = [
        if (target != null) RedirectRecord(302, 'GET', Uri.parse(target!)),
      ];
  }

  @override
  void close({bool force = false}) {}
}

Dio _dio(HttpClientAdapter adapter) =>
    MarketClientMixin.createDio('https://www.twse.com.tw')
      ..httpClientAdapter = adapter;

/// 同 client 的用法：抓、解成 Map
Future<Map<String, dynamic>?> _getMap(Dio dio, String url) =>
    MarketClientMixin.executeRequest('T', '測試', () async {
      final response = await dio.get<Object?>(url);
      return MarketClientMixin.decodeResponseData(response.data, 'T', '測試');
    });

final _missing = throwsA(
  isA<ApiException>().having((e) => e.statusCode, 'statusCode', 404),
);

/// 證交所、櫃買的網址改名或下架時不回 404，而是轉到一個 200 的一般網頁。
/// 當成限流會中止整輪更新，當成「不是清單」會默默變成沒有資料
void main() {
  group('轉到「找不到網頁」：那個來源失敗', () {
    for (final (from, to) in [
      (
        'https://www.twse.com.tw/rwd/zh/fund/T86',
        'https://www.twse.com.tw/page-not-found.html',
      ),
      (
        'https://openapi.twse.com.tw/v1/exchangeReport/BWIBBU_ALL',
        'https://openapi.twse.com.tw/404.html',
      ),
      (
        'https://www.tpex.org.tw/www/zh-tw/insti/dailyTrade',
        'https://www.tpex.org.tw/errors',
      ),
      (
        'https://www.tpex.org.tw/openapi/v1/tpex_index',
        'https://www.tpex.org.tw/zh-tw/index.html',
      ),
    ]) {
      test(to, () async {
        final adapter = _RedirectAdapter(target: to);
        await expectLater(_getMap(_dio(adapter), from), _missing);
        expect(adapter.paths, hasLength(1), reason: '網址不在了，重試沒有意義');
      });
    }

    test('例外寫出是哪個網址、轉到哪裡', () async {
      final adapter = _RedirectAdapter(
        target: 'https://www.twse.com.tw/page-not-found.html',
      );
      await expectLater(
        _getMap(_dio(adapter), 'https://www.twse.com.tw/rwd/zh/fund/T86'),
        throwsA(
          isA<ApiException>().having(
            (e) => '$e',
            'toString',
            allOf(contains('/rwd/zh/fund/T86'), contains('/page-not-found')),
          ),
        ),
      );
    });

    test('真的連線：連轉兩次、第二次是相對路徑', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) {
        final response = request.response;
        switch (request.uri.path) {
          case '/openapi/v1/gone':
            response.statusCode = 302;
            response.headers.set('location', 'http://www.tpex.org.tw/');
          case '/':
            response.statusCode = 302;
            response.headers.set('location', 'zh-tw/index.html');
          default:
            response.headers.contentType = ContentType.html;
            response.write(_html);
        }
        response.close();
      });
      final dio = _dio(
        IOHttpClientAdapter(
          createHttpClient: () => HttpClient()
            ..connectionFactory = (_, _, _) =>
                Socket.startConnect(InternetAddress.loopbackIPv4, server.port),
        ),
      );
      addTearDown(() => dio.close(force: true));

      await expectLater(
        _getMap(dio, 'http://www.tpex.org.tw/openapi/v1/gone'),
        _missing,
      );
    });
  });

  group('分不出是不是下架的：照舊當限流', () {
    Future<Object?> run({String? target}) => _getMap(
      _dio(_RedirectAdapter(target: target)),
      'https://www.twse.com.tw/rwd/zh/fund/T86',
    );

    test('原網址直接回網頁', () {
      expect(run(), throwsA(isA<RateLimitException>()));
    });

    test('轉到別的網頁', () {
      expect(
        run(target: 'https://www.twse.com.tw/zh/index.html'),
        throwsA(isA<RateLimitException>()),
      );
    });

    test('路徑一樣、但是別的主機', () {
      expect(
        run(target: 'https://www.twse.com.tw/errors'),
        throwsA(isA<RateLimitException>()),
      );
    });
  });

  test('轉到別的網址而內容是資料：照收', () async {
    final adapter = _RedirectAdapter(
      target: 'https://www.twse.com.tw/rwd/zh/fund/T86v2',
      body: '{"stat":"OK"}',
      contentType: 'application/json',
    );
    expect(
      await _getMap(_dio(adapter), 'https://www.twse.com.tw/rwd/zh/fund/T86'),
      {'stat': 'OK'},
    );
  });

  group('清單型端點不可以回空清單', () {
    const twseGone = 'https://openapi.twse.com.tw/404.html';
    const tpexGone = 'https://www.tpex.org.tw/zh-tw/index.html';
    TwseClient twse(HttpClientAdapter a) => TwseClient(dio: _dio(a));
    TpexClient tpex(HttpClientAdapter a) => TpexClient(dio: _dio(a));

    test('上市估值、重大訊息、停券預告', () async {
      final client = twse(_RedirectAdapter(target: twseGone));
      await expectLater(client.getAllStockValuation(), _missing);
      await expectLater(client.getMaterialInformation(), _missing);
      await expectLater(client.getShortSellingSuspensions(), _missing);
    });

    test('上櫃處置股', () async {
      final client = tpex(_RedirectAdapter(target: tpexGone));
      await expectLater(client.getDisposalInfo(), _missing);
    });

    test('六業別：一個業別下架，其餘照抓；全部下架才失敗', () async {
      final one = _RedirectAdapter(
        target: twseGone,
        missing: ['t187ap06_L_ci'],
      );
      final (:rows, :error) = await twse(one).getQuarterlyReports();
      expect(rows, isEmpty);
      expect('$error', contains('t187ap06_L_ci'), reason: '說得出哪個網址');
      expect(one.paths, hasLength(6));

      await expectLater(
        twse(_RedirectAdapter(target: twseGone)).getQuarterlyReports(),
        _missing,
      );
    });
  });
}
