import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/rule_params_alert.dart';
import 'package:daredevil/domain/services/alert/alert_notification_text.dart';
import 'package:daredevil/presentation/providers/price_alert_provider.dart';

import '../../../../tool/closing_alert_check.dart';

/// 通知文字的守門：App 用翻譯檔、排程用寫進程式的中文，兩邊走同一份
/// 「哪種提醒用哪句」。缺一句時 App 會直接顯示 key，排程那種提醒每次都送不出去。
void main() {
  Map<String, dynamic> translations(String locale) =>
      json.decode(File('assets/translations/$locale.json').readAsStringSync())
          as Map<String, dynamic>;

  AlertTextLookup fromFile(String locale) {
    final root = translations(locale);
    return (key, args) {
      final [group, name] = key.split('.');
      var text = (root[group] as Map<String, dynamic>)[name] as String;
      for (final MapEntry(:key, :value) in args.entries) {
        expect(text, contains('{$key}'), reason: '$locale 的 $name 沒有用到 $key');
        text = text.replaceAll('{$key}', value);
      }
      return text;
    };
  }

  String title(String type, AlertTextLookup tr) =>
      alertNotificationTitle(type, stock: '2330 台積電', tr: tr);
  String body(String type, AlertTextLookup tr, {double? price = 1085}) =>
      alertNotificationBody(type, targetValue: 20, currentPrice: price, tr: tr);

  final closingTypes = [
    for (final type in AlertType.values)
      if (!AlertParams.intradayMonitoredTypes.contains(type.value)) type.value,
  ];

  for (final locale in ['zh-TW', 'en']) {
    test('$locale：每一種提醒都有標題與內文，該填的都填了', () {
      final tr = fromFile(locale);
      for (final type in AlertType.values) {
        for (final text in [title(type.value, tr), body(type.value, tr)]) {
          expect(text, isNot(contains('{')), reason: type.value);
        }
        expect(title(type.value, tr), contains('2330 台積電'));
        expect(body(type.value, tr), contains('1085.00'));
        expect(body(type.value, tr, price: null), isNot(contains('1085')));
      }
    });
  }

  test('🚨 排程送的字跟 App 的中文一樣，21 種都有', () {
    expect(closingTypes, hasLength(21));
    for (final type in closingTypes) {
      expect(
        (title(type, closingAlertText), body(type, closingAlertText)),
        (title(type, fromFile('zh-TW')), body(type, fromFile('zh-TW'))),
        reason: type,
      );
    }
  });

  test('目標值照各自的單位寫', () {
    String at(String type, double target) => alertNotificationBody(
      type,
      targetValue: target,
      currentPrice: 62.5,
      tr: closingAlertText,
    );

    expect(at(AlertParams.typeChangePct, 5), '漲跌幅已達 5.0%，目前價格 62.50 元');
    expect(
      at(AlertParams.typeVolumeAbove, 15000),
      startsWith('成交量超過 15,000 張'),
    );
    expect(at(AlertParams.typeVolumeSpike, 0), startsWith('成交量達到均量的 4 倍'));
    expect(at(AlertParams.typeCrossAboveMa, 20), startsWith('價格站上 20 日均線'));
    expect(
      at(AlertParams.typeRsiOverbought, 70),
      startsWith('RSI 已達超買區域（≥70）'),
    );
  });

  test('沒有這種提醒 → 拋例外，不送一則空的', () {
    String echo(String key, Map<String, String> args) => key;

    expect(() => title('NOPE', echo), throwsArgumentError);
    expect(() => body('NOPE', echo), throwsArgumentError);
    expect(
      () => closingAlertText('notification.nope', const {}),
      throwsArgumentError,
    );
  });
}
