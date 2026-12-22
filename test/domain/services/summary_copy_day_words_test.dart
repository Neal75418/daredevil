// 規則摘要的字串不能寫「今日／today」
//
// 摘要是分析日（DB 最新價格日）的資料：盤中打開個股頁時是前一交易日的，卡片
// 會標出那天的日期。字串寫「今日觸及漲停板」「today」就會跟卡片上的日期打架；
// 指那一天一律寫「當日／on the day」。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  /// [node] 底下所有字串，key 用 `.` 接起來
  Iterable<MapEntry<String, String>> leaves(Object? node, String path) sync* {
    if (node is String) {
      yield MapEntry(path, node);
    } else if (node is Map<String, dynamic>) {
      for (final e in node.entries) {
        yield* leaves(e.value, path.isEmpty ? e.key : '$path.${e.key}');
      }
    }
  }

  Map<String, String> summaryCopy(String locale) {
    final all =
        json.decode(File('assets/translations/$locale.json').readAsStringSync())
            as Map<String, dynamic>;
    return Map.fromEntries(leaves(all['summary'], 'summary'));
  }

  const todayWords = <String, List<String>>{
    'zh-TW': ['今日', '今天', '本日'],
    'en': ['today'],
  };

  for (final entry in todayWords.entries) {
    test('🚨 ${entry.key}：摘要字串不寫「${entry.value.join('／')}」', () {
      final copy = summaryCopy(entry.key);
      expect(copy.length, greaterThan(100), reason: '沒讀到摘要字串區');

      final hits = [
        for (final c in copy.entries)
          if (entry.value.any((w) => c.value.toLowerCase().contains(w)))
            '${c.key}: ${c.value}',
      ];

      expect(hits, isEmpty, reason: '卡片可能是前一交易日的資料，指那一天要寫「當日／on the day」');
    });
  }
}
