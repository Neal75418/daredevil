import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/share_allocation.dart';

void main() {
  group('allocateShares', () {
    test('同餘數時較早的優先，用整數算（浮點會算成 [1, 27, 72]）', () {
      expect(allocateShares([1, 19, 50], 100), [2, 27, 71]);
    });

    test('平均分不完時前面的多 1', () {
      expect(allocateShares([3, 3, 3], 10), [4, 3, 3]);
    });

    test('24 批各 5 股縮成 12 股：前 12 批各 1、後 12 批 0', () {
      expect(allocateShares(List.filled(24, 5), 12), [
        ...List.filled(12, 1),
        ...List.filled(12, 0),
      ]);
    });

    test('小數股權重：加總等於 total', () {
      expect(allocateShares([10.1, 10.2], 41), [20, 21]);
    });

    test('餘數不同時餘數大的補（不靠索引）', () {
      expect(allocateShares([2, 3, 5], 7), [1, 2, 4]);
    });

    test('整數與小數股混合時走小數的算法（不把 0.5 四捨五入成 1）', () {
      expect(allocateShares([1000, 0.5], 2001), [2000, 1]);
    });

    test('兩份（買進的部分、股票股利的部分）', () {
      expect(allocateShares([1000, 100], 550), [500, 50]);
    });
  });
}
