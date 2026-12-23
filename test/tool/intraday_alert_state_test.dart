import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/domain/services/alert/intraday_alert_monitor.dart';

import '../../tool/intraday_alert_check.dart';

/// 心跳那一行怎麼寫。事後翻日誌先看它，「沒到價」與
/// 「證交所還沒有今天的報價」要分得出來。
void main() {
  MonitorResult result({
    int fetched = 56,
    int today = 56,
    int wanted = 56,
    int unresolvable = 0,
    List<String> errors = const [],
  }) => (
    fired: const [],
    quotesFetched: fetched,
    quotesToday: today,
    symbolsWanted: wanted,
    symbolsUnresolvable: unresolvable,
    claimInterrupted: false,
    quoteErrors: errors,
  );

  test('都是今天的報價 → 無觸價', () {
    expect(quietRoundState(result()), 'ok(無觸價,報價 56/56)');
  });

  test('🚨 一檔今天的報價都沒有 → 寫明尚無報價,不寫成無觸價', () {
    expect(
      quietRoundState(result(today: 0)),
      'ok(證交所今天尚無報價,報價 56/56,56 檔的報價不是今天的)',
    );
  });

  test('部分不是今天的 → 寫出幾檔沒有比價', () {
    expect(quietRoundState(result(today: 40)), 'ok(無觸價,報價 56/56,16 檔的報價不是今天的)');
  });

  test('沒有要查的提醒 → 不說成證交所沒有報價', () {
    expect(
      quietRoundState(result(fetched: 0, today: 0, wanted: 0)),
      'ok(無觸價,報價 0/0)',
    );
  });

  test('🚨 有檔不在主檔 → 不論有沒有今天的報價都是 PARTIAL', () {
    const suffix = ',⚠️ 2 檔不在主檔無法監控';
    expect(
      quietRoundState(result(unresolvable: 2)),
      'PARTIAL(無觸價,報價 56/56$suffix)',
    );
    expect(
      quietRoundState(result(today: 0, unresolvable: 2)),
      'PARTIAL(證交所今天尚無報價,報價 56/56,56 檔的報價不是今天的$suffix)',
    );
  });

  test('🚨 覆蓋不足、拿到的又不是今天的 → 兩件事都寫', () {
    expect(
      lowCoverageState(result(fetched: 40, today: 0, errors: ['逾時'])),
      'PARTIAL(報價僅 40/56,未達 80% 覆蓋,本輪不可信,40 檔的報價不是今天的: 逾時)',
    );
  });

  test('🚨 覆蓋不足、又有檔不在主檔 → 兩件事都寫', () {
    expect(
      lowCoverageState(result(fetched: 40, today: 40, unresolvable: 2)),
      'PARTIAL(報價僅 40/56,未達 80% 覆蓋,本輪不可信,⚠️ 2 檔不在主檔無法監控)',
    );
  });

  test('覆蓋不足但拿到的都是今天的 → 只寫覆蓋不足', () {
    expect(
      lowCoverageState(result(fetched: 40, today: 40)),
      'PARTIAL(報價僅 40/56,未達 80% 覆蓋,本輪不可信)',
    );
  });

  test('有抓取錯誤 → 寫出幾種', () {
    expect(
      quietRoundState(result(fetched: 50, today: 50, errors: ['a', 'a', 'b'])),
      'ok(無觸價,報價 50/56,抓取錯誤 2 種)',
    );
  });
}
