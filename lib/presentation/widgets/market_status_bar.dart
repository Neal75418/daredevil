import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/domain/services/market_status.dart';
import 'package:daredevil/presentation/providers/market_status_provider.dart';

/// 整個 App 的外框：最上方是市場狀態列，下面是所有頁面。
///
/// 放在 `MaterialApp.router` 的 `builder`，包住導覽器，所以另外開的頁面
/// （個股、熱力圖等）也看得到。狀態列吃掉頂端安全區域，下面的頁面拿掉
/// 頂端安全區域，手機上不會重複留白。
class MarketStatusFrame extends StatelessWidget {
  const MarketStatusFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      // 狀態列的文字只有一行時不會自己撐開，由外框撐滿整個寬度
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const MarketStatusBar(),
        Expanded(
          // 頁面（含對話框）的遮罩會擋掉同一個語意容器裡先畫的節點；頁面自成
          // 一個容器，螢幕閱讀器才讀得到上面的狀態列
          child: Semantics(
            container: true,
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: child,
            ),
          ),
        ),
      ],
    );
  }
}

/// 市場狀態列：開盤前／盤中／已收盤／休市，以及距開盤、收盤的時間或下個
/// 交易日（見 [MarketStatus]）。燈號與文字不用紅綠：紅綠只給股價。
class MarketStatusBar extends ConsumerWidget {
  const MarketStatusBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(marketStatusProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    // 自成一個語意節點：螢幕閱讀器的焦點框只框狀態列，文字不併進包住整個
    // App 的節點
    return Semantics(
      container: true,
      child: Material(
        color: scheme.surfaceContainer,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
          ),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DesignTokens.spacing16,
                vertical: DesignTokens.spacing4,
              ),
              // 窄螢幕加大字級時換行，不讓省略號截掉倒數：最多三行，iOS 最大的
              // 輔助使用字級在 320 寬也放得下倒數。圓點放在文字裡，換行時跟著
              // 第一行
              child: Text.rich(
                TextSpan(
                  children: [
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Padding(
                        padding: const EdgeInsets.only(
                          right: DesignTokens.spacing8,
                        ),
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: status.kind == MarketStatusKind.open
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    TextSpan(text: _label(status)),
                  ],
                ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _label(MarketStatus status) => switch (status.kind) {
    MarketStatusKind.preOpen => 'marketStatus.preOpen'.tr(
      namedArgs: {'left': _duration(status.minutesLeft!)},
    ),
    MarketStatusKind.open => 'marketStatus.open'.tr(
      namedArgs: {'left': _duration(status.minutesLeft!)},
    ),
    MarketStatusKind.afterClose => 'marketStatus.afterClose'.tr(
      namedArgs: {'day': _day(status.nextTradingDay!)},
    ),
    MarketStatusKind.holiday => 'marketStatus.holiday'.tr(
      namedArgs: {'day': _day(status.nextTradingDay!)},
    ),
  };

  static String _duration(int totalMinutes) {
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    if (hours == 0) {
      return 'marketStatus.minutes'.tr(namedArgs: {'minutes': '$minutes'});
    }
    if (minutes == 0) {
      return 'marketStatus.hours'.tr(namedArgs: {'hours': '$hours'});
    }
    return 'marketStatus.hoursMinutes'.tr(
      namedArgs: {'hours': '$hours', 'minutes': '$minutes'},
    );
  }

  static String _day(DateTime day) => 'marketStatus.day'.tr(
    namedArgs: {
      'month': '${day.month}',
      'date': '${day.day}',
      'weekday': 'marketStatus.weekday${day.weekday}'.tr(),
    },
  );
}
