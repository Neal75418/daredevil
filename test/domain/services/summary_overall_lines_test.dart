// 總評：一行一件事，只寫事實
//
// 行的順序固定：大盤、趨勢與收盤、反轉、支撐、壓力、上下檔比、總分、
// 矛盾訊號；沒有資料的那一行不出現。句尾不接判讀，匯流句只列在關鍵訊號／
// 風險提示。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/calibrated_scores/horizon.dart';
import 'package:daredevil/core/constants/rule_scores.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/domain/services/analysis_summary_service.dart';
import 'package:daredevil/domain/services/technical_indicator_service.dart';

import '../../helpers/analysis_data_generators.dart';
import '../../helpers/price_data_generators.dart';
import '../../helpers/summary_overall_scenarios.dart';

void main() {
  const service = AnalysisSummaryService();
  final date = DateTime(2026, 7, 24);

  final oneReason = [
    createTestReason(reasonType: 'ROE_EXCELLENT', ruleScore: 12),
  ];

  SummaryData summaryFor({
    required DailyAnalysisEntry? analysis,
    List<DailyReasonEntry>? reasons,
    double? close = 100.0,
    bool withPrice = true,
    double? priceChange = 1.5,
    MarketStage? marketStage,
    Horizon horizon = Horizon.short,
  }) => service.generate(
    analysis: analysis,
    reasons: reasons ?? oneReason,
    latestPrice: withPrice ? createTestPrice(date: date, close: close) : null,
    priceChange: priceChange,
    institutionalHistory: [],
    revenueHistory: [],
    latestPER: null,
    horizon: horizon,
    marketStage: marketStage,
  );

  List<String> keysOf(SummaryData d) => [for (final p in d.overallParts) p.key];

  /// 一行用到的所有 key（含巢狀片段）
  Iterable<String> allKeys(LocalizableString s) sync* {
    yield s.key;
    for (final nested in s.nestedArgs.values) {
      yield* allKeys(nested);
    }
  }

  LocalizableString lineOf(SummaryData d, String keyPrefix) =>
      d.overallParts.singleWhere((p) => p.key.startsWith(keyPrefix));

  bool hasLine(SummaryData d, String keyPrefix) =>
      d.overallParts.any((p) => p.key.startsWith(keyPrefix));

  group('行的順序與組成', () {
    test('每一種行都有時，依序各一行', () {
      final result = summaryFor(
        analysis: createTestAnalysis(
          trendState: 'UP',
          reversalState: 'W2S',
          supportLevel: 90.0,
          resistanceLevel: 120.0,
          score: 57,
        ),
        // 弱轉強＋KD 死亡交叉：互相矛盾的組合、不構成匯流
        reasons: [
          createTestReason(reasonType: 'REVERSAL_W2S', ruleScore: 35),
          createTestReason(
            reasonType: 'KD_DEATH_CROSS',
            rank: 2,
            ruleScore: -10,
          ),
        ],
        marketStage: MarketStage.bullish,
      );

      expect(result.confluenceCount, 0, reason: '這個情境不該有匯流');
      expect(keysOf(result), [
        'summary.overallMarketBullish',
        'summary.overallTrend',
        'summary.overallReversalW2S',
        'summary.overallSupport',
        'summary.overallResistance',
        'summary.overallRiskReward',
        'summary.overallScore',
        'summary.overallMixedSignals',
      ]);
    });

    test('沒有分析也沒有理由時只有一行', () {
      final result = summaryFor(analysis: null, reasons: []);

      expect(keysOf(result), ['summary.overallNoSignals']);
    });

    test('🚨 有理由但沒有分析時，不寫趨勢、支撐壓力與評分', () {
      final withMarket = summaryFor(
        analysis: null,
        marketStage: MarketStage.bearish,
      );
      final withoutMarket = summaryFor(analysis: null);

      expect(keysOf(withMarket), [
        'summary.overallMarketBearish',
      ], reason: '沒有分析就沒有趨勢與分數，不能寫成「盤整」「0 分」');
      expect(keysOf(withoutMarket), isEmpty);
    });

    test('用到的 key（含巢狀）都以 summary.overall 開頭，而且程式裡的每一個都走得到', () {
      final scenarios = overallLineScenarios();
      final used = {
        for (final scenario in scenarios)
          for (final part in scenario.overallParts) ...allKeys(part),
      };
      final source = File(
        'lib/domain/services/analysis_summary_service.dart',
      ).readAsStringSync();
      final inCode = {
        for (final m in RegExp(r"'(summary\.overall\w+)'").allMatches(source))
          m.group(1)!,
      };

      expect(scenarios.length, greaterThan(500), reason: '情境沒有產生');
      expect(
        used.where((key) => !key.startsWith('summary.overall')),
        isEmpty,
        reason: '文案守門測試只掃 overall 開頭的 key',
      );
      expect(used, inCode, reason: '這批情境要涵蓋程式裡每一個總評 key，翻譯測試靠它逐行檢查');
    });
  });

  group('趨勢那一行', () {
    const trendKeys = {
      'UP': 'summary.overallTrendUp',
      'DOWN': 'summary.overallTrendDown',
      'RANGE': 'summary.overallTrendRange',
    };

    for (final entry in trendKeys.entries) {
      test('${entry.key}：寫趨勢、收盤與帶號的當日漲跌', () {
        final line = lineOf(
          summaryFor(
            analysis: createTestAnalysis(trendState: entry.key),
            close: 55.2,
            priceChange: 7.39,
          ),
          'summary.overallTrend',
        );

        expect(line.key, 'summary.overallTrend');
        expect(line.nestedArgs['trend']!.key, entry.value);
        expect(line.namedArgs, {'close': '55.20', 'change': '+7.4'});
      });
    }

    test('🚨 沒有當日漲跌時不寫成 0.0%', () {
      final line = lineOf(
        summaryFor(
          analysis: createTestAnalysis(trendState: 'DOWN'),
          close: 55.2,
          priceChange: null,
        ),
        'summary.overallTrend',
      );

      expect(line.key, 'summary.overallTrendNoChange');
      expect(line.nestedArgs['trend']!.key, 'summary.overallTrendDown');
      expect(line.namedArgs, {'close': '55.20'}, reason: '不知道漲跌不等於沒漲沒跌');
    });

    test('🚨 收盤寫兩位小數，跟頁頭的價格相同', () {
      // 股價的升降單位到 0.01（10 元以下）與 0.05（10～50 元），一位小數會把
      // 23.45 寫成另一個數字
      for (final (close, text) in [
        (23.45, '23.45'),
        (9.96, '9.96'),
        (55.2, '55.20'),
        (1085.0, '1085.00'),
      ]) {
        final line = lineOf(
          summaryFor(analysis: createTestAnalysis(), close: close),
          'summary.overallTrend',
        );

        expect(line.namedArgs['close'], text);
      }
    });

    test('沒有收盤價時只寫趨勢', () {
      for (final result in [
        summaryFor(analysis: createTestAnalysis(), withPrice: false),
        summaryFor(analysis: createTestAnalysis(), close: null),
      ]) {
        final line = lineOf(result, 'summary.overallTrend');

        expect(line.key, 'summary.overallTrendOnly');
        expect(line.nestedArgs['trend']!.key, 'summary.overallTrendUp');
        expect(line.namedArgs, isEmpty);
      }
    });
  });

  group('匯流句不進總評', () {
    SummaryData confluent() => summaryFor(
      analysis: createTestAnalysis(reversalState: 'W2S', score: 60),
      reasons: [
        createTestReason(reasonType: 'REVERSAL_W2S', ruleScore: 35),
        createTestReason(reasonType: 'KD_GOLDEN_CROSS', rank: 2, ruleScore: 10),
      ],
    );

    test('🚨 匯流成立時總評仍寫趨勢那一行，匯流句只在關鍵訊號', () {
      final result = confluent();

      expect(result.confluenceCount, greaterThan(0), reason: '情境要有匯流');
      expect(result.keySignals.first.key, startsWith('summary.confluence'));
      expect(hasLine(result, 'summary.overallTrend'), isTrue);
      expect([
        for (final part in result.overallParts) ...allKeys(part),
      ], isNot(contains(startsWith('summary.confluence'))));
    });

    test('🚨 匯流用掉反轉訊號時，總評仍寫反轉那一行', () {
      final result = confluent();

      expect(
        result.keySignals.map((s) => s.key),
        isNot(contains('summary.reversalW2S')),
        reason: '情境要是反轉訊號已被匯流用掉',
      );
      expect(keysOf(result), contains('summary.overallReversalW2S'));
    });
  });

  group('反轉那一行', () {
    test('弱轉強、強轉弱各有一行，沒有反轉時不寫', () {
      SummaryData withReversal(String state) =>
          summaryFor(analysis: createTestAnalysis(reversalState: state));

      expect(
        keysOf(withReversal('W2S')),
        contains('summary.overallReversalW2S'),
      );
      expect(
        keysOf(withReversal('S2W')),
        contains('summary.overallReversalS2W'),
      );
      expect(hasLine(withReversal('NONE'), 'summary.overallReversal'), isFalse);
    });
  });

  group('支撐、壓力各一行', () {
    SummaryData withLevels({
      double? support,
      double? resistance,
      double? close = 100.0,
    }) => summaryFor(
      analysis: createTestAnalysis(
        supportLevel: support,
        resistanceLevel: resistance,
      ),
      close: close,
    );

    test('兩個都有：支撐在前、壓力在後，各寫價位與距離', () {
      final result = withLevels(support: 90.0, resistance: 120.0);
      final keys = keysOf(result);

      expect(
        keys.indexOf('summary.overallSupport'),
        lessThan(keys.indexOf('summary.overallResistance')),
      );
      expect(lineOf(result, 'summary.overallSupport').namedArgs, {
        'level': '90.00',
        'dist': '10.0',
      });
      expect(lineOf(result, 'summary.overallResistance').namedArgs, {
        'level': '120.00',
        'dist': '20.0',
      });
    });

    test('🚨 只有支撐時照寫支撐，不寫壓力與上下檔比', () {
      final result = withLevels(support: 90.0);

      expect(lineOf(result, 'summary.overallSupport').namedArgs, {
        'level': '90.00',
        'dist': '10.0',
      });
      expect(hasLine(result, 'summary.overallResistance'), isFalse);
      expect(hasLine(result, 'summary.overallRiskReward'), isFalse);
    });

    test('🚨 只有壓力時照寫壓力，不寫支撐與上下檔比', () {
      final result = withLevels(resistance: 120.0);

      expect(lineOf(result, 'summary.overallResistance').namedArgs, {
        'level': '120.00',
        'dist': '20.0',
      });
      expect(hasLine(result, 'summary.overallSupport'), isFalse);
      expect(hasLine(result, 'summary.overallRiskReward'), isFalse);
    });

    test('兩個都沒有時不寫', () {
      final result = withLevels();

      expect(hasLine(result, 'summary.overallSupport'), isFalse);
      expect(hasLine(result, 'summary.overallResistance'), isFalse);
    });

    test('沒有收盤價（或收盤價不是正數）時只寫價位', () {
      for (final close in <double?>[null, 0.0]) {
        final result = withLevels(
          support: 90.0,
          resistance: 120.0,
          close: close,
        );

        expect(
          lineOf(result, 'summary.overallSupport').key,
          'summary.overallSupportNoDist',
        );
        expect(lineOf(result, 'summary.overallSupport').namedArgs, {
          'level': '90.00',
        });
        expect(
          lineOf(result, 'summary.overallResistance').key,
          'summary.overallResistanceNoDist',
        );
        expect(lineOf(result, 'summary.overallResistance').namedArgs, {
          'level': '120.00',
        });
        expect(hasLine(result, 'summary.overallRiskReward'), isFalse);
      }
    });
  });

  group('上下檔比', () {
    SummaryData at(double close) => summaryFor(
      analysis: createTestAnalysis(supportLevel: 90.0, resistanceLevel: 120.0),
      close: close,
    );

    test('收盤在支撐與壓力之間時寫倍數', () {
      expect(lineOf(at(100.0), 'summary.overallRiskReward').namedArgs, {
        'ratio': '2.0',
      });
    });

    test('收盤剛好在支撐或壓力上時不寫', () {
      expect(hasLine(at(90.0), 'summary.overallRiskReward'), isFalse);
      expect(hasLine(at(120.0), 'summary.overallRiskReward'), isFalse);
    });

    test('🚨 倍數後面不接判讀：不論倍數高低，都緊接總分', () {
      for (final close in [91.0, 100.0, 119.0]) {
        final keys = keysOf(at(close));
        final i = keys.indexWhere(
          (key) => key.startsWith('summary.overallRiskReward'),
        );

        expect(i, greaterThanOrEqualTo(0));
        expect(keys[i + 1], 'summary.overallScore');
      }
    });
  });

  group('總分', () {
    test('🚨 不論幾分都是同一行：兩個總分與滿分', () {
      for (final score in [0, 14, 15, 34, 35, 44, 45, 59, 60, 69, 70, 80]) {
        final line = lineOf(
          summaryFor(analysis: createTestAnalysis(score: score.toDouble())),
          'summary.overallScore',
        );

        expect(line.key, 'summary.overallScore', reason: '$score 分');
        expect(line.namedArgs, {
          'long': '$score',
          'short': '$score',
          'max': '${RuleScores.maxScore}',
        });
      }
    });

    // 掃描頁、自選頁的卡片是 60 日的總分，比較頁是 5 日的：兩個都寫，從這三頁
    // 點進來都找得到剛才看到的數字（今日頁的只算那個模式的規則，不在這裡）
    test('🚨 60 日、5 日的總分都寫，跟摘要用哪一套權重判讀無關', () {
      final analysis = createTestAnalysis(score: 30).copyWith(scoreLong: 52);

      for (final horizon in Horizon.values) {
        final args = lineOf(
          summaryFor(analysis: analysis, horizon: horizon),
          'summary.overallScore',
        ).namedArgs;

        expect(args['long'], '52', reason: horizon.name);
        expect(args['short'], '30', reason: horizon.name);
      }
    });
  });

  group('矛盾訊號', () {
    test('有互相矛盾的訊號時排在最後一行，沒有時不寫', () {
      final conflicted = summaryFor(
        analysis: createTestAnalysis(),
        reasons: [
          createTestReason(reasonType: 'REVERSAL_W2S', ruleScore: 35),
          createTestReason(
            reasonType: 'KD_DEATH_CROSS',
            rank: 2,
            ruleScore: -10,
          ),
        ],
      );
      final plain = summaryFor(analysis: createTestAnalysis());

      expect(conflicted.hasConflict, isTrue);
      expect(keysOf(conflicted).last, 'summary.overallMixedSignals');
      expect(plain.hasConflict, isFalse);
      expect(hasLine(plain, 'summary.overallMixedSignals'), isFalse);
    });

    test('🚨 偏多、偏空的理由都有，但不是那幾組矛盾組合時不寫', () {
      final result = summaryFor(
        analysis: createTestAnalysis(),
        reasons: [
          createTestReason(reasonType: 'TECH_BREAKOUT', ruleScore: 25),
          createTestReason(
            reasonType: 'KD_DEATH_CROSS',
            rank: 2,
            ruleScore: -10,
          ),
        ],
      );

      expect(result.keySignals, isNotEmpty);
      expect(result.riskFactors, isNotEmpty);
      expect(hasLine(result, 'summary.overallMixedSignals'), isFalse);
    });

    test('沒有分析時照寫（矛盾看的是理由，不是分析）', () {
      final result = summaryFor(
        analysis: null,
        reasons: [
          createTestReason(reasonType: 'REVERSAL_W2S', ruleScore: 35),
          createTestReason(
            reasonType: 'KD_DEATH_CROSS',
            rank: 2,
            ruleScore: -10,
          ),
        ],
      );

      expect(keysOf(result), ['summary.overallMixedSignals']);
    });
  });
}
