// 支撐、壓力已被跨越時，不得沿用「距 X%」的正常寫法
//
// 「距 X%」讀起來是「還沒到」：已跌破的支撐寫成「支撐 67.0（距 1.2%）」，
// 方向剛好相反，而且偏向誘導續抱那一側。
//
// 關卡被跨越不是資料髒：AnalysisCoordinatorService 刻意把當日排除在支撐
// 壓力的計算之外（否則當日永遠無法突破，因為當日會成為新的高點），「當日
// 突破前一日算出的壓力」正是這個設計要捕捉的事件。
//
// 支撐、壓力各自一行、各自判斷有沒有被跨越。上下檔比只在收盤介於兩者之間
// 時輸出，關卡被跨越時不輸出。
//
// 百分比的分母跟著句子走：「距 X%」是收盤還要走多遠，除以收盤價；「已跌破／
// 已站上 X%」是越過關卡多少，除以關卡價。
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/calibrated_scores/horizon.dart';
import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/domain/services/analysis_summary_service.dart';

import '../../helpers/analysis_data_generators.dart';
import '../../helpers/price_data_generators.dart';

void main() {
  const service = AnalysisSummaryService();
  final date = DateTime(2026, 7, 24);

  SummaryData summaryFor({
    required double close,
    required double support,
    required double resistance,
  }) => service.generate(
    analysis: createTestAnalysis(
      trendState: 'UP',
      score: 40,
      supportLevel: support,
      resistanceLevel: resistance,
    ),
    reasons: [createTestReason(reasonType: 'ROE_EXCELLENT', ruleScore: 12)],
    latestPrice: createTestPrice(date: date, close: close),
    priceChange: 1.0,
    institutionalHistory: [],
    revenueHistory: [],
    latestPER: null,
    horizon: Horizon.short,
  );

  LocalizableString supportLine(SummaryData d) => d.overallParts.singleWhere(
    (p) => p.key.startsWith('summary.overallSupport'),
  );

  LocalizableString resistanceLine(SummaryData d) => d.overallParts.singleWhere(
    (p) => p.key.startsWith('summary.overallResistance'),
  );

  bool hasRiskReward(SummaryData d) =>
      d.overallParts.any((p) => p.key.startsWith('summary.overallRiskReward'));

  group('關卡已被跨越時不得沿用「距 X%」的正常寫法', () {
    test('🚨 壓力已被站上（close 262.0／壓力 253.0）：壓力那行換寫法，支撐那行照常', () {
      final result = summaryFor(
        close: 262.0,
        support: 224.2,
        resistance: 253.0,
      );

      expect(
        resistanceLine(result).key,
        'summary.overallResistanceCleared',
        reason: '價格已在壓力之上，不能跟「上方還有空間」寫成同一句',
      );
      expect(resistanceLine(result).namedArgs, {
        'level': '253.00',
        'dist': '3.6',
      });
      expect(supportLine(result).key, 'summary.overallSupport');
      expect(supportLine(result).namedArgs, {
        'level': '224.20',
        'dist': '14.4',
      });
    });

    test('🚨 支撐已被跌破（close 66.2／支撐 67.0）：支撐那行換寫法，壓力那行照常', () {
      final result = summaryFor(close: 66.2, support: 67.0, resistance: 74.9);

      expect(
        supportLine(result).key,
        'summary.overallSupportBroken',
        reason: '把「已破線」講成「離支撐還有 1.2%」，方向相反',
      );
      expect(supportLine(result).namedArgs, {'level': '67.00', 'dist': '1.2'});
      expect(resistanceLine(result).key, 'summary.overallResistance');
      expect(resistanceLine(result).namedArgs, {
        'level': '74.90',
        'dist': '13.1',
      });
    });

    test('🚨 關卡寫兩位小數：剛跨過關卡時，不會捨入到收盤的另一邊', () {
      // 寫一位小數會變成「收盤 23.48、壓力 23.5（已站上）」與
      // 「收盤 23.43、支撐 23.4（已跌破）」
      final cleared = summaryFor(close: 23.48, support: 20, resistance: 23.46);
      expect(resistanceLine(cleared).key, 'summary.overallResistanceCleared');
      expect(resistanceLine(cleared).namedArgs['level'], '23.46');

      final broken = summaryFor(close: 23.43, support: 23.44, resistance: 30);
      expect(supportLine(broken).key, 'summary.overallSupportBroken');
      expect(supportLine(broken).namedArgs['level'], '23.44');
    });

    test('🚨 已跨越的幅度除以關卡價，還沒到的距離除以收盤價', () {
      // 支撐 50、收盤 40：低於支撐 10 ÷ 50 = 20%（除以收盤會是 25%）
      // 壓力 60、收盤 40：還差 20 ÷ 40 = 50%（除以壓力會是 33.3%）
      final broken = summaryFor(close: 40.0, support: 50.0, resistance: 60.0);
      expect(supportLine(broken).key, 'summary.overallSupportBroken');
      expect(supportLine(broken).namedArgs['dist'], '20.0');
      expect(resistanceLine(broken).key, 'summary.overallResistance');
      expect(resistanceLine(broken).namedArgs['dist'], '50.0');

      // 壓力 50、收盤 60：高於壓力 10 ÷ 50 = 20%（除以收盤會是 16.7%）
      // 支撐 40、收盤 60：還差 20 ÷ 60 = 33.3%（除以支撐會是 50%）
      final cleared = summaryFor(close: 60.0, support: 40.0, resistance: 50.0);
      expect(resistanceLine(cleared).key, 'summary.overallResistanceCleared');
      expect(resistanceLine(cleared).namedArgs['dist'], '20.0');
      expect(supportLine(cleared).key, 'summary.overallSupport');
      expect(supportLine(cleared).namedArgs['dist'], '33.3');
    });

    test('🚨 收盤遠低於支撐時，跌破的幅度不會超過 100%', () {
      final result = summaryFor(close: 10.0, support: 50.0, resistance: 60.0);

      expect(supportLine(result).key, 'summary.overallSupportBroken');
      expect(supportLine(result).namedArgs['dist'], '80.0');
    });

    test('對照組：正常擺法各寫「距 X%」（close 146.5／支撐 139.5／壓力 153.0）', () {
      final result = summaryFor(
        close: 146.5,
        support: 139.5,
        resistance: 153.0,
      );

      expect(supportLine(result).key, 'summary.overallSupport');
      expect(supportLine(result).namedArgs, {'level': '139.50', 'dist': '4.8'});
      expect(resistanceLine(result).key, 'summary.overallResistance');
      expect(resistanceLine(result).namedArgs, {
        'level': '153.00',
        'dist': '4.4',
      });
    });

    test('支撐高於壓力、收盤夾在中間時，兩行各自標已跨越', () {
      final result = summaryFor(close: 100.0, support: 105.0, resistance: 95.0);

      expect(supportLine(result).key, 'summary.overallSupportBroken');
      expect(resistanceLine(result).key, 'summary.overallResistanceCleared');
      expect(hasRiskReward(result), isFalse);
    });

    test('對照組：關卡被跨越時不輸出上下檔比，正常擺法照常輸出', () {
      final cleared = summaryFor(
        close: 262.0,
        support: 224.2,
        resistance: 253.0,
      );
      final broken = summaryFor(close: 66.2, support: 67.0, resistance: 74.9);
      final normal = summaryFor(
        close: 146.5,
        support: 139.5,
        resistance: 153.0,
      );

      expect(hasRiskReward(cleared), isFalse, reason: '上檔空間 <= 0，倍數沒有意義');
      expect(hasRiskReward(broken), isFalse, reason: '下檔空間 <= 0，倍數沒有意義');
      expect(hasRiskReward(normal), isTrue, reason: '證明上面兩條不是把整段關掉');
    });

    // 兩側邊界都要測：只測一側時，把另一側的判準從 `< 0` 改成 `<= 0`
    // （等於關卡即誤判為跨越）不會有任何測試轉紅。
    test('邊界：價格恰好等於壓力時不算站上（距 0.0%）', () {
      final result = summaryFor(
        close: 153.0,
        support: 139.5,
        resistance: 153.0,
      );

      expect(resistanceLine(result).key, 'summary.overallResistance');
      expect(resistanceLine(result).namedArgs['dist'], '0.0');
    });

    test('邊界：價格恰好等於支撐時不算跌破（距 0.0%）', () {
      final result = summaryFor(
        close: 139.5,
        support: 139.5,
        resistance: 153.0,
      );

      expect(supportLine(result).key, 'summary.overallSupport');
      expect(supportLine(result).namedArgs['dist'], '0.0');
    });
  });
}
