import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/domain/services/update/history_catch_up.dart';
import 'package:daredevil/presentation/providers/history_catch_up_provider.dart';

/// 補齊過去資料的進度：正在補什麼、還要多久，可以暫停。
///
/// 用主題的 primaryContainer／onPrimaryContainer 配對（Material 保證對比），
/// 資訊性質、不是警示。
class HistoryCatchUpBanner extends StatelessWidget {
  const HistoryCatchUpBanner({
    super.key,
    required this.state,
    required this.onPause,
    required this.onStart,
  });

  /// [HistoryCatchUpPhase.idle] 時不要放這個元件
  final HistoryCatchUpState state;
  final VoidCallback onPause;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = theme.colorScheme.onPrimaryContainer;
    final (title, detail) = _texts();
    final button = switch (state.phase) {
      HistoryCatchUpPhase.running => ('today.catchUp.pause', onPause),
      HistoryCatchUpPhase.paused => ('today.catchUp.resume', onStart),
      HistoryCatchUpPhase.mobileData => ('today.catchUp.startNow', onStart),
      HistoryCatchUpPhase.gaveUp => ('today.catchUp.retry', onStart),
      HistoryCatchUpPhase.offline ||
      HistoryCatchUpPhase.retrying ||
      HistoryCatchUpPhase.idle => null,
    };
    final work = state.work;
    return Container(
      padding: EdgeInsets.fromLTRB(
        DesignTokens.spacing12,
        DesignTokens.spacing8,
        button == null ? DesignTokens.spacing12 : DesignTokens.spacing4,
        DesignTokens.spacing8,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(DesignTokens.radiusMd),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: DesignTokens.spacing4),
                Text(
                  detail,
                  style: theme.textTheme.bodySmall?.copyWith(color: fg),
                ),
                if (work != null && _showsProgress) ...[
                  const SizedBox(height: DesignTokens.spacing8),
                  LinearProgressIndicator(
                    value: work.fraction,
                    color: fg,
                    backgroundColor: fg.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(DesignTokens.radiusSm),
                  ),
                ],
              ],
            ),
          ),
          if (button case (final label, final onPressed))
            TextButton(
              onPressed: onPressed,
              style: TextButton.styleFrom(
                foregroundColor: fg,
                minimumSize: const Size(48, 44),
              ),
              child: Text(label.tr()),
            ),
        ],
      ),
    );
  }

  /// 暫停時也留著，看得出來停在哪
  bool get _showsProgress =>
      state.phase == HistoryCatchUpPhase.running ||
      state.phase == HistoryCatchUpPhase.paused;

  (String title, String detail) _texts() {
    final work = state.work;
    // 剩不到一分鐘也說一分鐘
    final minutes = work == null || work.timeLeft.inMinutes < 1
        ? 1
        : work.timeLeft.inMinutes;
    final timeLeft = 'today.catchUp.timeLeft'.tr(
      namedArgs: {'minutes': '$minutes'},
    );
    return switch (state.phase) {
      HistoryCatchUpPhase.running => (
        _runningTitle(),
        [
          timeLeft,
          if (_isPhone)
            'today.catchUp.keepOpen'.tr()
          else
            'today.catchUp.usable'.tr(),
          if (state.stage?.feedsScoring ?? true) 'today.catchUp.partial'.tr(),
        ].join(),
      ),
      HistoryCatchUpPhase.paused => (
        'today.catchUp.pausedTitle'.tr(),
        timeLeft,
      ),
      HistoryCatchUpPhase.mobileData => (
        'today.catchUp.mobileDataTitle'.tr(
          namedArgs: {'size': '${work?.megabytesLeft ?? 0}'},
        ),
        'today.catchUp.mobileDataHint'.tr(),
      ),
      HistoryCatchUpPhase.offline => (
        'today.catchUp.offlineTitle'.tr(),
        'today.catchUp.offlineHint'.tr(),
      ),
      HistoryCatchUpPhase.retrying => (
        'today.catchUp.retryingTitle'.tr(),
        'today.catchUp.retryingHint'.tr(
          namedArgs: {'minutes': '${ApiConfig.historyCatchUpRetryMinutes}'},
        ),
      ),
      HistoryCatchUpPhase.gaveUp || HistoryCatchUpPhase.idle => (
        'today.catchUp.gaveUpTitle'.tr(),
        'today.catchUp.gaveUpHint'.tr(),
      ),
    };
  }

  String _runningTitle() {
    final day = state.day;
    return switch (state.stage) {
      null => 'today.catchUp.starting'.tr(),
      HistoryCatchUpStage.prices when day != null => 'today.catchUp.prices'.tr(
        namedArgs: {'date': '${day.year}/${day.month}/${day.day}'},
      ),
      HistoryCatchUpStage.prices => 'today.catchUp.starting'.tr(),
      HistoryCatchUpStage.recentDividends ||
      HistoryCatchUpStage.dividends => 'today.catchUp.dividends'.tr(),
      HistoryCatchUpStage.revenue => 'today.catchUp.revenue'.tr(),
      HistoryCatchUpStage.financials => 'today.catchUp.financials'.tr(),
      HistoryCatchUpStage.indices => 'today.catchUp.indices'.tr(),
    };
  }

  /// 手機切走後 App 會被凍結，電腦不會
  bool get _isPhone =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
}
