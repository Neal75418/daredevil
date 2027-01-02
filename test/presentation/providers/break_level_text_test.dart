import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 突破壓力、跌破支撐拿程式找的關卡比，不是設定時填的價位：說明與通知不能帶
/// 價位，舊版存下的價位會寫成「突破壓力 850 元」
void main() {
  for (final lang in ['zh-TW', 'en']) {
    test('$lang 的說明與通知不帶價位', () {
      final all =
          json.decode(File('assets/translations/$lang.json').readAsStringSync())
              as Map<String, dynamic>;
      final desc = (all['alert'] as Map)['desc'] as Map;
      final notification = all['notification'] as Map;

      for (final text in [
        desc['breakResistance'],
        desc['breakSupport'],
        notification['breakResistanceBody'],
        notification['breakSupportBody'],
      ]) {
        expect(text, allOf(isNotEmpty, isNot(contains('{'))));
      }
    });
  }
}
