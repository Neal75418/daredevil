import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// easy_localization 的位置參數是 `{}`(依序代入 `args`)、具名參數是
/// `{name}`(代入 `namedArgs`);`{0}` 這種數字佔位兩邊都不認,畫面會直接
/// 露出「{0}」。
void main() {
  for (final locale in ['zh-TW', 'en']) {
    test('$locale.json 不用數字佔位', () {
      final bad = <String>[];
      void walk(String path, dynamic node) {
        if (node is Map<String, dynamic>) {
          node.forEach((k, v) => walk(path.isEmpty ? k : '$path.$k', v));
        } else if (node is String && RegExp(r'\{\d+\}').hasMatch(node)) {
          bad.add('$path: $node');
        }
      }

      walk(
        '',
        json.decode(
          File('assets/translations/$locale.json').readAsStringSync(),
        ),
      );
      expect(bad, isEmpty, reason: '數字佔位不會被代入,改用 {}');
    });
  }
}
