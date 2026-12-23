// 總評字串的守門：掃語系檔 summary 區裡 overall 開頭的 key
//
// 總評只寫事實，方向（偏多／偏空）與佐證由卡片標題列的兩個標籤講。總評再寫
// 一次同樣的字，讀的人會把兩個各自計算的量當成同一件事，而它們常常不一致。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/domain/models/stock_summary.dart';

import '../../helpers/summary_overall_scenarios.dart';

void main() {
  const locales = ['zh-TW', 'en'];

  Map<String, String> summaryCopy(String locale) {
    final summary =
        (json.decode(
                  File('assets/translations/$locale.json').readAsStringSync(),
                )
                as Map<String, dynamic>)['summary']
            as Map<String, dynamic>;
    return {
      for (final e in summary.entries)
        if (e.value is String) e.key: e.value as String,
    };
  }

  Map<String, String> overallCopy(String locale) => {
    for (final e in summaryCopy(locale).entries)
      if (e.key.startsWith('overall')) e.key: e.value,
  };

  /// 卡片標題列兩個標籤的字（方向、佐證）
  List<String> headerLabels(String locale) => [
    for (final e in summaryCopy(locale).entries)
      if (e.key.startsWith('sentiment') || e.key.startsWith('confidence'))
        e.value,
  ];

  Set<String> placeholders(String text) => {
    for (final m in RegExp(r'\{(\w*)\}').allMatches(text)) m.group(1)!,
  };

  test('🚨 程式用到的總評 key 兩個語系都有，語系檔沒有多的', () {
    final source = File(
      'lib/domain/services/analysis_summary_service.dart',
    ).readAsStringSync();
    final codeKeys = {
      for (final m in RegExp(r"'summary\.(overall\w+)'").allMatches(source))
        m.group(1)!,
    };

    expect(codeKeys.length, greaterThan(15), reason: '沒讀到程式裡的 key');
    for (final locale in locales) {
      expect(overallCopy(locale).keys.toSet(), codeKeys, reason: locale);
    }
  });

  test('兩個語系的佔位相同', () {
    final zh = overallCopy('zh-TW');
    final en = overallCopy('en');

    expect(zh, isNotEmpty);
    for (final key in zh.keys) {
      expect(
        placeholders(en[key] ?? ''),
        placeholders(zh[key]!),
        reason: 'summary.$key',
      );
    }
  });

  for (final locale in locales) {
    test('🚨 $locale：每一行的佔位＝程式傳進來的參數', () {
      final copy = summaryCopy(locale);
      final offenders = <String>{};
      var checked = 0;

      void check(LocalizableString line) {
        final key = line.key.replaceFirst('summary.', '');
        final passed = {...line.namedArgs.keys, ...line.nestedArgs.keys};
        final inCopy = placeholders(copy[key] ?? '');
        checked++;
        if (!copy.containsKey(key) ||
            passed.difference(inCopy).isNotEmpty ||
            inCopy.difference(passed).isNotEmpty) {
          offenders.add('$key：程式傳 $passed，字串有 $inCopy');
        }
        line.nestedArgs.values.forEach(check);
      }

      for (final scenario in overallLineScenarios()) {
        scenario.overallParts.forEach(check);
      }

      expect(checked, greaterThan(1000), reason: '情境沒有產生');
      expect(offenders, isEmpty, reason: '程式傳了字串沒用到的參數，那個數字就不會出現在畫面上');
    });
  }

  for (final locale in locales) {
    test('🚨 $locale：總評不寫卡片標籤的字', () {
      final labels = headerLabels(locale);
      expect(labels.length, greaterThanOrEqualTo(8), reason: '沒讀到標籤');

      final offenders = [
        for (final line in overallCopy(locale).entries)
          for (final label in labels)
            if (line.value.toLowerCase().contains(label.toLowerCase()))
              '${line.key} 含「$label」→ ${line.value}',
      ];

      expect(offenders, isEmpty);
    });
  }

  // 標籤以外的方向說法。en 用 bull／bear 的字根，標籤「Strong Bull Bias」也算
  const directionWords = <String, List<String>>{
    'zh-TW': ['偏多', '偏空', '中性', '看多', '看空'],
    'en': ['bull', 'bear', 'neutral'],
  };

  for (final locale in locales) {
    test('🚨 $locale：總評不寫方向', () {
      final offenders = [
        for (final line in overallCopy(locale).entries)
          for (final word in directionWords[locale]!)
            if (line.value.toLowerCase().contains(word))
              '${line.key} 含「$word」→ ${line.value}',
      ];

      expect(offenders, isEmpty);
    });

    test('$locale：方向標籤本身含方向詞（對照組：禁詞清單抓得到東西）', () {
      final copy = summaryCopy(locale);
      final sentimentLabels = [
        for (final e in copy.entries)
          if (e.key.startsWith('sentiment')) e.value,
      ];

      expect(sentimentLabels, isNotEmpty);
      for (final label in sentimentLabels) {
        expect(
          directionWords[locale]!.any(label.toLowerCase().contains),
          isTrue,
          reason: label,
        );
      }
    });
  }

  // 成對或容易互相貼錯的句子：各自要有的字。兩句對調時畫面講的就反了
  const anchors = <String, Map<String, String>>{
    'overallMarketBullish': {
      'zh-TW': '多頭排列（收盤 > 月線 > 季線）',
      'en': '> 20MA > 60MA',
    },
    'overallMarketBearish': {
      'zh-TW': '空頭排列（收盤 < 月線 < 季線）',
      'en': '< 20MA < 60MA',
    },
    'overallMarketNeutral': {'zh-TW': '未成多頭或空頭排列', 'en': 'not aligned'},
    'overallTrendUp': {'zh-TW': '上升', 'en': 'up'},
    'overallTrendDown': {'zh-TW': '下降', 'en': 'down'},
    'overallReversalW2S': {'zh-TW': '弱轉強', 'en': 'weak to strong'},
    'overallReversalS2W': {'zh-TW': '強轉弱', 'en': 'strong to weak'},
    'overallSupport': {
      'zh-TW': '支撐：{level}（距',
      'en': 'Support: {level} ({dist}% away',
    },
    'overallSupportBroken': {
      'zh-TW': '支撐：{level}（已跌破',
      'en': 'Support: {level} (broken',
    },
    'overallResistance': {
      'zh-TW': '壓力：{level}（距',
      'en': 'Resistance: {level} ({dist}% away',
    },
    'overallResistanceCleared': {
      'zh-TW': '壓力：{level}（已站上',
      'en': 'Resistance: {level} (cleared',
    },
    'overallSupportNoDist': {'zh-TW': '支撐：{level}', 'en': 'Support: {level}'},
    'overallResistanceNoDist': {
      'zh-TW': '壓力：{level}',
      'en': 'Resistance: {level}',
    },
    'overallRiskReward': {'zh-TW': '{ratio} 倍', 'en': '{ratio}×'},
    // 沒有佔位的兩句整句釘住
    'overallRiskRewardBelowTenth': {
      'zh-TW': '上檔空間不到下檔的 0.1 倍',
      'en': 'Upside room is under 0.1× the downside',
    },
    'overallMixedSignals': {
      'zh-TW': '訊號：出現互相矛盾的組合',
      'en': 'Signals: a conflicting pair is present',
    },
  };

  for (final locale in locales) {
    test('🚨 $locale：成對的句子沒有對調', () {
      final copy = overallCopy(locale);
      final offenders = [
        for (final anchor in anchors.entries)
          if (!(copy[anchor.key] ?? '').contains(anchor.value[locale]!))
            '${anchor.key} → ${copy[anchor.key]}',
      ];

      expect(offenders, isEmpty);
    });
  }

  for (final locale in locales) {
    test('$locale：每一行句尾沒有句號', () {
      final terminator = locale == 'zh-TW' ? '。' : '.';
      final offenders = [
        for (final line in overallCopy(locale).entries)
          if (line.value.trimRight().endsWith(terminator))
            '${line.key} → ${line.value}',
      ];

      expect(overallCopy(locale), isNotEmpty);
      expect(offenders, isEmpty);
    });
  }
}
