import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/presentation/mappers/summary_localizer.dart';

void main() {
  const localizer = SummaryLocalizer();

  /// Without full EasyLocalization widget context, `.tr()` returns the raw key.
  /// This is fine for verifying structural mapping and recursive resolution.
  /// Localization warnings are suppressed by flutter_test_config.dart.

  group('SummaryLocalizer.localize', () {
    test('map all SummaryData fields to StockSummary', () {
      const data = SummaryData(
        overallParts: [LocalizableString('summary.overallNoSignals')],
        keySignals: [LocalizableString('summary.netBuy')],
        riskFactors: [LocalizableString('summary.highPledge')],
        supportingData: [LocalizableString('summary.netNeutral')],
        sentiment: SummarySentiment.bullish,
        confidence: AnalysisConfidence.high,
        hasConflict: true,
        confluenceCount: 3,
      );

      final result = localizer.localize(data);

      expect(result.sentiment, SummarySentiment.bullish);
      expect(result.confidence, AnalysisConfidence.high);
      expect(result.hasConflict, isTrue);
      expect(result.confluenceCount, 3);
      // .tr() returns raw key without i18n context → verify key is present
      expect(result.overallLines, ['summary.overallNoSignals']);
      expect(result.keySignals, hasLength(1));
      expect(result.riskFactors, hasLength(1));
      expect(result.supportingData, hasLength(1));
    });

    test('overallParts 一個片段一行、照原順序', () {
      const data = SummaryData(
        overallParts: [
          LocalizableString('partA'),
          LocalizableString('partB'),
          LocalizableString('partC'),
        ],
        sentiment: SummarySentiment.neutral,
      );

      final result = localizer.localize(data);

      expect(result.overallLines, ['partA', 'partB', 'partC']);
    });

    test('handle empty lists gracefully', () {
      const data = SummaryData(
        overallParts: [LocalizableString('summary.overallNoSignals')],
        keySignals: [],
        riskFactors: [],
        supportingData: [],
        sentiment: SummarySentiment.neutral,
      );

      final result = localizer.localize(data);

      expect(result.keySignals, isEmpty);
      expect(result.riskFactors, isEmpty);
      expect(result.supportingData, isEmpty);
      expect(result.hasSignals, isFalse);
      expect(result.hasRisks, isFalse);
      expect(result.hasSupportingData, isFalse);
    });

    test('preserve default values', () {
      const data = SummaryData(
        overallParts: [LocalizableString('summary.overallNoSignals')],
        sentiment: SummarySentiment.neutral,
      );

      final result = localizer.localize(data);

      expect(result.confidence, AnalysisConfidence.medium);
      expect(result.hasConflict, isFalse);
      expect(result.confluenceCount, 0);
    });
  });

  group('Recursive _resolve via nestedArgs', () {
    test('resolve simple key without args', () {
      const data = SummaryData(
        overallParts: [LocalizableString('summary.overallNoSignals')],
        keySignals: [LocalizableString('summary.overallNoSignals')],
        sentiment: SummarySentiment.neutral,
      );

      final result = localizer.localize(data);

      // Without i18n context, .tr() returns key → "summary.overallNoSignals"
      expect(result.keySignals.first, isNotEmpty);
    });

    test('pass namedArgs to tr()', () {
      const data = SummaryData(
        overallParts: [
          LocalizableString('summary.overallSupport', {
            'level': '115.0',
            'dist': '4.6',
          }),
        ],
        sentiment: SummarySentiment.bullish,
      );

      final result = localizer.localize(data);

      // Key is resolved (even without actual translation, .tr() is called)
      expect(result.overallLines, ['summary.overallSupport']);
    });

    test('resolve nestedArgs recursively before parent', () {
      // Simulates: institutionalFlow with nested foreign/trust keys
      const nested = LocalizableString('summary.institutionalFlow', {}, {
        'foreign': LocalizableString('summary.netBuy', {'lots': '5,000'}),
        'trust': LocalizableString('summary.netSell', {'lots': '2,000'}),
      });

      const data = SummaryData(
        overallParts: [LocalizableString('summary.overallNoSignals')],
        supportingData: [nested],
        sentiment: SummarySentiment.neutral,
      );

      final result = localizer.localize(data);

      // The nested keys are resolved first, then injected as namedArgs
      // Verifies no crash and proper resolution chain
      expect(result.supportingData, hasLength(1));
      expect(result.supportingData.first, isNotEmpty);
    });

    test('resolve nested args (overallTrend)', () {
      // Simulates: overallTrend with nested trend label
      const nested = LocalizableString(
        'summary.overallTrend',
        {'close': '105.0', 'change': '+5.0'},
        {'trend': LocalizableString('summary.overallTrendUp')},
      );

      const data = SummaryData(
        overallParts: [nested],
        sentiment: SummarySentiment.bullish,
      );

      final result = localizer.localize(data);

      expect(result.overallLines, ['summary.overallTrend']);
    });

    test('handle mixed namedArgs and nestedArgs', () {
      // Parent has both regular namedArgs and nestedArgs
      const nested = LocalizableString(
        'summary.overallTrend',
        {'close': '100.0', 'change': '-2.0'},
        {'trend': LocalizableString('summary.overallTrendDown')},
      );

      const data = SummaryData(
        overallParts: [nested],
        sentiment: SummarySentiment.bearish,
      );

      final result = localizer.localize(data);

      // namedArgs {'close','change'} + nestedArgs {'trend'} merged
      expect(result.overallLines, ['summary.overallTrend']);
    });
  });

  group('Multiple overallParts', () {
    test('trend + support parts 各一行', () {
      const data = SummaryData(
        overallParts: [
          LocalizableString(
            'summary.overallTrend',
            {'close': '120.5', 'change': '+3.5'},
            {'trend': LocalizableString('summary.overallTrendUp')},
          ),
          LocalizableString('summary.overallSupportNoDist', {'level': '115.0'}),
        ],
        sentiment: SummarySentiment.bullish,
      );

      final result = localizer.localize(data);

      expect(result.overallLines, [
        'summary.overallTrend',
        'summary.overallSupportNoDist',
      ]);
    });

    test('trend + resistance + score 各一行', () {
      const data = SummaryData(
        overallParts: [
          LocalizableString(
            'summary.overallTrend',
            {'close': '105.0', 'change': '+5.0'},
            {'trend': LocalizableString('summary.overallTrendUp')},
          ),
          LocalizableString('summary.overallResistanceNoDist', {
            'level': '110.0',
          }),
          LocalizableString('summary.overallScore', {
            'long': '75',
            'short': '60',
            'max': '80',
          }),
        ],
        sentiment: SummarySentiment.bullish,
        confidence: AnalysisConfidence.high,
        confluenceCount: 2,
      );

      final result = localizer.localize(data);

      expect(result.overallLines, [
        'summary.overallTrend',
        'summary.overallResistanceNoDist',
        'summary.overallScore',
      ]);
      expect(result.confidence, AnalysisConfidence.high);
      expect(result.confluenceCount, 2);
    });
  });
}
