import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import 'package:daredevil/core/utils/number_formatter.dart';

void main() {
  group('AppNumberFormat.roundForDisplay', () {
    test('捨入至指定精度', () {
      expect(AppNumberFormat.roundForDisplay(1.234, 2), 1.23);
      expect(AppNumberFormat.roundForDisplay(1.235, 1), closeTo(1.2, 1e-9));
    });

    test('微負值捨入後歸零（-0.004 → 0，供配色判方向）', () {
      final rounded = AppNumberFormat.roundForDisplay(-0.004, 2);
      expect(rounded == 0, isTrue, reason: '捨入後應為 0，不得判為負');
      expect(rounded > 0, isFalse);
      expect(rounded < 0, isFalse);
    });
  });

  group('AppNumberFormat.signedFixed', () {
    test('正值帶 +', () {
      expect(AppNumberFormat.signedFixed(2.5, decimals: 2), '+2.50');
    });

    test('負值沿用 -', () {
      expect(AppNumberFormat.signedFixed(-1.234, decimals: 2), '-1.23');
    });

    test('平盤（0）不帶符號', () {
      expect(AppNumberFormat.signedFixed(0, decimals: 2), '0.00');
    });

    test('微負值捨入後顯示正零而非「-0.00」', () {
      expect(AppNumberFormat.signedFixed(-0.004, decimals: 2), '0.00');
    });
  });

  group('AppNumberFormat.signedInteger', () {
    test('千分位、正負號', () {
      expect(AppNumberFormat.signedInteger(1234567), '+1,234,567');
      expect(AppNumberFormat.signedInteger(-1249.4), '-1,249');
    });

    test('捨入後是零的不帶正負號', () {
      expect(AppNumberFormat.signedInteger(0), '0');
      expect(AppNumberFormat.signedInteger(0.3), '0');
      expect(AppNumberFormat.signedInteger(-0.3), '0');
    });
  });

  group('AppNumberFormat.groupedFixed', () {
    test('千分位、補滿小數位', () {
      expect(AppNumberFormat.groupedFixed(1080), '1,080.00');
      expect(AppNumberFormat.groupedFixed(23.5), '23.50');
      expect(AppNumberFormat.groupedFixed(-1234567.8), '-1,234,567.80');
    });

    test('四捨五入，跟 toStringAsFixed 同一個結果', () {
      expect(AppNumberFormat.groupedFixed(23.449999999999996), '23.45');
      // NumberFormat 自己捨入是 0.59；0.585 實際存的值比 0.585 小一點
      expect(0.585.toStringAsFixed(2), '0.58');
      expect(AppNumberFormat.groupedFixed(0.585), '0.58');
    });

    test('-1～0 之間保留負號，捨入後是零的不帶負號', () {
      expect(AppNumberFormat.groupedFixed(-0.523), '-0.52');
      expect(AppNumberFormat.groupedFixed(-0.004), '0.00');
    });

    test('支援不同精度', () {
      expect(AppNumberFormat.groupedFixed(1080.46, decimals: 1), '1,080.5');
      expect(AppNumberFormat.groupedFixed(1080.46, decimals: 0), '1,080');
    });
  });

  test('groupedFixed 不隨裝置語系換千分位與小數點', () {
    final original = Intl.defaultLocale;
    addTearDown(() => Intl.defaultLocale = original);
    Intl.defaultLocale = 'de';

    expect(AppNumberFormat.groupedFixed(1080.5), '1,080.50');
  });

  group('AppNumberFormat.signedPercent', () {
    test('正值帶 +（如 +1.67%）', () {
      expect(AppNumberFormat.signedPercent(1.67, decimals: 2), '+1.67%');
    });

    test('負值沿用 -（如 -2.30%）', () {
      expect(AppNumberFormat.signedPercent(-2.3, decimals: 2), '-2.30%');
    });

    test('平盤（0）→ 0.00%（不帶 +）', () {
      expect(AppNumberFormat.signedPercent(0, decimals: 2), '0.00%');
    });

    test('微負值 -0.004 → 0.00%（非 -0.00%）', () {
      expect(AppNumberFormat.signedPercent(-0.004, decimals: 2), '0.00%');
    });

    test('支援不同精度', () {
      expect(AppNumberFormat.signedPercent(3.2, decimals: 1), '+3.2%');
      expect(AppNumberFormat.signedPercent(-0.04, decimals: 1), '0.0%');
    });
  });
}
