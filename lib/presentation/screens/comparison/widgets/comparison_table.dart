import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import 'package:daredevil/core/constants/rule_enums.dart';
import 'package:daredevil/core/extensions/trend_state_extension.dart';
import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/utils/number_formatter.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/presentation/providers/comparison_provider.dart';
import 'package:daredevil/presentation/screens/comparison/utils/comparison_calculator.dart';
import 'package:daredevil/core/theme/design_tokens.dart';

/// 比較表格：6 個區塊、勝出高亮、綜合判定 banner
class ComparisonTable extends StatelessWidget {
  const ComparisonTable({super.key, required this.state});

  final ComparisonState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (!state.hasEnoughToCompare) return const SizedBox.shrink();

    final sections = _buildSections(theme.brightness);

    // 計算各股票勝出區塊數（用於綜合判定）
    final winCounts = <String, int>{};
    for (final symbol in state.symbols) {
      winCounts[symbol] = 0;
    }
    for (final section in sections) {
      final sectionWinner = _sectionWinner(section);
      if (sectionWinner != null) {
        winCounts[sectionWinner] = (winCounts[sectionWinner] ?? 0) + 1;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 表格區段
        for (final section in sections) ...[
          _buildSectionHeader(theme, section),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(DesignTokens.radiusLg),
              side: BorderSide(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (final row in section.rows) _buildMetricRow(theme, row),
                ],
              ),
            ),
          ),
          const SizedBox(height: DesignTokens.spacing12),
        ],

        // 結論橫幅
        _buildVerdict(theme, winCounts),
      ],
    );
  }

  Widget _buildSectionHeader(ThemeData theme, _ComparisonSection section) {
    return Padding(
      padding: const EdgeInsets.only(
        bottom: DesignTokens.spacing8,
        top: DesignTokens.spacing4,
      ),
      child: Row(
        children: [
          Icon(section.icon, size: 16, color: theme.colorScheme.primary),
          const SizedBox(width: DesignTokens.spacing6),
          Text(
            section.title,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricRow(ThemeData theme, _MetricRow row) {
    // 找出優勝者索引
    final winnerIndex = row.higherIsBetter != null
        ? ComparisonCalculator.findWinnerIndex(
            row.numericValues,
            higherIsBetter: row.higherIsBetter!,
          )
        : null;
    // 優勝者高亮底色——Card 在淺色主題是 #FFFFFF，色盤需依主題明暗解析。
    final palette = DesignTokens.chartPaletteFor(theme);

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DesignTokens.spacing12,
        vertical: DesignTokens.spacing6,
      ),
      child: Row(
        children: [
          // 指標標籤
          SizedBox(
            width: 80,
            child: Text(
              row.label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          // 數值
          for (var i = 0; i < row.values.length; i++)
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  vertical: DesignTokens.spacing4,
                  horizontal: DesignTokens.spacing6,
                ),
                decoration: BoxDecoration(
                  color: i == winnerIndex
                      ? palette[i % palette.length].withValues(alpha: 0.1)
                      : null,
                  borderRadius: BorderRadius.circular(DesignTokens.radiusSm),
                ),
                child: _buildValue(
                  row,
                  Text(
                    row.values[i],
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: i == winnerIndex
                          ? FontWeight.w700
                          : FontWeight.normal,
                      color: row.valueColors?[i],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildValue(_MetricRow row, Text text) =>
      row.shrinkToFit ? FittedBox(fit: BoxFit.scaleDown, child: text) : text;

  Widget _buildVerdict(ThemeData theme, Map<String, int> winCounts) {
    // 找出整體優勝者
    String? winner;
    int maxWins = 0;
    bool isTie = false;

    for (final entry in winCounts.entries) {
      if (entry.value > maxWins) {
        maxWins = entry.value;
        winner = entry.key;
        isTie = false;
      } else if (entry.value == maxWins && maxWins > 0) {
        isTie = true;
      }
    }

    final verdictText = isTie || maxWins == 0
        ? 'comparison.verdictTie'.tr()
        : 'comparison.verdictWinner'.tr(
            namedArgs: {'symbol': winner ?? '', 'count': maxWins.toString()},
          );

    return Card(
      elevation: 0,
      color: theme.colorScheme.primaryContainer.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(DesignTokens.radiusLg),
      ),
      child: Padding(
        padding: const EdgeInsets.all(DesignTokens.spacing16),
        child: Row(
          children: [
            Icon(
              Icons.emoji_events,
              size: 24,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: DesignTokens.spacing12),
            Expanded(
              child: Text(
                verdictText,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==================================================
  // 區段建構
  // ==================================================

  List<_ComparisonSection> _buildSections(Brightness brightness) {
    return [
      _buildScoreTrendSection(),
      _buildPriceSection(brightness),
      _buildValuationSection(),
      _buildRevenueSection(),
      _buildInstitutionalSection(brightness),
      _buildAISection(brightness),
    ];
  }

  _ComparisonSection _buildScoreTrendSection() {
    return _ComparisonSection(
      title: 'comparison.sectionScoreTrend'.tr(),
      icon: Icons.trending_up,
      rows: [
        _MetricRow(
          label: 'comparison.metricScore'.tr(),
          // 股票比較預設顯示短線分數
          values: state.symbols.map((s) {
            final score = state.analysesMap[s]?.scoreShort;
            return score != null ? score.toInt().toString() : '-';
          }).toList(),
          numericValues: state.symbols
              .map((s) => state.analysesMap[s]?.scoreShort)
              .toList(),
          higherIsBetter: true,
        ),
        _MetricRow(
          label: 'comparison.metricTrend'.tr(),
          values: state.symbols.map((s) {
            final trend = state.analysesMap[s]?.trendState;
            return trend != null
                ? 'comparison.trendValue.${trend.trendKey}'.tr()
                : '-';
          }).toList(),
          shrinkToFit: true,
        ),
        _MetricRow(
          label: 'comparison.metricReversal'.tr(),
          values: state.symbols.map((s) {
            return switch (state.analysesMap[s]?.reversalState) {
              null => '-',
              ReversalState.w2sCode => 'comparison.reversalValue.w2s'.tr(),
              ReversalState.s2wCode => 'comparison.reversalValue.s2w'.tr(),
              _ => 'comparison.reversalValue.none'.tr(),
            };
          }).toList(),
          shrinkToFit: true,
        ),
      ],
    );
  }

  _ComparisonSection _buildPriceSection(Brightness brightness) {
    return _ComparisonSection(
      title: 'comparison.sectionPrice'.tr(),
      icon: Icons.candlestick_chart,
      rows: [
        _MetricRow(
          label: 'comparison.metricClose'.tr(),
          values: state.symbols.map((s) {
            final close = state.latestPricesMap[s]?.close;
            return close != null ? close.toStringAsFixed(2) : '-';
          }).toList(),
          shrinkToFit: true,
        ),
        _buildPriceChangeRow(brightness),
        _buildReturnRow('comparison.metricReturn1M'.tr(), 20, brightness),
        _buildReturnRow('comparison.metricReturn3M'.tr(), 60, brightness),
      ],
    );
  }

  _MetricRow _buildPriceChangeRow(Brightness brightness) {
    // 每支股票只排序一次，避免 values/numericValues/valueColors 重複排序
    final pctList = state.symbols.map((s) {
      final latest = state.latestPricesMap[s]?.close;
      final history = state.priceHistoriesMap[s];
      if (latest == null || history == null || history.length < 2) return null;
      final sorted = List<DailyPriceEntry>.from(history)
        ..sort((a, b) => a.date.compareTo(b.date));
      final prev = sorted[sorted.length - 2].close;
      if (prev == null || prev == 0) return null;
      return ((latest / prev) - 1) * 100;
    }).toList();

    // 與顯示文字同精度（1 位）捨入後再判方向，讓「0.0%」文字與中性配色一致
    final displayPct = pctList
        .map(
          (pct) => pct == null ? null : AppNumberFormat.roundForDisplay(pct, 1),
        )
        .toList();

    return _MetricRow(
      label: 'comparison.metricPriceChange'.tr(),
      values: displayPct
          .map(
            (pct) => pct != null
                ? AppNumberFormat.signedPercent(pct, decimals: 1)
                : '-',
          )
          .toList(),
      numericValues: pctList,
      higherIsBetter: true,
      valueColors: displayPct
          .map(
            (pct) => pct == null || pct == 0
                ? null
                : AppTheme.getPriceColor(pct, brightness),
          )
          .toList(),
    );
  }

  _MetricRow _buildReturnRow(
    String label,
    int tradingDays,
    Brightness brightness,
  ) {
    final results = state.symbols
        .map(
          (s) => ComparisonCalculator.calculatePriceReturn(
            state.priceHistoriesMap[s],
            tradingDays,
            brightness,
          ),
        )
        .toList();

    return _MetricRow(
      label: label,
      values: results.map((r) => r.display).toList(),
      numericValues: results.map((r) => r.numeric).toList(),
      higherIsBetter: true,
      valueColors: results.map((r) => r.color).toList(),
    );
  }

  _ComparisonSection _buildValuationSection() {
    return _ComparisonSection(
      title: 'comparison.sectionValuation'.tr(),
      icon: Icons.account_balance,
      rows: [
        _MetricRow(
          label: 'comparison.metricPE'.tr(),
          values: state.symbols.map((s) {
            final pe = state.valuationsMap[s]?.per;
            return pe != null ? pe.toStringAsFixed(1) : '-';
          }).toList(),
          numericValues: state.symbols
              .map((s) => state.valuationsMap[s]?.per)
              .toList(),
          higherIsBetter: false, // Lower P/E = better
        ),
        _MetricRow(
          label: 'comparison.metricPB'.tr(),
          values: state.symbols.map((s) {
            final pb = state.valuationsMap[s]?.pbr;
            return pb != null ? pb.toStringAsFixed(2) : '-';
          }).toList(),
          numericValues: state.symbols
              .map((s) => state.valuationsMap[s]?.pbr)
              .toList(),
          higherIsBetter: false, // Lower P/B = better
        ),
        _MetricRow(
          label: 'comparison.metricDividendYield'.tr(),
          values: state.symbols.map((s) {
            final y = state.valuationsMap[s]?.dividendYield;
            return y != null ? '${y.toStringAsFixed(1)}%' : '-';
          }).toList(),
          numericValues: state.symbols
              .map((s) => state.valuationsMap[s]?.dividendYield)
              .toList(),
          higherIsBetter: true, // Higher yield = better
        ),
      ],
    );
  }

  _ComparisonSection _buildRevenueSection() {
    return _ComparisonSection(
      title: 'comparison.sectionRevenue'.tr(),
      icon: Icons.bar_chart,
      rows: [
        _MetricRow(
          label: 'comparison.metricRevenueMoM'.tr(),
          values: state.symbols.map((s) {
            final rev = state.revenueMap[s];
            if (rev == null || rev.isEmpty) return '-';
            final mom = rev.first.momGrowth;
            return mom != null ? '${mom.toStringAsFixed(1)}%' : '-';
          }).toList(),
          numericValues: state.symbols.map((s) {
            return state.revenueMap[s]?.firstOrNull?.momGrowth;
          }).toList(),
          higherIsBetter: true,
        ),
        _MetricRow(
          label: 'comparison.metricRevenueYoY'.tr(),
          values: state.symbols.map((s) {
            final rev = state.revenueMap[s];
            if (rev == null || rev.isEmpty) return '-';
            final yoy = rev.first.yoyGrowth;
            return yoy != null ? '${yoy.toStringAsFixed(1)}%' : '-';
          }).toList(),
          numericValues: state.symbols.map((s) {
            return state.revenueMap[s]?.firstOrNull?.yoyGrowth;
          }).toList(),
          higherIsBetter: true,
        ),
        _MetricRow(
          label: 'comparison.metricLatestEPS'.tr(),
          values: state.symbols.map((s) {
            final epsList = state.epsMap[s];
            if (epsList == null || epsList.isEmpty) return '-';
            final v = epsList.first.value;
            return v != null ? v.toStringAsFixed(2) : '-';
          }).toList(),
          numericValues: state.symbols.map((s) {
            return state.epsMap[s]?.firstOrNull?.value;
          }).toList(),
          higherIsBetter: true,
        ),
      ],
    );
  }

  _ComparisonSection _buildInstitutionalSection(Brightness brightness) {
    return _ComparisonSection(
      title: 'comparison.sectionInstitutional'.tr(),
      icon: Icons.groups,
      rows: [
        _buildInstitutionalRow(
          'comparison.metricForeign5D'.tr(),
          (entry) => entry.foreignNet ?? 0,
          brightness,
        ),
        _buildInstitutionalRow(
          'comparison.metricTrust5D'.tr(),
          (entry) => entry.investmentTrustNet ?? 0,
          brightness,
        ),
        _buildInstitutionalRow(
          'comparison.metricDealer5D'.tr(),
          (entry) => entry.dealerNet ?? 0,
          brightness,
        ),
      ],
    );
  }

  _MetricRow _buildInstitutionalRow(
    String label,
    double Function(DailyInstitutionalEntry entry) getNet,
    Brightness brightness,
  ) {
    final results = state.symbols
        .map(
          (s) => ComparisonCalculator.aggregateInstitutionalNet(
            state.institutionalMap[s],
            getNet,
            brightness,
          ),
        )
        .toList();

    return _MetricRow(
      label: label,
      values: results.map((r) => r.display).toList(),
      numericValues: results.map((r) => r.numeric).toList(),
      higherIsBetter: true,
      valueColors: results.map((r) => r.color).toList(),
    );
  }

  _ComparisonSection _buildAISection(Brightness brightness) {
    return _ComparisonSection(
      title: 'comparison.sectionAI'.tr(),
      icon: Icons.rule,
      rows: [
        _MetricRow(
          label: 'comparison.metricSentiment'.tr(),
          values: state.symbols.map((s) {
            final summary = state.summariesMap[s];
            if (summary == null) return '-';
            return switch (summary.sentiment) {
              SummarySentiment.strongBullish =>
                'comparison.sentimentStrongBullish'.tr(),
              SummarySentiment.bullish => 'comparison.sentimentBullish'.tr(),
              SummarySentiment.neutral => 'comparison.sentimentNeutral'.tr(),
              SummarySentiment.bearish => 'comparison.sentimentBearish'.tr(),
              SummarySentiment.strongBearish =>
                'comparison.sentimentStrongBearish'.tr(),
            };
          }).toList(),
          numericValues: state.symbols
              .map(
                (s) => ComparisonCalculator.sentimentToNumeric(
                  state.summariesMap[s]?.sentiment,
                ),
              )
              .toList(),
          higherIsBetter: true,
          valueColors: state.symbols
              .map(
                (s) => ComparisonCalculator.sentimentToColor(
                  state.summariesMap[s]?.sentiment,
                  brightness,
                ),
              )
              .toList(),
        ),
      ],
    );
  }

  /// 計算區塊的贏家：統計各股票在該區塊贏得最多列數的那一檔。
  String? _sectionWinner(_ComparisonSection section) {
    final wins = <String, int>{};
    for (final symbol in state.symbols) {
      wins[symbol] = 0;
    }

    for (final row in section.rows) {
      if (row.higherIsBetter == null) continue;

      final bestIdx = ComparisonCalculator.findWinnerIndex(
        row.numericValues,
        higherIsBetter: row.higherIsBetter!,
      );

      if (bestIdx != null && bestIdx < state.symbols.length) {
        wins[state.symbols[bestIdx]] = (wins[state.symbols[bestIdx]] ?? 0) + 1;
      }
    }

    String? winner;
    int maxWins = 0;
    bool tie = false;
    for (final entry in wins.entries) {
      if (entry.value > maxWins) {
        maxWins = entry.value;
        winner = entry.key;
        tie = false;
      } else if (entry.value == maxWins && maxWins > 0) {
        tie = true;
      }
    }

    return tie ? null : winner;
  }
}

// ==================================================
// 資料模型
// ==================================================

class _ComparisonSection {
  const _ComparisonSection({
    required this.title,
    required this.icon,
    required this.rows,
  });

  final String title;
  final IconData icon;
  final List<_MetricRow> rows;
}

class _MetricRow {
  const _MetricRow({
    required this.label,
    required this.values,
    this.numericValues = const [],
    this.higherIsBetter,
    this.valueColors,
    this.shrinkToFit = false,
  });

  final String label;
  final List<String> values;
  final List<double?> numericValues;
  final bool? higherIsBetter;
  final List<Color?>? valueColors;

  /// 放不下時等比縮小、不折行：多檔並排的手機寬度下，股價會從數字中間、
  /// 英文的趨勢會從單字中間折斷。有空白的文字（英文的情緒標籤）靠折行，不要開
  final bool shrinkToFit;
}
