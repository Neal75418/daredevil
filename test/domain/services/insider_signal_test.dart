// 董監連續減持與顯著增持（computeInsiderStatus）：讀每個資料月一筆的
// 股數增減，不讀持股比例。
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/insider_shares.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/insider_signal.dart';

final _asOf = DateTime(2026, 12, 10);

/// 一個資料月；出表日期預設為資料月的下個月 15 號
InsiderHoldingEntry _row(
  int year,
  int month,
  double? sharesChange, {
  double? sharesIssued = 1000000,
  DateTime? date,
}) => InsiderHoldingEntry(
  symbol: '2330',
  dataYear: year,
  dataMonth: month,
  date: date ?? DateTime(year, month + 1, 15),
  sharesChange: sharesChange,
  sharesIssued: sharesIssued,
);

void main() {
  group('連續減持', () {
    test('8、9、10 月各 −1000 → 成立、3 個月', () {
      final status = computeInsiderStatus([
        _row(2026, 8, -1000),
        _row(2026, 9, -1000),
        _row(2026, 10, -1000),
      ], asOf: _asOf);
      expect(status.hasSellingStreak, isTrue);
      expect(status.sellingStreakMonths, 3);
    });

    test('6～10 月連續 5 個月都減少 → 成立、只數最近 3 個月', () {
      final status = computeInsiderStatus([
        _row(2026, 6, -1000),
        _row(2026, 7, -1000),
        _row(2026, 8, -1000),
        _row(2026, 9, -1000),
        _row(2026, 10, -1000),
      ], asOf: _asOf);
      expect(status.hasSellingStreak, isTrue);
      expect(status.sellingStreakMonths, 3);
    });

    test('各 −500（合計 −0.15 個百分點）→ 不成立', () {
      final status = computeInsiderStatus([
        _row(2026, 8, -500),
        _row(2026, 9, -500),
        _row(2026, 10, -500),
      ], asOf: _asOf);
      expect(status.hasSellingStreak, isFalse);
    });

    test('合計剛好 −0.2 個百分點 → 成立', () {
      final status = computeInsiderStatus([
        _row(2026, 8, -1000),
        _row(2026, 9, -500),
        _row(2026, 10, -500),
      ], asOf: _asOf);
      expect(status.hasSellingStreak, isTrue);
    });

    test('中間一個月增減是空值 → 不成立、只數到 1 個月', () {
      final status = computeInsiderStatus([
        _row(2026, 8, -1000),
        _row(2026, 9, null),
        _row(2026, 10, -1000),
      ], asOf: _asOf);
      expect(status.hasSellingStreak, isFalse);
      expect(status.sellingStreakMonths, 1);
    });

    test('中間一個月增減是 0 → 不成立', () {
      final status = computeInsiderStatus([
        _row(2026, 8, -1000),
        _row(2026, 9, 0),
        _row(2026, 10, -1000),
      ], asOf: _asOf);
      expect(status.hasSellingStreak, isFalse);
    });

    test('中間一個月增持（8 月 −3000、9 月 +100、10 月 −3000）→ 不成立、只數到 1 個月', () {
      // 數字選成：把 +100 也算進去的話合計 −0.59 個百分點，會越過合計門檻
      final status = computeInsiderStatus([
        _row(2026, 8, -3000),
        _row(2026, 9, 100),
        _row(2026, 10, -3000),
      ], asOf: _asOf);
      expect(status.hasSellingStreak, isFalse);
      expect(status.sellingStreakMonths, 1);
    });

    test('只有 7、9、10 月（缺 8 月）→ 不成立', () {
      final status = computeInsiderStatus([
        _row(2026, 7, -1000),
        _row(2026, 9, -1000),
        _row(2026, 10, -1000),
      ], asOf: _asOf);
      expect(status.hasSellingStreak, isFalse);
      expect(status.sellingStreakMonths, 2);
    });

    test('只有兩個月 → 不成立', () {
      final status = computeInsiderStatus([
        _row(2026, 9, -5000),
        _row(2026, 10, -5000),
      ], asOf: _asOf);
      expect(status.hasSellingStreak, isFalse);
    });

    test('最新一列的發行股數是空值 → 不成立', () {
      final status = computeInsiderStatus([
        _row(2026, 8, -1000),
        _row(2026, 9, -1000),
        _row(2026, 10, -1000, sharesIssued: null),
      ], asOf: _asOf);
      expect(status.hasSellingStreak, isFalse);
    });
  });

  group('資料太舊', () {
    test('最新是 9 月（12/10 評分）→ 全部不成立、增持幅度空值', () {
      final status = computeInsiderStatus([
        _row(2026, 7, -1000),
        _row(2026, 8, -1000),
        _row(2026, 9, 50000),
      ], asOf: _asOf);
      expect(status.hasSellingStreak, isFalse);
      expect(status.sellingStreakMonths, 0);
      expect(status.hasSignificantBuying, isFalse);
      expect(status.buyingChange, isNull);
    });

    test('最新是 10 月 → 照算', () {
      final status = computeInsiderStatus([
        _row(2026, 8, -1000),
        _row(2026, 9, -1000),
        _row(2026, 10, -1000),
      ], asOf: _asOf);
      expect(status.hasSellingStreak, isTrue);
    });
  });

  test('point-in-time：出表日期晚於評分日的列不算', () {
    final base = [
      _row(2026, 8, -1000),
      _row(2026, 9, -1000),
      _row(2026, 10, -1000),
    ];
    final status = computeInsiderStatus([
      ...base,
      _row(2026, 11, 60000, date: DateTime(2026, 12, 15)),
    ], asOf: _asOf);
    final baseline = computeInsiderStatus(base, asOf: _asOf);
    expect(status.hasSellingStreak, isTrue);
    expect(status.sellingStreakMonths, baseline.sellingStreakMonths);
    expect(status.hasSignificantBuying, isFalse);
    expect(status.buyingChange, baseline.buyingChange);
  });

  test('point-in-time：出表日期等於評分日的列算進來', () {
    final status = computeInsiderStatus([
      _row(2026, 11, 50000, date: _asOf),
    ], asOf: _asOf);
    expect(status.hasSignificantBuying, isTrue);
    expect(status.buyingChange, 5.0);
  });

  group('跨年', () {
    final rows = [
      _row(2026, 10, -1000),
      _row(2026, 11, -1000),
      _row(2026, 12, -1000),
    ];

    test('2027/2/5 評分、資料 2026 年 10～12 月 → 照算', () {
      final status = computeInsiderStatus(rows, asOf: DateTime(2027, 2, 5));
      expect(status.hasSellingStreak, isTrue);
      expect(status.sellingStreakMonths, 3);
    });

    test('2027/3/1 評分 → 太舊', () {
      final status = computeInsiderStatus(rows, asOf: DateTime(2027, 3, 1));
      expect(status.hasSellingStreak, isFalse);
    });
  });

  group('顯著增持', () {
    test('最新 +50,000 股（5 個百分點）→ 成立', () {
      final status = computeInsiderStatus([_row(2026, 10, 50000)], asOf: _asOf);
      expect(status.hasSignificantBuying, isTrue);
      expect(status.buyingChange, 5.0);
    });

    test('+49,999 股 → 不成立', () {
      final status = computeInsiderStatus([_row(2026, 10, 49999)], asOf: _asOf);
      expect(status.hasSignificantBuying, isFalse);
    });

    test('最新 −60,000 股（−6 個百分點）→ 不成立', () {
      final status = computeInsiderStatus([
        _row(2026, 10, -60000),
      ], asOf: _asOf);
      expect(status.hasSignificantBuying, isFalse);
      expect(status.buyingChange, -6.0);
    });

    test('增減是空值 → 不成立、幅度空值', () {
      final status = computeInsiderStatus([_row(2026, 10, null)], asOf: _asOf);
      expect(status.hasSignificantBuying, isFalse);
      expect(status.buyingChange, isNull);
    });

    test('發行股數是空值 → 幅度空值', () {
      final status = computeInsiderStatus([
        _row(2026, 10, 50000, sharesIssued: null),
      ], asOf: _asOf);
      expect(status.buyingChange, isNull);
    });
  });

  test('列的順序打亂，結果相同', () {
    final status = computeInsiderStatus([
      _row(2026, 10, -1000),
      _row(2026, 8, -1000),
      _row(2026, 9, -1000),
    ], asOf: _asOf);
    expect(status.hasSellingStreak, isTrue);
    expect(status.sellingStreakMonths, 3);
  });

  test('空清單 → 預設值', () {
    final status = computeInsiderStatus([], asOf: _asOf);
    expect(status.hasSellingStreak, isFalse);
    expect(status.sellingStreakMonths, 0);
    expect(status.hasSignificantBuying, isFalse);
    expect(status.buyingChange, isNull);
  });

  test('訊號要往回讀到的最早資料月：12/10 評分 → 8 月', () {
    expect(
      insiderSignalFromMonthIndex(DateTime(2026, 12, 10)),
      insiderMonthIndex(2026, 8),
    );
  });
}
