import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/calibrated_scores/horizon.dart';
import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/domain/services/analysis_summary_service.dart';
import 'package:daredevil/domain/services/technical_indicator_service.dart';
import 'package:daredevil/presentation/mappers/summary_localizer.dart';

import '../../helpers/analysis_data_generators.dart';
import '../../helpers/price_data_generators.dart';
import '../../helpers/provider_test_helpers.dart';
import '../../helpers/summary_overall_scenarios.dart';
import '../../helpers/widget_test_helpers.dart';

/// 總評的每一行都翻譯過（載入真實的中文翻譯；翻譯寫入全域，所以獨立一檔）。
/// 沒載翻譯時 `.tr()` 回 key，分不出「翻譯過」與「直接拿 key」
void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  final copy =
      (json.decode(File('assets/translations/zh-TW.json').readAsStringSync())
              as Map<String, dynamic>)['summary']
          as Map<String, dynamic>;

  Future<void> loadTranslations(WidgetTester tester) async {
    await tester.pumpWidget(
      buildProviderTestApp(const SizedBox.shrink(), zhTranslations: true),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('總評逐行翻譯，具名參數與巢狀片段都填進去', (tester) async {
    await loadTranslations(tester);

    final summary = const SummaryLocalizer().localize(
      const SummaryData(
        overallParts: [
          LocalizableString(
            'summary.overallTrend',
            {'close': '105.0', 'change': '+5.0'},
            {'trend': LocalizableString('summary.overallTrendRange')},
          ),
          LocalizableString('summary.overallRiskReward', {'ratio': '0.4'}),
        ],
        sentiment: SummarySentiment.bullish,
      ),
    );

    expect(summary.overallLines, hasLength(2));
    for (final line in summary.overallLines) {
      expect(line, isNot(contains('summary.')), reason: '不能是沒翻譯的 key');
      expect(line, isNot(contains('{')), reason: '佔位要填掉');
    }
    expect(summary.overallLines[0], contains('105.0'));
    expect(summary.overallLines[0], contains('+5.0'));
    final nested = copy['overallTrendRange'] as String;
    expect(nested, isNotEmpty);
    expect(summary.overallLines[0], contains(nested), reason: '巢狀片段翻譯後整句放進去');
    expect(summary.overallLines[1], contains('0.4'));
  });

  testWidgets('🚨 一檔股票的總評：逐行的字', (tester) async {
    await loadTranslations(tester);

    final summary = const SummaryLocalizer().localize(
      const AnalysisSummaryService().generate(
        analysis: createTestAnalysis(
          trendState: 'RANGE',
          reversalState: 'W2S',
          supportLevel: 41.9,
          resistanceLevel: 60.6,
          score: 57,
        ).copyWith(scoreLong: 80),
        reasons: [createTestReason(reasonType: 'REVERSAL_W2S', ruleScore: 35)],
        latestPrice: createTestPrice(date: DateTime(2026, 7, 24), close: 55.2),
        priceChange: 7.39,
        institutionalHistory: [],
        revenueHistory: [],
        latestPER: null,
        horizon: Horizon.short,
        marketStage: MarketStage.bearish,
      ),
    );

    expect(summary.overallLines, [
      '大盤：加權空頭排列（收盤 < 月線 < 季線）',
      '趨勢：盤整，收盤 55.20（當日 +7.4%）',
      '反轉：弱轉強',
      '支撐：41.90（距 24.1%）',
      '壓力：60.60（距 9.8%）',
      '上檔空間約為下檔的 0.4 倍',
      '全部規則總分：60日 80、5日 57，滿分 80',
    ]);
  });

  testWidgets('🚨 每一種行都翻譯得出來：沒有剩下的 key 或沒填的佔位', (tester) async {
    await loadTranslations(tester);

    final scenarios = overallLineScenarios();
    final offenders = <String>{
      for (final scenario in scenarios)
        for (final line
            in const SummaryLocalizer().localize(scenario).overallLines)
          if (line.isEmpty ||
              line.contains('summary.') ||
              line.contains('{') ||
              line.contains('}'))
            line,
    };

    expect(scenarios.length, greaterThan(500), reason: '情境沒有產生');
    expect(offenders, isEmpty);
  });
}
