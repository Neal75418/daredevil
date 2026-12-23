// 規則摘要的字串不能寫「今日／today」「目前／currently」
//
// 摘要是分析日（DB 最新價格日）的資料：盤中打開個股頁時是前一交易日的，卡片
// 會標出那天的日期。字串寫「今日觸及漲停板」「目前呈現上升趨勢」就會跟卡片上
// 的日期打架；指那一天一律寫「當日／on the day」。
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

  // en 用字邊界：now 不能誤中 know、snow
  final nowWords = <String, RegExp>{
    'zh-TW': RegExp('今日|今天|本日|目前|現在'),
    'en': RegExp(r'\b(today|currently|now)\b', caseSensitive: false),
  };

  for (final entry in nowWords.entries) {
    test('🚨 ${entry.key}：摘要字串不寫指「現在」的字（${entry.value.pattern}）', () {
      final copy = summaryCopy(entry.key);
      expect(copy.length, greaterThan(100), reason: '沒讀到摘要字串區');

      final hits = [
        for (final c in copy.entries)
          if (entry.value.hasMatch(c.value)) '${c.key}: ${c.value}',
      ];

      expect(hits, isEmpty, reason: '卡片可能是前一交易日的資料，指那一天要寫「當日／on the day」');
    });
  }

  test('對照組：這組字眼抓得到東西', () {
    expect(nowWords['zh-TW']!.hasMatch('目前呈現上升趨勢'), isTrue);
    expect(nowWords['zh-TW']!.hasMatch('今日觸及漲停板'), isTrue);
    expect(nowWords['en']!.hasMatch('Currently in an uptrend'), isTrue);
    expect(
      nowWords['en']!.hasMatch('Downside room now exceeds upside'),
      isTrue,
    );
    expect(nowWords['en']!.hasMatch('Limit up today.'), isTrue);
    expect(nowWords['en']!.hasMatch('No known signals'), isFalse);
  });
}
