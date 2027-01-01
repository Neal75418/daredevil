// 張數與日期各用一種寫法：張數由共用格式換算、加單位，西元的年月日寫 yyyy/MM/dd。
// 各畫面自己組字串時寫法會慢慢分岔，所以掃原始碼；真的要自己寫的列在各測試的名單裡
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 每個檔案去掉註解後的程式；日期字串常被拆成好幾行，所以整個檔案一起比對
Map<String, String> _code(Iterable<String> paths) => {
  for (final path in paths)
    path: [
      for (final line in File(path).readAsLinesSync())
        if (!line.trimLeft().startsWith('//'))
          line.replaceFirst(RegExp(r'\s//\s.*$'), ''),
    ].join('\n'),
};

void main() {
  final code = _code([
    for (final f in Directory('lib/presentation').listSync(recursive: true))
      if (f is File && f.path.endsWith('.dart')) f.path,
    // 停券事件的說明文字在這裡組好、存進資料庫，行事曆原樣顯示
    'lib/data/repositories/event_repository.dart',
  ]);

  /// 每個檔案各出現幾次
  Map<String, int> count(RegExp pattern) => {
    for (final MapEntry(key: path, value: text) in code.entries)
      if (pattern.allMatches(text).length case final n when n > 0) path: n,
  };

  test('前提：有掃到程式', () {
    expect(code.length, greaterThan(150));
  });

  test('張數的單位只在共用格式裡加', () {
    expect(count(RegExp('張|unitShares|unitOddShares|unit\\.lots')).keys, {
      'lib/presentation/mappers/lots_format.dart',
      // 輸入框尾端的單位，數字是使用者打的
      'lib/presentation/widgets/price_alert_dialog.dart',
    });
  });

  test('畫面不自己把股換成張（用共用格式的 formatSharesAsLots）', () {
    expect(count(RegExp(r'/\s*1000\b')).keys, {
      // 句子裡的張數寫完整，不縮成萬張
      'lib/presentation/screens/close_summary/close_summary_row_tile.dart',
      // 單位在標題，換成張後交給共用格式寫
      'lib/presentation/screens/comparison/utils/comparison_calculator.dart',
      'lib/presentation/screens/institutional/institutional_ranking_screen.dart',
    });
  });

  test('西元的年月日不用橫線、不用 .year 直接拼、不用語系的長格式', () {
    expect(
      count(
        RegExp(
          r"yyyy-MM|formatYmd|formatDateYmd|DateFormat\.yMMMM?d|\.year\}\s*'?\s*'?[-/]",
        ),
      ),
      {
        // 這三處是查表與記住「今天看過」用的 key，不顯示
        'lib/presentation/screens/stock_detail/tabs/chip/institutional_section.dart':
            1,
        'lib/presentation/screens/today/widgets/quarterly_filing_entry.dart': 1,
        'lib/presentation/screens/today/widgets/revenue_filing_entry.dart': 1,
      },
    );
  });
}
