// 每日行情建檔時替 ETF 標產業
//
// 官方公司名冊沒有 ETF，ETF 的主檔只由每日行情建立。推薦、產業排行、熱力圖都靠
// 產業欄的「ETF」字樣排除它們。
//
// 有行情的一律標在市：停用之後又有行情的（恢復買賣的 ETF）靠這一步恢復。
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/heatmap_params.dart';
import 'package:daredevil/data/remote/finmind_client.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/data/repositories/tpex_price_source.dart';
import 'package:daredevil/data/repositories/twse_price_source.dart';
import 'package:daredevil/presentation/providers/mode_recommendation_provider.dart';

class MockTwseClient extends Mock implements TwseClient {}

class MockTpexClient extends Mock implements TpexClient {}

class MockFinMindClient extends Mock implements FinMindClient {}

void main() {
  final day = DateTime(2026, 12, 24);

  TwseDailyPrice twse(String code, String name) => TwseDailyPrice(
    date: day,
    code: code,
    name: name,
    open: 20,
    high: 21,
    low: 19,
    close: 20,
    volume: 1000000,
    change: 0.1,
  );

  TpexDailyPrice tpex(String code, String name) => TpexDailyPrice(
    date: day,
    code: code,
    name: name,
    open: 20,
    high: 21,
    low: 19,
    close: 20,
    volume: 1000000,
    change: 0.1,
  );

  test('上市 ETF 標「ETF」；公司不帶產業（留給名冊）', () {
    final entries = TwsePriceSource(client: MockTwseClient())
        .processDailyPrices([twse('0050', '元大台灣50'), twse('2330', '台積電')])
        .stockEntries;
    final bySymbol = {for (final e in entries) e.symbol.value: e};
    final label = bySymbol['0050']!.industry;
    expect(label.present ? label.value : '沒有寫', 'ETF');
    expect(bySymbol['2330']!.industry.present, isFalse, reason: '帶了就會把產業洗掉');
    expect(bySymbol['2330']!.isActive, const Value(true));
  });

  test('上櫃 ETF 標「上櫃ETF」；公司不帶產業', () {
    final entries =
        TpexPriceSource(client: MockTpexClient(), finMind: MockFinMindClient())
            .processDailyPrices([tpex('006201', '元大富櫃50'), tpex('5483', '中美晶')])
            .stockEntries;
    final bySymbol = {for (final e in entries) e.symbol.value: e};
    final label = bySymbol['006201']!.industry;
    expect(label.present ? label.value : '沒有寫', '上櫃ETF');
    expect(isEtfIndustry(label.value), isTrue);
    expect(HeatmapParams.isExcludedIndustry(label.value), isTrue);
    expect(bySymbol['5483']!.industry.present, isFalse);
    expect(bySymbol['5483']!.isActive, const Value(true));
  });
}
