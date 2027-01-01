import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:daredevil/core/theme/breakpoints.dart';
import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/core/utils/responsive_helper.dart';
import 'package:daredevil/presentation/providers/connectivity_provider.dart';
import 'package:daredevil/presentation/widgets/brand_mark.dart';

/// 帶有響應式導覽的外殼 Widget
///
/// - 手機：底部導覽列（NavigationBar）
/// - 平板/桌面：側邊導覽欄（NavigationRail）
/// - 離線時顯示提示橫幅
///
/// 使用 GlobalKey 包住 [StatefulNavigationShell]，確保在底部導覽列
/// 與側邊導覽欄之間切換時 Element tree 被保留而非 unmount/remount，
/// 避免第一次點擊不響應的問題。
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  /// 確保 navigationShell 在佈局切換時被 reparent 而非重建
  final _shellKey = GlobalKey();

  void _onDestinationSelected(int index) {
    if (index != widget.navigationShell.currentIndex) {
      HapticFeedback.selectionClick();
    }
    widget.navigationShell.goBranch(
      index,
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final shouldShowRail = context.shouldShowNavigationRail;
    final isOnline = ref.watch(connectivityProvider).value ?? true;

    final shell = KeyedSubtree(key: _shellKey, child: widget.navigationShell);

    final body = shouldShowRail
        ? _buildRailLayout(context, shell)
        : _buildBottomNavLayout(context, shell);

    if (isOnline) return body;

    return Column(
      children: [
        _OfflineBanner(),
        Expanded(child: body),
      ],
    );
  }

  /// 手機佈局：底部導覽列
  Widget _buildBottomNavLayout(BuildContext context, Widget shell) {
    return Scaffold(
      body: shell,
      // 導覽列跟卡片（深色）、頁面（淺色）同色，要有線才看得出清單到哪裡為止
      bottomNavigationBar: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ),
        child: NavigationBar(
          selectedIndex: widget.navigationShell.currentIndex,
          onDestinationSelected: _onDestinationSelected,
          destinations: _buildNavigationDestinations(),
        ),
      ),
    );
  }

  /// 平板/桌面佈局：側邊導覽欄
  Widget _buildRailLayout(BuildContext context, Widget shell) {
    final theme = Theme.of(context);
    final isExtended = context.isDesktop;

    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: widget.navigationShell.currentIndex,
            onDestinationSelected: _onDestinationSelected,
            extended: isExtended,
            minWidth: Breakpoints.navigationRailWidth,
            minExtendedWidth: Breakpoints.navigationRailExtendedWidth,
            backgroundColor: theme.colorScheme.surface,
            indicatorColor: theme.colorScheme.primaryContainer,
            labelType: isExtended
                ? NavigationRailLabelType.none
                : NavigationRailLabelType.selected,
            leading: isExtended
                ? const Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: DesignTokens.spacing16,
                    ),
                    child: BrandMark(showWordmark: true),
                  )
                : const Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: DesignTokens.spacing16,
                    ),
                    child: BrandMark(size: 24),
                  ),
            destinations: _buildRailDestinations(),
          ),
          VerticalDivider(
            thickness: 1,
            width: Breakpoints.navigationRailDividerWidth,
            color: theme.colorScheme.outlineVariant,
          ),
          // 沒有底部導覽列替內容擋住平板底部的系統橫條，在這裡統一讓出來
          Expanded(
            child: SafeArea(
              left: false,
              top: false,
              right: false,
              child: shell,
            ),
          ),
        ],
      ),
    );
  }

  /// 建立底部導覽目的地
  List<NavigationDestination> _buildNavigationDestinations() {
    return [
      NavigationDestination(
        icon: const Icon(Icons.today_outlined),
        selectedIcon: const Icon(Icons.today),
        label: 'nav.today'.tr(),
      ),
      NavigationDestination(
        icon: const Icon(Icons.search_outlined),
        selectedIcon: const Icon(Icons.search),
        label: 'nav.scan'.tr(),
      ),
      NavigationDestination(
        icon: const Icon(Icons.star_outline),
        selectedIcon: const Icon(Icons.star),
        label: 'nav.watchlist'.tr(),
      ),
    ];
  }

  /// 建立側邊導覽目的地
  List<NavigationRailDestination> _buildRailDestinations() {
    return [
      NavigationRailDestination(
        icon: const Icon(Icons.today_outlined),
        selectedIcon: const Icon(Icons.today),
        label: Text('nav.today'.tr()),
      ),
      NavigationRailDestination(
        icon: const Icon(Icons.search_outlined),
        selectedIcon: const Icon(Icons.search),
        label: Text('nav.scan'.tr()),
      ),
      NavigationRailDestination(
        icon: const Icon(Icons.star_outline),
        selectedIcon: const Icon(Icons.star),
        label: Text('nav.watchlist'.tr()),
      ),
    ];
  }
}

/// 離線提示橫幅
class _OfflineBanner extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Material(
      color: theme.colorScheme.errorContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: DesignTokens.spacing16,
            vertical: DesignTokens.spacing8,
          ),
          child: Row(
            children: [
              Icon(
                Icons.cloud_off,
                size: 16,
                color: theme.colorScheme.onErrorContainer,
              ),
              const SizedBox(width: DesignTokens.spacing8),
              Expanded(
                child: Text(
                  'common.offline'.tr(),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
