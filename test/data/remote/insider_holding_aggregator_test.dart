import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/models/tpex/insider_aggregation.dart';
import 'package:daredevil/data/remote/insider_holding_aggregator.dart';

/// 一列官方董監持股明細（t187ap11 系列的欄位名）
Map<String, dynamic> _row({
  String code = '2330',
  String position = '董事本人',
  String name = '甲',
  String? publishedOn = '1151120',
  String? dataMonth = '11510',
  String shares = '1,000',
  String pledged = '0',
}) => {
  '公司代號': code,
  '公司名稱': '測試公司',
  '職稱': position,
  '姓名': name,
  '出表日期': ?publishedOn,
  '資料年月': ?dataMonth,
  '目前持股': shares,
  '設質股數': pledged,
};

Map<String, InsiderAggregation> _aggregate(List<Map<String, dynamic>> rows) =>
    InsiderHoldingAggregator.aggregateRecords(
      rows,
      codeFilter: (code) => code.length >= 4,
    );

void main() {
  group('InsiderHoldingAggregator.aggregateRecords 資料年月', () {
    test('帶出資料年月與出表日期', () {
      final result = _aggregate([_row(), _row(name: '乙', shares: '500')]);

      final agg = result['2330']!;
      expect(agg.dataYear, 2026);
      expect(agg.dataMonth, 10);
      expect(agg.date, DateTime(2026, 11, 20));
      expect(agg.totalShares, 1500);
    });

    test('一列資料年月解析不到 → 整家跳過、其他公司照算', () {
      final result = _aggregate([
        _row(),
        _row(name: '乙', dataMonth: 'x'),
        _row(code: '2331'),
      ]);

      expect(result.containsKey('2330'), isFalse);
      expect(result['2331']!.totalShares, 1000);
    });

    test('壞的那列排在前面 → 後面的好列也不算，整家跳過', () {
      final result = _aggregate([
        _row(name: '乙', dataMonth: 'x'),
        _row(),
        _row(code: '2331'),
      ]);

      expect(result.containsKey('2330'), isFalse);
      expect(result.containsKey('2331'), isTrue);
    });

    test('一列出表日期解析不到 → 整家跳過', () {
      final result = _aggregate([
        _row(),
        _row(name: '乙', publishedOn: null),
        _row(code: '2331'),
      ]);

      expect(result.containsKey('2330'), isFalse);
      expect(result.containsKey('2331'), isTrue);
    });

    test('各列資料年月不一致 → 整家跳過', () {
      final result = _aggregate([
        _row(),
        _row(name: '乙', dataMonth: '11509'),
        _row(code: '2331'),
      ]);

      expect(result.containsKey('2330'), isFalse);
      expect(result.containsKey('2331'), isTrue);
    });

    test('各列資料年月月份相同、年份不同 → 整家跳過', () {
      final result = _aggregate([
        _row(),
        _row(name: '乙', dataMonth: '11410'),
        _row(code: '2331'),
      ]);

      expect(result.containsKey('2330'), isFalse);
      expect(result.containsKey('2331'), isTrue);
    });

    test('資料年月不早於出表月份 → 整家跳過', () {
      final result = _aggregate([_row(dataMonth: '11511'), _row(code: '2331')]);

      expect(result.containsKey('2330'), isFalse);
      expect(result.containsKey('2331'), isTrue);
    });

    test('1 月出表、資料年月是前一年 12 月 → 照算', () {
      final result = _aggregate([
        _row(publishedOn: '1160115', dataMonth: '11512'),
      ]);

      final agg = result['2330']!;
      expect(agg.dataYear, 2026);
      expect(agg.dataMonth, 12);
      expect(agg.date, DateTime(2027, 1, 15));
    });

    test('資料年月的年份比出表晚（月份數字較小）→ 整家跳過', () {
      final result = _aggregate([_row(dataMonth: '11601'), _row(code: '2331')]);

      expect(result.containsKey('2330'), isFalse);
      expect(result.containsKey('2331'), isTrue);
    });

    test('不計入的列（經理人）資料年月壞掉不影響', () {
      final result = _aggregate([
        _row(),
        _row(position: '總經理', name: '丙', dataMonth: 'x'),
      ]);

      expect(result['2330']!.dataMonth, 10);
      expect(result['2330']!.totalShares, 1000);
    });

    test('有董監列但每家都被跳過 → 丟 ParseException', () {
      expect(
        () => _aggregate([
          _row(dataMonth: null),
          _row(code: '2331', dataMonth: null),
        ]),
        throwsA(isA<ParseException>()),
      );
    });

    test('沒有董監列 → 回空 map、不丟', () {
      expect(_aggregate([_row(position: '總經理')]), isEmpty);
      expect(_aggregate(const []), isEmpty);
    });
  });
}
