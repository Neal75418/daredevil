import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';

void main() {
  group('isMissingEndpoint', () {
    const missing = ApiException('資料來源的網址已失效', 404);

    test('網址不存在，直接拋或被 repository 包過都認得', () {
      expect(isMissingEndpoint(missing), isTrue);
      expect(
        isMissingEndpoint(const DatabaseException('Failed to sync', missing)),
        isTrue,
      );
    });

    for (final error in <Object>[
      const ApiException('回應不可信', 200),
      const DatabaseException('寫入失敗', ApiException('伺服器錯誤', 500)),
      const DatabaseException('寫入失敗'),
      const NetworkException('連不上', '404'),
      const RateLimitException(),
      StateError('boom'),
    ]) {
      test('其他失敗不算：$error', () {
        expect(isMissingEndpoint(error), isFalse);
      });
    }
  });
}
