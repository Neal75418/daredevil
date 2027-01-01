import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/mappers/lots_format.dart';

import '../../helpers/widget_test_helpers.dart';

void main() {
  const zh = Locale('zh', 'TW');
  const en = Locale('en', 'US');
  // 測試未載翻譯，`.tr()` 回傳 key，單位以 key 呈現
  const lotUnit = 'stockDetail.unitShares';
  const shareUnit = 'stockDetail.unitOddShares';

  setUpAll(() async => setupTestLocalization());

  group('formatLots（輸入是張）', () {
    for (final (lots, zhText, enText) in [
      (0, '0', '0'),
      (999, '999', '999'),
      (1000, '1,000', '1.0K'),
      (3617, '3,617', '3.6K'),
      (9999, '9,999', '10.0K'),
      (10000, '1.0萬', '10.0K'),
      (15000, '1.5萬', '15.0K'),
      (5819000, '581.9萬', '5.8M'),
      (250000000, '2.5億', '250.0M'),
      (-3617, '-3,617', '-3.6K'),
      (-26000, '-2.6萬', '-26.0K'),
    ]) {
      test('$lots 張 → $zhText／$enText，後面有單位', () {
        expect(formatLots(lots, zh), '$zhText$lotUnit');
        expect(formatLots(lots, en), '$enText$lotUnit');
      });
    }

    test('signed：正數帶 +，負數與零不帶', () {
      expect(formatLots(3018, zh, signed: true), '+3,018$lotUnit');
      expect(formatLots(-3018, zh, signed: true), '-3,018$lotUnit');
      expect(formatLots(0, zh, signed: true), '0$lotUnit');
    });

    test('先捨入到整張再決定要不要縮成萬', () {
      expect(formatLots(9999.4, zh), '9,999$lotUnit');
      expect(formatLots(9999.6, zh), '1.0萬$lotUnit');
    });
  });

  group('formatLotsNumber（給欄名已經寫明單位的表格）', () {
    test('跟 formatLots 同一個數字、沒有單位', () {
      expect(formatLotsNumber(33000, zh), '3.3萬');
      expect(formatLotsNumber(1199, zh, signed: true), '+1,199');
      expect(formatLotsNumber(-28460, zh, signed: true), '-2.8萬');
    });

    test('捨入後是 0 的不帶正負號', () {
      expect(formatLotsNumber(0.3, zh, signed: true), '0');
      expect(formatLotsNumber(-0.3, zh, signed: true), '0');
    });
  });

  group('formatSharesAsLots（輸入是股）', () {
    test('滿 1,000 股寫張', () {
      expect(formatSharesAsLots(1000, zh), '1$lotUnit');
      expect(formatSharesAsLots(-1000, zh), '-1$lotUnit');
      expect(formatSharesAsLots(-3617000, zh, signed: true), '-3,617$lotUnit');
      expect(formatSharesAsLots(12345678, zh, signed: true), '+1.2萬$lotUnit');
      expect(formatSharesAsLots(12345678, en, signed: true), '+12.3K$lotUnit');
    });

    test('不到 1,000 股寫股數', () {
      expect(formatSharesAsLots(999, zh), '999$shareUnit');
      expect(formatSharesAsLots(500, zh, signed: true), '+500$shareUnit');
      expect(formatSharesAsLots(-999, en, signed: true), '-999$shareUnit');
    });

    test('0 寫 0 張，不帶 +', () {
      expect(formatSharesAsLots(0, zh, signed: true), '0$lotUnit');
    });
  });
}
