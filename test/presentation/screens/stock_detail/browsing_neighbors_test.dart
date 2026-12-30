// 個股頁底部導航列的上一檔／下一檔：由來源清單的順序推導
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/screens/stock_detail/browsing_neighbors.dart';

void main() {
  group('browsingNeighbors', () {
    const list = ['2330', '3231', '8046'];

    test('中間：前後皆有', () {
      final n = browsingNeighbors(list, '3231');
      expect(n, isNotNull);
      expect(n!.prev, '2330');
      expect(n.next, '8046');
      expect(n.position, 2);
      expect(n.total, 3);
    });

    test('首檔：無上一檔', () {
      final n = browsingNeighbors(list, '2330')!;
      expect(n.prev, isNull);
      expect(n.next, '3231');
      expect(n.position, 1);
    });

    test('尾檔：無下一檔', () {
      final n = browsingNeighbors(list, '8046')!;
      expect(n.prev, '3231');
      expect(n.next, isNull);
      expect(n.position, 3);
    });

    test('不在清單、沒有清單 → null（不顯示導航列）', () {
      expect(browsingNeighbors(list, '9999'), isNull);
      expect(browsingNeighbors(const [], '2330'), isNull);
    });

    test('單檔清單 → null（無可導航對象）', () {
      expect(browsingNeighbors(const ['2330'], '2330'), isNull);
    });
  });
}
