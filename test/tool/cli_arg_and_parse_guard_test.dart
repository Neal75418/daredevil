// 日期解析的守門(2026-08-29 tool 稽核 #17)
//
// **錯得看起來像成功**:2033 年後的秒級時戳「解析成功」但解成 1970。
import 'package:flutter_test/flutter_test.dart';

import '../../tool/check_db_range.dart';

void main() {
  group('日期解析的 2033 時間炸彈(稽核 #17)', () {
    test('🚨 2033 年後的秒級時戳不得被當成毫秒', () {
      // 2035-01-01 的秒級時戳 = 2051222400 > 舊門檻 2000000000,
      // 舊碼會解成 1970-01-24 且**解析成功**——「無法解析」的分支不會
      // 觸發,錯的日期直接餵進兩年充足性判定。
      final d = parseFlexibleDateForTesting('2051222400');
      expect(d, isNotNull);
      expect(d!.year, 2035);
    });

    test('現在的秒級與毫秒級都解得對', () {
      expect(parseFlexibleDateForTesting('1772323200')?.year, 2026);
      expect(parseFlexibleDateForTesting('1772323200000')?.year, 2026);
    });

    test('ISO 字串照舊', () {
      expect(parseFlexibleDateForTesting('2026-08-29')?.month, 8);
    });

    test('🚨 離譜值回 null,不得給出錯的日期', () {
      // 寧可讓上游印「無法解析」,也不要一個看起來像日期的錯答案
      expect(parseFlexibleDateForTesting('1'), isNull);
      expect(parseFlexibleDateForTesting('999999999999999'), isNull);
    });
  });
}
