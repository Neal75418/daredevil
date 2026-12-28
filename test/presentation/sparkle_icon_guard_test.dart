import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// ✦ 是 AI 產品慣用的圖示。App 的訊號都由固定規則算出，用它會讓人以為是 AI 產生的。
void main() {
  test('lib 不用 ✦（auto_awesome）圖示', () {
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();

    // 下限：路徑寫錯時會掃到 0 個、無聲通過
    expect(files.length, greaterThan(300));
    expect([
      for (final f in files)
        if (f.readAsStringSync().contains('auto_awesome')) f.path,
    ], isEmpty);
  });
}
