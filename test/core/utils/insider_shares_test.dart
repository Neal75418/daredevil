import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/insider_shares.dart';

InsiderMonthPoint _point(
  int year,
  int month, {
  double? insiderRatio = 10.0,
  double? sharesIssued = 1e6,
}) => (
  year: year,
  month: month,
  insiderRatio: insiderRatio,
  sharesIssued: sharesIssued,
);

void main() {
  group('insiderMonthIndex', () {
    test('1 月的前一個月是去年 12 月', () {
      expect(insiderMonthIndex(2026, 1) - insiderMonthIndex(2025, 12), 1);
    });
  });

  group('insiderTotalShares', () {
    test('比例 × 發行股數 ÷ 100', () {
      expect(insiderTotalShares(8.0, 1000000), 80000);
    });

    test('四捨五入到整股', () {
      // 12.345% × 1,000,001 / 100 = 123450.12345 → 123450
      expect(insiderTotalShares(12.345, 1000001), 123450);
    });

    test('任一 null → null', () {
      expect(insiderTotalShares(null, 1000000), isNull);
      expect(insiderTotalShares(8.0, null), isNull);
    });
  });

  group('insiderSharesChange', () {
    test('相鄰兩月 → 這月合計 − 上月合計', () {
      final change = insiderSharesChange(
        _point(2026, 10, insiderRatio: 9.9),
        _point(2026, 9, insiderRatio: 10.0),
      );
      // 99,000 − 100,000
      expect(change, -1000);
    });

    test('跨年（去年 12 月 → 今年 1 月）照算', () {
      final change = insiderSharesChange(
        _point(2026, 1, insiderRatio: 10.5),
        _point(2025, 12, insiderRatio: 10.0),
      );
      expect(change, 5000);
    });

    test('差兩個月 → null', () {
      expect(insiderSharesChange(_point(2026, 10), _point(2026, 8)), isNull);
    });

    test('previous 是 null → null', () {
      expect(insiderSharesChange(_point(2026, 10), null), isNull);
    });

    test('任一比例或發行股數是 null → null', () {
      expect(
        insiderSharesChange(
          _point(2026, 10, insiderRatio: null),
          _point(2026, 9),
        ),
        isNull,
      );
      expect(
        insiderSharesChange(
          _point(2026, 10),
          _point(2026, 9, sharesIssued: null),
        ),
        isNull,
      );
    });

    test('任一合計是 0 → null', () {
      expect(
        insiderSharesChange(_point(2026, 10, insiderRatio: 0), _point(2026, 9)),
        isNull,
      );
      expect(
        insiderSharesChange(_point(2026, 10), _point(2026, 9, insiderRatio: 0)),
        isNull,
      );
    });
  });

  group('insiderChangePct', () {
    test('增減 ÷ 發行股數 × 100', () {
      expect(insiderChangePct(-2000, 1000000), equals(-0.2));
    });

    test('發行股數是 0 或 null、增減是 null → null', () {
      expect(insiderChangePct(-2000, 0), isNull);
      expect(insiderChangePct(-2000, null), isNull);
      expect(insiderChangePct(null, 1000000), isNull);
    });
  });
}
