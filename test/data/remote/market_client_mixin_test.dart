import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/remote/market_client_mixin.dart';

void main() {
  group('MarketClientMixin', () {
    group('decodeResponseData', () {
      test('returns Map when data is already a Map', () {
        final data = {'stat': 'OK', 'data': []};
        final result = MarketClientMixin.decodeResponseData(
          data,
          'TEST',
          'test',
        );

        expect(result, isNotNull);
        expect(result!['stat'], 'OK');
      });

      test('decodes JSON string to Map', () {
        const jsonStr = '{"stat": "OK", "data": []}';
        final result = MarketClientMixin.decodeResponseData(
          jsonStr,
          'TEST',
          'test',
        );

        expect(result, isNotNull);
        expect(result!['stat'], 'OK');
      });

      test('returns null for invalid JSON string', () {
        const invalidJson = 'not valid json{';
        final result = MarketClientMixin.decodeResponseData(
          invalidJson,
          'TEST',
          'test',
        );

        expect(result, isNull);
      });

      test('returns null for null data', () {
        final result = MarketClientMixin.decodeResponseData(
          null,
          'TEST',
          'test',
        );

        expect(result, isNull);
      });

      test('returns null for non-Map data (List)', () {
        final result = MarketClientMixin.decodeResponseData(
          [1, 2, 3],
          'TEST',
          'test',
        );

        expect(result, isNull);
      });

      test('returns null for non-Map data (number)', () {
        final result = MarketClientMixin.decodeResponseData(42, 'TEST', 'test');

        expect(result, isNull);
      });
    });

    group('requireMap', () {
      test('物件、物件的 JSON 字串 → 原樣回傳', () {
        expect(MarketClientMixin.requireMap({'stat': 'OK'}, 'T', '測試'), {
          'stat': 'OK',
        });
        expect(MarketClientMixin.requireMap('{"stat":"OK"}', 'T', '測試'), {
          'stat': 'OK',
        });
      });

      for (final (name, data) in <(String, Object?)>[
        ('空的', null),
        ('空字串', ''),
        ('清單', [1]),
        ('被切斷的 JSON', '{"stat":"OK","data":[['),
        ('沒有 doctype 的 HTML 片段', '<p>系統維護中</p>'),
      ]) {
        test('$name → 拋 ParseException', () {
          expect(
            () => MarketClientMixin.requireMap(data, 'T', '測試'),
            throwsA(isA<ParseException>()),
          );
        });
      }

      test('HTML 頁面仍是限流，不變成 ParseException', () {
        expect(
          () => MarketClientMixin.requireMap('<!DOCTYPE html>', 'T', '測試'),
          throwsA(isA<RateLimitException>()),
        );
      });
    });

    group('executeRequest', () {
      test('returns result on success', () async {
        final result = await MarketClientMixin.executeRequest(
          'TEST',
          'test',
          () async => 42,
        );

        expect(result, 42);
      });

      test('throws NetworkException for non-retryable DioException', () async {
        await expectLater(
          () => MarketClientMixin.executeRequest(
            'TEST',
            'test',
            () async => throw DioException(
              type: DioExceptionType.badCertificate,
              requestOptions: RequestOptions(path: '/test'),
            ),
          ),
          throwsA(isA<NetworkException>()),
        );
      });

      test('throws NetworkException for cancel (non-retryable path)', () async {
        // cancel 屬不可重試型別 → 立即包成 NetworkException 拋出
        await expectLater(
          () => MarketClientMixin.executeRequest(
            'TEST',
            'test',
            () async => throw DioException(
              type: DioExceptionType.cancel,
              requestOptions: RequestOptions(path: '/test'),
            ),
          ),
          throwsA(isA<NetworkException>()),
        );
      });

      test('receiveTimeout 不重試、拋 receive timeout 訊息（2026-07-23 稽核：'
          '原 connectionTimeout 分支不可達已移除）', () async {
        await expectLater(
          () => MarketClientMixin.executeRequest(
            'TEST',
            'test',
            () async => throw DioException(
              type: DioExceptionType.receiveTimeout,
              requestOptions: RequestOptions(path: '/test'),
            ),
          ),
          throwsA(
            isA<NetworkException>().having(
              (e) => e.message,
              'message',
              contains('receive timeout'),
            ),
          ),
        );
      });

      test('rethrows AppException without wrapping', () async {
        await expectLater(
          () => MarketClientMixin.executeRequest(
            'TEST',
            'test',
            () async => throw const ApiException('test error', 400),
          ),
          throwsA(isA<ApiException>()),
        );
      });

      test('rethrows non-Dio exceptions', () async {
        await expectLater(
          () => MarketClientMixin.executeRequest(
            'TEST',
            'test',
            () async => throw const FormatException('bad format'),
          ),
          throwsA(isA<FormatException>()),
        );
      });

      test('retries on 500 error then succeeds', () async {
        var callCount = 0;

        final result = await MarketClientMixin.executeRequest(
          'TEST',
          'test',
          () async {
            callCount++;
            if (callCount == 1) {
              throw DioException(
                type: DioExceptionType.badResponse,
                requestOptions: RequestOptions(path: '/test'),
                response: Response(
                  statusCode: 500,
                  requestOptions: RequestOptions(path: '/test'),
                ),
              );
            }
            return 'success';
          },
        );

        expect(result, 'success');
        expect(callCount, 2);
      });

      test('throws after max retries on retryable error', () async {
        var callCount = 0;

        await expectLater(() async {
          await MarketClientMixin.executeRequest('TEST', 'test', () async {
            callCount++;
            throw DioException(
              type: DioExceptionType.badResponse,
              requestOptions: RequestOptions(path: '/test'),
              response: Response(
                statusCode: 503,
                requestOptions: RequestOptions(path: '/test'),
              ),
            );
          });
        }, throwsA(isA<NetworkException>()));

        // 1 initial + 2 retries = 3 calls
        expect(callCount, 3);
      });

      test('does not retry on 400 error', () async {
        var callCount = 0;

        await expectLater(() async {
          await MarketClientMixin.executeRequest('TEST', 'test', () async {
            callCount++;
            throw DioException(
              type: DioExceptionType.badResponse,
              requestOptions: RequestOptions(path: '/test'),
              response: Response(
                statusCode: 400,
                requestOptions: RequestOptions(path: '/test'),
              ),
            );
          });
        }, throwsA(isA<NetworkException>()));

        expect(callCount, 1);
      });
    });

    group('createDio', () {
      test('creates Dio with correct base URL', () {
        final dio = MarketClientMixin.createDio('https://example.com');

        expect(dio.options.baseUrl, 'https://example.com');
      });

      test('sets JSON response type', () {
        final dio = MarketClientMixin.createDio('https://example.com');

        expect(dio.options.responseType, ResponseType.json);
      });

      test('sets Accept header', () {
        final dio = MarketClientMixin.createDio('https://example.com');

        expect(dio.options.headers['Accept'], 'application/json');
      });
    });
  });
}
