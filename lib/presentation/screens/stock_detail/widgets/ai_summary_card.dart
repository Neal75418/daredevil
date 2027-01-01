import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:daredevil/core/constants/app_routes.dart';
import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/theme/semantic_colors.dart';
import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/stock_detail_provider.dart';
import 'package:daredevil/core/constants/animations.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/stock_detail_as_of.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';
import 'package:daredevil/presentation/widgets/shimmer_loading.dart';
import 'package:daredevil/core/theme/design_tokens.dart';

/// AI 智慧分析摘要卡片
///
/// 顯示在個股詳情頁 header 與 tab bar 之間，可收合。展開或收合對每一檔都
/// 一樣，重開 App 也記得（[SettingsState.summaryExpanded]）。
class AiSummaryCard extends ConsumerStatefulWidget {
  const AiSummaryCard({super.key, required this.symbol});

  final String symbol;

  @override
  ConsumerState<AiSummaryCard> createState() => _AiSummaryCardState();
}

class _AiSummaryCardState extends ConsumerState<AiSummaryCard> {
  static const double _titleIconSize = 18;

  @override
  Widget build(BuildContext context) {
    final expanded = ref.watch(
      settingsProvider.select((s) => s.summaryExpanded),
    );
    final summary = ref.watch(
      stockDetailProvider(widget.symbol).select((s) => s.aiSummary),
    );
    final summaryDate = ref.watch(
      stockDetailProvider(widget.symbol).select((s) => s.summaryDate),
    );
    // 摘要是分析日的；頁頭價格是別天（盤中的即時報價、對齊法人退回的前一天）
    // 時才標
    final dataAsOf = DataAsOfRule.daily(
      summaryDate,
      watchStockDetailAsOf(ref, widget.symbol),
    );
    final theme = Theme.of(context);

    if (summary == null) return _buildLoadingSkeleton(theme, expanded);

    return Semantics(
      label: _buildSemanticLabel(summary, dataAsOf),
      container: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DesignTokens.spacing16,
          vertical: DesignTokens.spacing8,
        ),
        child: Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(DesignTokens.radiusLg),
            side: BorderSide(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 標題列
              _buildHeader(summary, dataAsOf, theme, expanded),

              // 內容（可收合）
              AnimatedSize(
                duration: AnimDurations.normal,
                curve: AnimCurves.breathe,
                child: expanded
                    ? _buildContent(summary, theme)
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _buildSemanticLabel(StockSummary summary, DataAsOf? dataAsOf) {
    final parts = <String>['summary.title'.tr(), ?dataAsOf?.text()];

    final sentimentLabel = switch (summary.sentiment) {
      SummarySentiment.strongBullish => 'summary.sentimentStrongBullish'.tr(),
      SummarySentiment.bullish => 'summary.sentimentBullish'.tr(),
      SummarySentiment.neutral => 'summary.sentimentNeutral'.tr(),
      SummarySentiment.bearish => 'summary.sentimentBearish'.tr(),
      SummarySentiment.strongBearish => 'summary.sentimentStrongBearish'.tr(),
    };
    parts.add(sentimentLabel);

    parts.addAll(summary.overallLines);

    if (summary.hasSignals) {
      parts.add(
        'summary.keySignalsCount'.tr(
          namedArgs: {'count': '${summary.keySignals.length}'},
        ),
      );
    }
    if (summary.hasRisks) {
      parts.add(
        'summary.riskFactorsCount'.tr(
          namedArgs: {'count': '${summary.riskFactors.length}'},
        ),
      );
    }

    return parts.join(', ');
  }

  Widget _buildLoadingSkeleton(ThemeData theme, bool expanded) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DesignTokens.spacing16,
        vertical: DesignTokens.spacing8,
      ),
      child: Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(DesignTokens.radiusLg),
          side: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Padding(
          // 跟標題列同一組內距
          padding: const EdgeInsets.symmetric(
            horizontal: DesignTokens.spacing16,
            vertical: DesignTokens.spacing12,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const ShimmerContainer(
                    width: 18,
                    height: 18,
                    borderRadius: DesignTokens.radiusXs,
                  ),
                  const SizedBox(width: DesignTokens.spacing8),
                  const ShimmerContainer(
                    width: 80,
                    height: 16,
                    borderRadius: DesignTokens.radiusXs,
                  ),
                  const SizedBox(width: DesignTokens.spacing8),
                  ShimmerContainer(
                    width: 40,
                    height: 20,
                    borderRadius: DesignTokens.radiusXs,
                    semanticLabel: 'summary.title'.tr(),
                  ),
                ],
              ),
              if (expanded) ...[
                const SizedBox(height: DesignTokens.spacing12),
                const ShimmerContainer(
                  width: double.infinity,
                  height: 14,
                  borderRadius: DesignTokens.radiusXs,
                ),
                const SizedBox(height: DesignTokens.spacing6),
                const ShimmerContainer(
                  width: 240,
                  height: 14,
                  borderRadius: DesignTokens.radiusXs,
                ),
                const SizedBox(height: DesignTokens.spacing12),
                const ShimmerContainer(
                  width: 200,
                  height: 12,
                  borderRadius: DesignTokens.radiusXs,
                ),
                const SizedBox(height: DesignTokens.spacing4),
                const ShimmerContainer(
                  width: 180,
                  height: 12,
                  borderRadius: DesignTokens.radiusXs,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    StockSummary summary,
    DataAsOf? dataAsOf,
    ThemeData theme,
    bool expanded,
  ) {
    final sentimentColor = switch (summary.sentiment) {
      SummarySentiment.strongBullish => AppTheme.upColor,
      SummarySentiment.bullish => AppTheme.upColor,
      SummarySentiment.neutral => PriceColors.flatFor(theme.brightness),
      SummarySentiment.bearish => PriceColors.downFor(theme.brightness),
      SummarySentiment.strongBearish => PriceColors.downFor(theme.brightness),
    };
    final sentimentLabel = switch (summary.sentiment) {
      SummarySentiment.strongBullish => 'summary.sentimentStrongBullish'.tr(),
      SummarySentiment.bullish => 'summary.sentimentBullish'.tr(),
      SummarySentiment.neutral => 'summary.sentimentNeutral'.tr(),
      SummarySentiment.bearish => 'summary.sentimentBearish'.tr(),
      SummarySentiment.strongBearish => 'summary.sentimentStrongBearish'.tr(),
    };

    return InkWell(
      onTap: () =>
          ref.read(settingsProvider.notifier).setSummaryExpanded(!expanded),
      borderRadius: BorderRadius.circular(DesignTokens.radiusLg),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DesignTokens.spacing16,
          vertical: DesignTokens.spacing12,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.rule,
                  size: _titleIconSize,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: DesignTokens.spacing8),
                Text(
                  'summary.title'.tr(),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: DesignTokens.spacing8),
                _Badge(
                  label: sentimentLabel,
                  color: sentimentColor,
                  textColor: PriceColors.onTintOf(
                    sentimentColor,
                    theme.brightness,
                  ),
                ),
                const SizedBox(width: DesignTokens.spacing6),
                _Badge(
                  label: _confidenceLabel(summary.confidence),
                  color: _confidenceColor(summary.confidence, theme),
                  textColor: _confidenceTextColor(summary.confidence, theme),
                ),
                const Spacer(),
                ExcludeSemantics(
                  child: Icon(
                    expanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    size: 20,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            // 跟標題文字左緣對齊
            if (dataAsOf != null)
              Padding(
                padding: const EdgeInsets.only(
                  left: _titleIconSize + DesignTokens.spacing8,
                  top: DesignTokens.spacing2,
                ),
                child: DataAsOfLabel(dataAsOf),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(StockSummary summary, ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        DesignTokens.spacing16,
        0,
        DesignTokens.spacing16,
        DesignTokens.spacing12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 總體評估：每個片段一行
          ...summary.overallLines.map(
            (line) => _buildBulletItem(
              theme,
              line,
              theme.colorScheme.onSurfaceVariant,
            ),
          ),

          // 關鍵訊號
          if (summary.hasSignals) ...[
            const SizedBox(height: DesignTokens.spacing12),
            _buildSectionTitle(
              theme,
              Icons.trending_up,
              'summary.keySignals'.tr(),
              AppTheme.upColor,
            ),
            const SizedBox(height: DesignTokens.spacing4),
            ...summary.keySignals.map(
              (s) => _buildBulletItem(theme, s, AppTheme.upColor),
            ),
          ],

          // 風險提示
          if (summary.hasRisks) ...[
            const SizedBox(height: DesignTokens.spacing12),
            _buildSectionTitle(
              theme,
              Icons.warning_amber_rounded,
              'summary.riskFactors'.tr(),
              AppTheme.warningColor,
            ),
            const SizedBox(height: DesignTokens.spacing4),
            ...summary.riskFactors.map(
              (s) => _buildBulletItem(theme, s, AppTheme.warningColor),
            ),
          ],

          // 輔助數據
          if (summary.hasSupportingData) ...[
            const SizedBox(height: DesignTokens.spacing12),
            _buildSectionTitle(
              theme,
              Icons.bar_chart,
              'summary.supportingDataTitle'.tr(),
              theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: DesignTokens.spacing4),
            ...summary.supportingData.map(
              (s) => _buildBulletItem(
                theme,
                s,
                theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],

          // 規則準確度
          _RuleAccuracySection(symbol: widget.symbol),

          // 快捷操作按鈕
          const SizedBox(height: DesignTokens.spacing12),
          _buildActionButtons(theme),

          // 免責聲明
          const SizedBox(height: DesignTokens.spacing8),
          Text(
            'summary.disclaimer'.tr(),
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons(ThemeData theme) {
    return Wrap(
      spacing: DesignTokens.spacing8,
      runSpacing: DesignTokens.spacing8,
      children: [
        _ActionChip(
          icon: Icons.notifications_outlined,
          label: 'summary.actionSetAlert'.tr(),
          onTap: () => context.push(AppRoutes.alerts),
        ),
        _ActionChip(
          icon: Icons.compare_arrows,
          label: 'summary.actionCompare'.tr(),
          onTap: () => context.push(AppRoutes.compare, extra: [widget.symbol]),
        ),
      ],
    );
  }

  Widget _buildSectionTitle(
    ThemeData theme,
    IconData icon,
    String title,
    Color color,
  ) {
    return Row(
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: DesignTokens.spacing4),
        Text(
          title,
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }

  Widget _buildBulletItem(ThemeData theme, String text, Color dotColor) {
    return Padding(
      padding: const EdgeInsets.only(
        left: DesignTokens.spacing4,
        top: DesignTokens.spacing2,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Container(
              margin: const EdgeInsets.only(top: 6),
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: dotColor.withValues(alpha: 0.7),
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: DesignTokens.spacing8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  String _confidenceLabel(AnalysisConfidence confidence) {
    return switch (confidence) {
      AnalysisConfidence.high => 'summary.confidenceHigh'.tr(),
      AnalysisConfidence.medium => 'summary.confidenceMedium'.tr(),
      AnalysisConfidence.low => 'summary.confidenceLow'.tr(),
    };
  }

  /// 信心徽章的 tint 底色。low 用 outline 而非 onSurfaceVariant——
  /// OSV 當 tint 時，OSV 文字對合成底在深色主題僅 4.47:1。
  Color _confidenceColor(AnalysisConfidence confidence, ThemeData theme) {
    return switch (confidence) {
      AnalysisConfidence.high => AppTheme.successColor,
      AnalysisConfidence.medium => AppTheme.warningColor,
      AnalysisConfidence.low => theme.colorScheme.outline,
    };
  }

  /// 信心徽章的文字色——疊色底上不得與 tint 同色（合成後 1.9~4.3:1）。
  Color _confidenceTextColor(AnalysisConfidence confidence, ThemeData theme) {
    final brightness = theme.brightness;
    return switch (confidence) {
      AnalysisConfidence.high =>
        brightness == Brightness.light
            ? QualityColors.brandOnLight
            : QualityColors.brandOnDecorative,
      AnalysisConfidence.medium => WarningColors.onTintFor(brightness),
      AnalysisConfidence.low => theme.colorScheme.onSurfaceVariant,
    };
  }
}

/// 統一的 badge 樣式（填滿背景）
class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color, this.textColor});

  final String label;
  final Color color;

  /// 疊色底上的文字色；未指定時沿用 [color]（僅限已驗證合格的呼叫端）。
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DesignTokens.spacing8,
        vertical: DesignTokens.spacing2,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(DesignTokens.radiusXs),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: textColor ?? color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ActionChip(
      avatar: Icon(icon, size: 16),
      label: Text(label, style: theme.textTheme.labelSmall),
      onPressed: onTap,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    );
  }
}

/// 規則準確度區塊
///
/// 顯示主要觸發規則的歷史命中率和平均報酬率。
class _RuleAccuracySection extends ConsumerWidget {
  const _RuleAccuracySection({required this.symbol});

  final String symbol;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accuracyAsync = ref.watch(primaryRuleAccuracySummaryProvider(symbol));
    final theme = Theme.of(context);

    return accuracyAsync.when(
      data: (summaryText) {
        if (summaryText == null) return const SizedBox.shrink();

        return Padding(
          padding: const EdgeInsets.only(top: DesignTokens.spacing12),
          child: Row(
            children: [
              Icon(
                Icons.analytics_outlined,
                size: 14,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: DesignTokens.spacing6),
              Text(
                'summary.ruleAccuracy'.tr(),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: DesignTokens.spacing8),
              Expanded(
                child: Text(
                  summaryText,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        );
      },
      loading: () => const SizedBox.shrink(),
      error: (e, s) => const SizedBox.shrink(),
    );
  }
}
