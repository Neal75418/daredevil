// 選中狀態的前景與底色：主題只改底色、沒改前景時，前景會落回 Material 預設的
// onSecondaryContainer（配實心底用的），疊在淡底上看不見。這裡量真的畫出來的顏色。
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/theme/color_contrast.dart';
import 'package:daredevil/presentation/providers/connectivity_provider.dart';
import 'package:daredevil/presentation/widgets/app_shell.dart';

import '../../helpers/widget_test_helpers.dart';

/// WCAG：文字 4.5:1、圖示與圖形 3:1
const _text = 4.5;
const _graphic = 3.0;

void main() {
  setUpAll(setupTestLocalization);

  for (final (name, theme) in [
    ('淺色', AppTheme.lightTheme),
    ('深色', AppTheme.darkTheme),
  ]) {
    group(name, () {
      Color over(Color fg, Color bg) =>
          ColorContrast.compositeOver(fg.withValues(alpha: 1), bg, fg.a);

      Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(body: Center(child: child)),
        ),
      );

      Color chipBackground(WidgetTester tester) {
        final ink = tester.widget<Ink>(
          find.descendant(of: find.byType(RawChip), matching: find.byType(Ink)),
        );
        return over(
          (ink.decoration! as ShapeDecoration).color!,
          theme.scaffoldBackgroundColor,
        );
      }

      Color textColor(WidgetTester tester, String text) => tester
          .renderObject<RenderParagraph>(
            find.descendant(
              of: find.text(text),
              matching: find.byType(RichText),
            ),
          )
          .text
          .style!
          .color!;

      Color checkmarkColor(WidgetTester tester) {
        Color? color;
        expect(
          tester.renderObject(find.byType(RawChip)),
          paints..something((method, arguments) {
            if (method != #drawPath) return false;
            final paint = arguments[1] as Paint;
            if (paint.style != PaintingStyle.stroke) return false;
            color = paint.color;
            return true;
          }),
        );
        return color!;
      }

      void expectReadable(Color fg, Color bg, double min, String what) {
        final ratio = ColorContrast.ratio(over(fg, bg), bg);
        expect(
          ratio,
          greaterThanOrEqualTo(min),
          reason: '$what 只有 ${ratio.toStringAsFixed(2)}:1',
        );
      }

      for (final (kind, chip) in [
        (
          'FilterChip',
          FilterChip(
            label: const Text('A'),
            selected: true,
            onSelected: (_) {},
            deleteIcon: const Icon(Icons.close, size: 16),
            onDeleted: () {},
          ),
        ),
        (
          'ChoiceChip',
          ChoiceChip(
            label: const Text('A'),
            selected: true,
            onSelected: (_) {},
          ),
        ),
      ]) {
        testWidgets('🚨 選中的 $kind：文字、勾、✕ 都看得清楚', (tester) async {
          await pump(tester, chip);
          await tester.pumpAndSettle();

          final bg = chipBackground(tester);
          expectReadable(textColor(tester, 'A'), bg, _text, '文字');
          expectReadable(checkmarkColor(tester), bg, _graphic, '勾');
          if (find.byIcon(Icons.close).evaluate().isNotEmpty) {
            final icon = tester.element(find.byIcon(Icons.close));
            expectReadable(IconTheme.of(icon).color!, bg, _graphic, '✕');
          }
        });
      }

      testWidgets('沒選中的篩選鈕文字看得清楚', (tester) async {
        await pump(
          tester,
          FilterChip(label: const Text('A'), onSelected: (_) {}),
        );
        expectReadable(
          textColor(tester, 'A'),
          chipBackground(tester),
          _text,
          '文字',
        );
      });

      // 畫真的 AppShell：側邊導覽的底色是它自己指定的，不是主題
      for (final (kind, size, navigation) in [
        ('底部導覽', const Size(400, 800), NavigationBar),
        ('側邊導覽', const Size(1000, 800), NavigationRail),
      ]) {
        testWidgets('🚨 $kind選中與沒選中的圖示都看得清楚', (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final router = GoRouter(
            initialLocation: '/0',
            routes: [
              StatefulShellRoute.indexedStack(
                builder: (_, _, shell) => AppShell(navigationShell: shell),
                branches: [
                  for (var i = 0; i < 5; i++)
                    StatefulShellBranch(
                      routes: [
                        GoRoute(
                          path: '/$i',
                          builder: (_, _) => const SizedBox.shrink(),
                        ),
                      ],
                    ),
                ],
              ),
            ],
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                connectivityProvider.overrideWith((_) => Stream.value(true)),
              ],
              child: MaterialApp.router(theme: theme, routerConfig: router),
            ),
          );
          await tester.pumpAndSettle();

          Finder inside(Finder finder) =>
              find.descendant(of: find.byType(navigation), matching: finder);
          final bar = over(
            tester.widget<Material>(inside(find.byType(Material)).first).color!,
            theme.scaffoldBackgroundColor,
          );
          // 第一個分頁是選中的
          final indicator = over(
            tester
                .widget<NavigationIndicator>(
                  inside(find.byType(NavigationIndicator)).first,
                )
                .color!,
            bar,
          );
          Color iconColor(IconData icon) =>
              IconTheme.of(tester.element(inside(find.byIcon(icon)))).color!;
          expectReadable(iconColor(Icons.today), indicator, _graphic, '選中');
          expectReadable(
            iconColor(Icons.search_outlined),
            bar,
            _graphic,
            '沒選中',
          );
        });
      }

      testWidgets('分段按鈕選中的文字看得清楚', (tester) async {
        await pump(
          tester,
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('A')),
              ButtonSegment(value: 1, label: Text('B')),
            ],
            selected: const {0},
            onSelectionChanged: (_) {},
          ),
        );
        await tester.pumpAndSettle();
        final segment = tester.widget<Material>(
          find
              .ancestor(of: find.text('A'), matching: find.byType(Material))
              .first,
        );
        expectReadable(
          textColor(tester, 'A'),
          over(segment.color!, theme.scaffoldBackgroundColor),
          _text,
          '文字',
        );
      });
    });
  }
}
