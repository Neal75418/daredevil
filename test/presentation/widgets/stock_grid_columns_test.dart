import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/core/utils/responsive_helper.dart';
import 'package:daredevil/presentation/providers/connectivity_provider.dart';
import 'package:daredevil/presentation/widgets/app_shell.dart';

import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

/// Grid 的欄數：股票卡片用的在真的 [AppShell] 裡量，左側導覽列佔掉的寬度要
/// 扣掉，否則每格比算的窄、代號被截成「2…」。
///
/// 各頁用的是哪一種欄數，在各頁自己的測試裡驗。
void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  /// 視窗寬 [width] 時的欄數、每格寬度，與再多一欄時的每格寬度
  Future<({int columns, double cell, double nextCell})> measure(
    WidgetTester tester,
    double width,
  ) async {
    tester.view.physicalSize = Size(width, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // 測試字型每個字都是方塊、約真實字型的兩倍寬，會把導覽列撐開
    tester.platformDispatcher.textScaleFactorTestValue = 0.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    late double page;
    late int columns;
    late double padding;
    late double spacing;
    final router = GoRouter(
      initialLocation: '/0',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (_, _, shell) => AppShell(navigationShell: shell),
          branches: [
            for (var i = 0; i < 3; i++)
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: '/$i',
                    builder: (context, _) => LayoutBuilder(
                      builder: (context, constraints) {
                        page = constraints.maxWidth;
                        columns = context.stockGridColumns;
                        padding = context.responsiveHorizontalPadding;
                        spacing = context.responsiveCardSpacing;
                        return const SizedBox.expand();
                      },
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      buildProviderTestApp(
        const SizedBox.shrink(),
        router: router,
        // key 字串比中文標籤長，也會把導覽列撐開
        zhTranslations: true,
        overrides: [
          connectivityProvider.overrideWith((_) => Stream.value(true)),
        ],
      ),
    );
    await tester.pumpAndSettle();
    double cellOf(int n) => (page - padding * 2 - spacing * (n - 1)) / n;
    return (
      columns: columns,
      cell: cellOf(columns),
      nextCell: cellOf(columns + 1),
    );
  }

  testWidgets('🚨 視窗 400～2400（每 40 一個）：每格不小於卡片最小寬度，也沒有少排', (tester) async {
    for (var width = 400.0; width <= 2400; width += 40) {
      final m = await measure(tester, width);
      if (m.columns > 1) {
        expect(
          m.cell,
          greaterThanOrEqualTo(DesignTokens.stockCardMinWidth),
          reason: '視窗 $width：${m.columns} 欄，每格 ${m.cell}',
        );
      }
      if (m.columns < 4) {
        expect(
          m.nextCell,
          lessThan(DesignTokens.stockCardMinWidth),
          reason: '視窗 $width：再多一欄也放得下（每格 ${m.nextCell}）',
        );
      }
    }
  });

  testWidgets('產業總覽的欄數：不扣導覽列', (tester) async {
    for (final (width, columns) in [
      (735.0, 1),
      (740.0, 2),
      (1112.0, 2),
      (1116.0, 3),
      (1472.0, 4),
    ]) {
      tester.view.physicalSize = Size(width, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late int actual;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              actual = context.industryGridColumns;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(actual, columns, reason: '視窗 $width');
    }
  });

  testWidgets('Mac 預設視窗（800 寬）排兩欄', (tester) async {
    expect((await measure(tester, 800)).columns, 2);
  });
}
