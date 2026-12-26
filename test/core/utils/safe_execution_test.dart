import 'dart:async';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/safe_execution.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('awaitPairSettled / safeAwaitPair(2026-07-30 async 衛生)', () {
    test('雙來源同時 NetworkException:rethrow 一個、零 unhandled async error', () async {
      final unhandled = <Object>[];
      await runZonedGuarded(() async {
        Future<List<int>> failing() async {
          throw const NetworkException('斷網', null);
        }

        // zone 內不可用 expectLater:斷言失敗的 error 無法跨 zone 邊界,
        // 會卡滿 30s timeout 而非乾淨失敗(同 warning_repository_test 教訓)
        Object? thrown;
        try {
          await safeAwaitPair(
            failing(),
            failing(),
            firstDefault: const <int>[],
            secondDefault: const <int>[],
            tag: 'T',
            firstDescription: 'a 失敗',
            secondDescription: 'b 失敗',
          );
        } catch (e) {
          thrown = e;
        }
        expect(thrown, isA<NetworkException>());
        // 讓可能的無主 rejection 有機會浮出
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
      }, (e, st) => unhandled.add(e));
      expect(
        unhandled,
        isEmpty,
        reason:
            '舊寫法(先啟動再逐一 await)在第一個 rethrow 後,第二個 '
            'future 的 rejection 無人監聽 → zone 層 unhandled;pair helper '
            '必須同時掛好兩邊 listener',
      );
    });

    test('RateLimitException 優先 rethrow(即使另一邊是 generic 失敗)', () async {
      Future<int> rateLimited() async =>
          throw const RateLimitException('429', null);
      Future<int> generic() async => throw StateError('boom');
      await expectLater(
        safeAwaitPair(
          generic(),
          rateLimited(),
          firstDefault: -1,
          secondDefault: -1,
          tag: 'T',
          firstDescription: 'a',
          secondDescription: 'b',
        ),
        throwsA(isA<RateLimitException>()),
      );
    });

    test('generic 失敗各自 fallback,另一邊成功值保留', () async {
      Future<int> ok() async => 42;
      Future<int> generic() async => throw StateError('boom');
      final (a, b, :firstError) = await safeAwaitPair(
        ok(),
        generic(),
        firstDefault: -1,
        secondDefault: -1,
        tag: 'T',
        firstDescription: 'a',
        secondDescription: 'b',
      );
      expect(a, 42);
      expect(b, -1);
      expect(firstError, isA<StateError>(), reason: '呼叫端要能回報');
    });

    test('兩邊都失敗：帶回第一個錯誤', () async {
      Future<int> fail(String m) async => throw FormatException(m);
      final (_, _, :firstError) = await safeAwaitPair(
        fail('a'),
        fail('b'),
        firstDefault: -1,
        secondDefault: -1,
        tag: 'T',
        firstDescription: 'a',
        secondDescription: 'b',
      );
      expect((firstError! as FormatException).message, 'a');
    });

    test('兩邊皆成功直接回傳', () async {
      final (a, b, :firstError) = await safeAwaitPair(
        Future.value(1),
        Future.value('x'),
        firstDefault: 0,
        secondDefault: '',
        tag: 'T',
        firstDescription: 'a',
        secondDescription: 'b',
      );
      expect((a, b), (1, 'x'));
      expect(firstError, isNull);
    });

    test('awaitPairSettled 提供 per-source 錯誤(呼叫端要旗標的場景)', () async {
      Future<int> ok() async => 7;
      Future<int> generic() async => throw StateError('boom');
      final (r1, r2) = await awaitPairSettled(ok(), generic());
      expect(r1.value, 7);
      expect(r1.error, isNull);
      expect(r2.error, isA<StateError>());
    });
  });
}
