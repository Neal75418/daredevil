import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/taiwan_date_formatter.dart';

void main() {
  group('TaiwanDateFormatter', () {
    test('toROCYear converts correctly', () {
      expect(TaiwanDateFormatter.toROCYear(2024), 113);
      expect(TaiwanDateFormatter.toROCYear(2025), 114);
      expect(TaiwanDateFormatter.toROCYear(1912), 1);
    });

    test('formatYearMonth pads month', () {
      expect(TaiwanDateFormatter.formatYearMonth(2024, 1), '113/01');
      expect(TaiwanDateFormatter.formatYearMonth(2024, 12), '113/12');
    });

    test('formatQuarter formats correctly', () {
      expect(TaiwanDateFormatter.formatQuarter(2024, 1), '113 Q1');
      expect(TaiwanDateFormatter.formatQuarter(2024, 4), '113 Q4');
    });
  });
}
