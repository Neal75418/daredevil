import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/rule_params_alert.dart';

import '../../tool/muted_alert_types.dart';

void main() {
  const insider = {
    AlertParams.typeInsiderSelling,
    AlertParams.typeInsiderBuying,
    AlertParams.typeHighPledgeRatio,
  };
  const disposal = {
    AlertParams.typeTradingWarning,
    AlertParams.typeTradingDisposal,
  };

  String plist({bool? insiderOn, bool? disposalOn}) =>
      '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>flutter.settings_auto_update_enabled</key>
	<false/>
${disposalOn == null ? '' : '	<key>flutter.settings_disposal_urgent_alerts</key>\n	<$disposalOn/>'}
${insiderOn == null ? '' : '	<key>flutter.settings_insider_notifications</key>\n	<$insiderOn/>'}
</dict>
</plist>
''';

  test('關掉哪個就略過哪幾種；開著、沒改過的不略過', () {
    expect(parseMutedAlertTypes(plist()), isEmpty);
    expect(
      parseMutedAlertTypes(plist(insiderOn: true, disposalOn: true)),
      isEmpty,
    );
    expect(
      parseMutedAlertTypes(plist(insiderOn: false, disposalOn: true)),
      insider,
    );
    expect(parseMutedAlertTypes(plist(disposalOn: false)), disposal);
    expect(parseMutedAlertTypes(plist(insiderOn: false, disposalOn: false)), {
      ...insider,
      ...disposal,
    });
  });

  test('內容不是 plist → 拋例外，不當成兩個都開', () {
    expect(() => parseMutedAlertTypes(''), throwsFormatException);
    expect(
      () => parseMutedAlertTypes('<plist version="1.0"><string>a</string>'),
      throwsFormatException,
    );
  });

  group('讀檔', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('muted'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('沒有設定檔＝沒改過，兩個都開', () async {
      final read = await readMutedAlertTypes('${dir.path}/none.plist');
      expect(read.types, isEmpty);
      expect(read.readable, isTrue);
    });

    test('空的設定檔＝沒改過，兩個都開', () async {
      final file = File('${dir.path}/empty.plist')
        ..writeAsStringSync('<plist version="1.0"><dict></dict></plist>');
      final read = await readMutedAlertTypes(file.path);
      expect(read.types, isEmpty);
      expect(read.readable, isTrue);
    }, testOn: 'mac-os');

    test('🚨 macOS 存的二進位格式讀得懂；壞掉的說讀不到', () async {
      final file = File('${dir.path}/a.plist')
        ..writeAsStringSync(plist(insiderOn: false));
      final converted = Process.runSync('plutil', [
        '-convert',
        'binary1',
        file.path,
      ]);
      expect(converted.exitCode, 0);
      expect(file.readAsBytesSync().take(6), 'bplist'.codeUnits);

      final read = await readMutedAlertTypes(file.path);
      expect(read.types, insider);
      expect(read.readable, isTrue);

      // plutil 把純文字當成舊格式的字串，照樣轉得出 plist
      for (final bytes in [
        [1, 2, 3],
        'garbage'.codeUnits,
      ]) {
        file.writeAsBytesSync(bytes);
        final broken = await readMutedAlertTypes(file.path);
        expect(broken.types, isEmpty);
        expect(broken.readable, isFalse, reason: '$bytes');
      }
    }, testOn: 'mac-os');
  });
}
