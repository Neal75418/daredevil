import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/widgets/data_as_of_label.dart';

/// 區塊資料時間的標示規則（不經翻譯；中英全文見 `_zh_test`／`_en_test`）
void main() {
  final now = DateTime(2026, 12, 9, 10);

  AsOfContext ctx({DateTime? basis, bool roc = false, DateTime? at}) =>
      AsOfContext(basis: basis, now: at ?? now, showRocYear: roc);

  group('每日資料', () {
    test('與基準日同一天不標（不比時刻）', () {
      expect(
        DataAsOfRule.daily(
          DateTime(2026, 12, 8),
          ctx(basis: DateTime(2026, 12, 8, 15)),
        ),
        isNull,
      );
    });

    test('比基準日舊時標日期', () {
      expect(
        DataAsOfRule.daily(
          DateTime(2026, 12, 8),
          ctx(basis: DateTime(2026, 12, 9)),
        ),
        const DataAsOf(DataAsOfKind.daily, '12/8'),
      );
    });

    test('比基準日新時也標', () {
      expect(
        DataAsOfRule.daily(
          DateTime(2026, 12, 9),
          ctx(basis: DateTime(2026, 12, 8)),
        ),
        const DataAsOf(DataAsOfKind.daily, '12/9'),
      );
    });

    test('沒有基準日時照標', () {
      expect(
        DataAsOfRule.daily(DateTime(2026, 12, 8), ctx()),
        const DataAsOf(DataAsOfKind.daily, '12/8'),
      );
    });
  });

  test('沒有資料日期時四種都不標', () {
    final c = ctx(basis: DateTime(2026, 12, 9));
    expect(DataAsOfRule.daily(null, c), isNull);
    expect(DataAsOfRule.weekly(null, c), isNull);
    expect(DataAsOfRule.monthlyPublished(null, c), isNull);
    expect(DataAsOfRule.quarterly(null, c), isNull);
  });

  test('週、月資料就算與基準日同一天也標', () {
    expect(
      DataAsOfRule.weekly(
        DateTime(2026, 12, 4),
        ctx(basis: DateTime(2026, 12, 4)),
      ),
      const DataAsOf(DataAsOfKind.weekly, '12/4'),
    );
    expect(
      DataAsOfRule.monthlyPublished(
        DateTime(2026, 11, 20),
        ctx(basis: DateTime(2026, 11, 20)),
      ),
      const DataAsOf(DataAsOfKind.monthlyPublished, '11/20'),
    );
  });

  test('季別：季末日期換成「2026 Q3」；民國年設定時「115 Q3」', () {
    expect(
      DataAsOfRule.quarterly(DateTime(2026, 9, 30), ctx()),
      const DataAsOf(DataAsOfKind.quarterly, '2026 Q3'),
    );
    expect(
      DataAsOfRule.quarterly(DateTime(2026, 9, 30), ctx(roc: true)),
      const DataAsOf(DataAsOfKind.quarterly, '115 Q3'),
    );
    expect(
      DataAsOfRule.quarterly(DateTime(2026, 3, 31), ctx()),
      const DataAsOf(DataAsOfKind.quarterly, '2026 Q1'),
    );
  });

  group('日期格式', () {
    test('同一年只寫月日、不補零', () {
      expect(
        DataAsOfRule.formatDate(
          DateTime(2026, 1, 5),
          ctx(at: DateTime(2026, 3, 1)),
        ),
        '1/5',
      );
    });

    test('跨年時帶年份；民國年設定時用民國年', () {
      final jan2 = DateTime(2027, 1, 2, 10);
      expect(
        DataAsOfRule.formatDate(DateTime(2026, 12, 31), ctx(at: jan2)),
        '2026/12/31',
      );
      expect(
        DataAsOfRule.formatDate(
          DateTime(2026, 12, 31),
          ctx(at: jan2, roc: true),
        ),
        '115/12/31',
      );
    });

    test('跨年的每日資料標籤也帶年份', () {
      expect(
        DataAsOfRule.daily(
          DateTime(2026, 12, 31),
          ctx(basis: DateTime(2027, 1, 4), at: DateTime(2027, 1, 4, 10)),
        ),
        const DataAsOf(DataAsOfKind.daily, '2026/12/31'),
      );
    });
  });
}
