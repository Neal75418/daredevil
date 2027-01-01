import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/models/tpex/tpex_short_sell_ranking.dart';

void main() {
  // 櫃買 2026/12/31 的第一筆
  const row = {
    'Date': '1151231',
    'Rank': '1',
    'SecuritiesCompanyCode': '6182',
    'CompanyName': '合晶',
    'PreviousBalance': '31785',
    'CurrentBalance': '32984',
    'Used': '1199',
  };

  test('資料日期是民國年月日', () {
    expect(TpexShortSellRanking.fromJson(row).date, DateTime(2026, 12, 31));
  });

  test('日期缺了或看不懂時是 null，那一列照樣留著', () {
    for (final json in [
      {...row}..remove('Date'),
      {...row, 'Date': ''},
      {...row, 'Date': '1151332'},
    ]) {
      final parsed = TpexShortSellRanking.tryFromJson(json);
      expect(parsed?.symbol, '6182');
      expect(parsed?.date, isNull);
    }
  });
}
