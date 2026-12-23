import 'package:daredevil/core/constants/calibrated_scores/horizon.dart';
import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/domain/services/analysis_summary_service.dart';
import 'package:daredevil/domain/services/technical_indicator_service.dart';

import 'analysis_data_generators.dart';
import 'price_data_generators.dart';

/// 總評每一種行都至少出現一次的一批摘要：大盤位階、趨勢、反轉、支撐壓力的
/// 各種擺法、有沒有收盤價與當日漲跌，再加上沒有訊號與沒有分析兩種
List<SummaryData> overallLineScenarios() {
  const service = AnalysisSummaryService();
  final date = DateTime(2026, 7, 24);

  // 弱轉強＋KD 黃金交叉構成匯流；再加 KD 死亡交叉＝互相矛盾的組合
  final reasons = [
    createTestReason(reasonType: 'REVERSAL_W2S', ruleScore: 35),
    createTestReason(reasonType: 'KD_GOLDEN_CROSS', rank: 2, ruleScore: 10),
    createTestReason(reasonType: 'KD_DEATH_CROSS', rank: 3, ruleScore: -10),
  ];

  SummaryData generate({
    required bool withAnalysis,
    required bool withReasons,
    String trend = 'UP',
    String reversal = 'NONE',
    double? support,
    double? resistance,
    double? close = 100.0,
    double? change = 1.5,
    MarketStage? stage,
  }) => service.generate(
    analysis: withAnalysis
        ? createTestAnalysis(
            trendState: trend,
            reversalState: reversal,
            supportLevel: support,
            resistanceLevel: resistance,
            score: 57,
          )
        : null,
    reasons: withReasons ? reasons : [],
    latestPrice: createTestPrice(date: date, close: close),
    priceChange: change,
    institutionalHistory: [],
    revenueHistory: [],
    latestPER: null,
    horizon: Horizon.short,
    marketStage: stage,
  );

  return [
    generate(withAnalysis: false, withReasons: false),
    generate(withAnalysis: false, withReasons: true),
    for (final stage in [null, ...MarketStage.values])
      for (final trend in ['UP', 'DOWN', 'RANGE'])
        for (final reversal in ['NONE', 'W2S', 'S2W'])
          // 支撐、壓力：沒有／只有一邊／正常／支撐已跌破／壓力已站上／
          // 上檔不到下檔的 0.1 倍
          for (final levels in <(double?, double?)>[
            (null, null),
            (90.0, null),
            (null, 120.0),
            (90.0, 120.0),
            (105.0, 120.0),
            (90.0, 95.0),
            (90.0, 100.5),
          ])
            for (final close in <double?>[100.0, null])
              for (final change in <double?>[1.5, null])
                generate(
                  withAnalysis: true,
                  withReasons: true,
                  trend: trend,
                  reversal: reversal,
                  support: levels.$1,
                  resistance: levels.$2,
                  close: close,
                  change: change,
                  stage: stage,
                ),
  ];
}
