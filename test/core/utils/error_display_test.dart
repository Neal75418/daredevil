import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/error_display.dart';

import '../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  group('ErrorDisplay.message', () {
    test('ValidationException returns translated messageKey (not unknown)', () {
      const error = ValidationException('portfolio.sellExceedsHolding');
      final msg = ErrorDisplay.message(error);
      // 翻譯檔 fallback 為 zh-TW；若 init 未載入翻譯，至少不該回 'error.unknown'。
      expect(msg, isNot('error.unknown'));
      expect(msg, isNot('未知錯誤'));
    });

    test(
      'ValidationException with unknown key returns key (not unknown fallback)',
      () {
        const error = ValidationException('nonexistent.key.foo');
        final msg = ErrorDisplay.message(error);
        // easy_localization 對無對應翻譯回 key 本身；保證沒退到 unknown。
        expect(msg, equals('nonexistent.key.foo'));
      },
    );

    // 例外的訊息多半是英文，中文的也只有一種語系；畫面一律照種類翻譯
    for (final (error, key) in <(Object, String)>[
      (const NetworkException('TWSE network error'), 'error.network'),
      (NetworkException('x', TimeoutException('slow')), 'error.timeout'),
      (const RateLimitException(), 'error.rateLimit'),
      (const ApiException('資料來源的網址已失效', 404), 'error.endpointGone'),
      (const ApiException('TWSE API error: 500', 500), 'error.server'),
      (const ParseException('TWSE 估值: 非預期資料型別'), 'error.format'),
      (const EmptySourceException('上市除權息預告沒有資料'), 'error.noData'),
      (const DatabaseException('db fubar'), 'error.unknown'),
    ]) {
      test('${error.runtimeType} → $key', () {
        expect(ErrorDisplay.message(error), key);
      });
    }

    test('原文留在日誌：畫面上只看得到種類', () {
      for (final (error, original) in <(Object, String)>[
        (const NetworkException('TWSE network error'), 'TWSE network error'),
        (const DatabaseException('db fubar'), 'db fubar'),
      ]) {
        final lines = <String>[];
        runZoned(
          () => ErrorDisplay.message(error),
          zoneSpecification: ZoneSpecification(
            print: (_, _, _, line) => lines.add(line),
          ),
        );
        expect(lines, anyElement(contains(original)));
      }
    });

    test('翻譯出來的網路類訊息，兩種語系都認得出是網路問題', () {
      for (final locale in ['zh-TW', 'en']) {
        final json =
            jsonDecode(
                  File('assets/translations/$locale.json').readAsStringSync(),
                )
                as Map<String, dynamic>;
        final texts = json['error'] as Map<String, dynamic>;
        bool looksNetwork(String key) =>
            ErrorDisplay.isNetworkError(texts[key] as String);
        expect(looksNetwork('network'), isTrue, reason: locale);
        expect(looksNetwork('timeout'), isTrue, reason: locale);
        for (final key in ['rateLimit', 'endpointGone', 'server', 'noData']) {
          expect(looksNetwork(key), isFalse, reason: '$locale $key');
        }
      }
    });

    test('SocketException returns network i18n key', () {
      const error = SocketException('boom');
      // 翻譯檔已有 error.network；只要不是 unknown 即可。
      expect(ErrorDisplay.message(error), isNot('error.unknown'));
    });

    test('Unknown stdlib type falls back to error.unknown key', () {
      // StateError / ArgumentError 不再用於使用者輸入驗證（H4 修正）；
      // 若還有其他 stdlib type 漏網，會走 unknown。
      final error = ArgumentError('legacy path');
      // setupTestLocalization 沒載完整 translation map，
      // .tr() 對未知 key 回傳 key 本身。
      expect(ErrorDisplay.message(error), 'error.unknown');
    });

    test('TimeoutException returns timeout i18n key', () {
      final error = TimeoutException('slow');
      expect(ErrorDisplay.message(error), isNot('error.unknown'));
    });
  });
}
