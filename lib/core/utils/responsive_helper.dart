import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:daredevil/core/theme/breakpoints.dart';
import 'package:daredevil/core/theme/design_tokens.dart';

/// BuildContext 響應式擴展
///
/// 提供便捷的方法來判斷設備類型和取得響應式值。
///
/// 使用範例：
/// ```dart
/// // 判斷設備類型
/// if (context.deviceType == DeviceType.mobile) { ... }
/// if (context.isDesktop) { ... }
///
/// // 根據設備類型返回不同值
/// final padding = context.responsive(
///   mobile: 16.0,
///   tablet: 24.0,
///   desktop: 32.0,
/// );
/// ```
extension ResponsiveHelper on BuildContext {
  /// 螢幕寬度
  double get screenWidth => MediaQuery.sizeOf(this).width;

  /// 設備類型
  DeviceType get deviceType {
    final width = screenWidth;
    if (width < Breakpoints.mobile) return DeviceType.mobile;
    if (width < Breakpoints.tablet) return DeviceType.tablet;
    return DeviceType.desktop;
  }

  /// 是否為桌面
  bool get isDesktop => deviceType == DeviceType.desktop;

  /// 是否應顯示 NavigationRail（側邊導航）
  bool get shouldShowNavigationRail =>
      screenWidth >= Breakpoints.navigationRailBreakpoint;

  /// 根據設備類型返回對應值
  ///
  /// [mobile] 手機時的值（必填）
  /// [tablet] 平板時的值（可選，預設使用 mobile）
  /// [desktop] 桌面時的值（可選，預設使用 tablet 或 mobile）
  T responsive<T>({required T mobile, T? tablet, T? desktop}) {
    return switch (deviceType) {
      DeviceType.desktop => desktop ?? tablet ?? mobile,
      DeviceType.tablet => tablet ?? mobile,
      DeviceType.mobile => mobile,
    };
  }

  /// 響應式水平邊距
  double get responsiveHorizontalPadding {
    return responsive(mobile: 16.0, tablet: 24.0, desktop: 32.0);
  }

  /// 響應式卡片間距
  double get responsiveCardSpacing {
    return responsive(mobile: 8.0, tablet: 12.0, desktop: 16.0);
  }

  /// 清單底部留給右下角新增按鈕的高度，捲到底時最後一筆在按鈕上面。按鈕會避開
  /// 畫面底部的系統保留區（iPhone 的橫條），這裡跟著加
  double get addButtonClearance =>
      DesignTokens.addButtonClearance + MediaQuery.paddingOf(this).bottom;

  /// 左側導覽列（含分隔線）佔掉的寬度；沒有導覽列時是 0
  double get _navigationRailSpace {
    if (!shouldShowNavigationRail) return 0;
    return Breakpoints.navigationRailDividerWidth +
        (isDesktop
            ? Breakpoints.navigationRailExtendedWidth
            : Breakpoints.navigationRailWidth);
  }

  /// 股票卡片 Grid 的欄數：給有導覽列的主要分頁（今日、掃描、自選）用
  int get stockGridColumns => _gridColumns(
    pageWidth: screenWidth - _navigationRailSpace,
    minItemWidth: DesignTokens.stockCardMinWidth,
  );

  /// 產業總覽 Grid 的欄數：全螢幕頁面，旁邊沒有導覽列
  int get industryGridColumns => _gridColumns(
    pageWidth: screenWidth,
    minItemWidth: DesignTokens.industryTileMinWidth,
  );

  /// 每格不小於 [minItemWidth] 時，[pageWidth] 排得下幾欄（1～4）
  int _gridColumns({required double pageWidth, required double minItemWidth}) {
    final spacing = responsiveCardSpacing;
    final availableWidth = pageWidth - (responsiveHorizontalPadding * 2);

    // 公式：(可用寬度 + 間距) / (最小寬度 + 間距)
    final maxColumns = ((availableWidth + spacing) / (minItemWidth + spacing))
        .floor();

    // 限制在 1-4 欄之間
    return math.max(1, math.min(maxColumns, 4));
  }
}
