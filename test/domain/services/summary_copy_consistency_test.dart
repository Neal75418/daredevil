// 訊號條列（關鍵訊號／風險提示／輔助數據）裡指定的幾條句子要以句號結尾
//
// 同一個條列裡不能有的句子有句號、有的沒有。這裡只檢查下面清單裡的幾條，
// 不是整個條列。標籤（明顯偏多）、區塊標題（關鍵訊號）、按鈕（設定警示）
// 不是句子，本來就沒有句號；總評是「項目：事實」的短行，也沒有（見
// summary_overall_copy_test）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, dynamic> summaryCopy(String locale) =>
      (json.decode(File('assets/translations/$locale.json').readAsStringSync())
              as Map<String, dynamic>)['summary']
          as Map<String, dynamic>;

  group('句子型文案須以句號結尾', () {
    /// 這五條是實測缺句號者；用具名清單而非「全部句子」，避免把標籤誤判為句子。
    const sentenceKeys = [
      'pullbackToMa20',
      'pullbackToMa10',
      'hammerAtSupport',
      'kdHighPullback',
      'patternDojiBearish',
      // 對照：本來就有句號的同類文案
      'roeExcellent',
      'peUndervalued',
    ];

    for (final locale in ['zh-TW', 'en']) {
      test('🚨 $locale：清單裡的每一條都以句號結尾', () {
        final copy = summaryCopy(locale);
        final terminator = locale == 'zh-TW' ? '。' : '.';
        final missing = <String>[
          for (final key in sentenceKeys)
            if (copy.containsKey(key) &&
                !(copy[key] as String).trimRight().endsWith(terminator))
              '$key → ${copy[key]}',
        ];

        expect(
          missing,
          isEmpty,
          reason:
              '同一個條列裡有的有句號有的沒有（微星實機：ROE 那條有、回檔那條沒有）。'
              '清單含兩條本來就有句號的對照鍵，若它們也被判缺，代表判準本身錯了',
        );
      });
    }
  });
}
