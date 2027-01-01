import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/theme/app_theme.dart';

import '../../helpers/phone_layout_helpers.dart';
import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

/// 分頁的內容不能跑到底部導覽列或系統橫條後面：股票代號會跟「今日」「掃描」
/// 疊在一起，捲到底的最後一檔也露不出來。
void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  /// 分頁整頁塗成 [page] 時，導覽列那一塊畫出來的像素
  Future<List<int>> barPixels(
    WidgetTester tester,
    Brightness brightness,
    Color page,
  ) async {
    applyPhoneScenario(tester, phoneScenarios.last);
    const key = Key('screen');
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: buildProviderTestApp(
          inPhoneShell(ColoredBox(color: page, child: const SizedBox.expand())),
          brightness: brightness,
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));

    final bar = tester.getRect(find.byType(NavigationBar));
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    return (await tester.runAsync(() async {
      final image = await boundary.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final bytes = data!.buffer.asUint8List();
      final rowBytes = image.width * 4;
      final pixels = bytes.sublist(
        bar.top.ceil() * rowBytes,
        bar.bottom.floor() * rowBytes,
      );
      image.dispose();
      return pixels;
    }))!;
  }

  const tablet = PhoneScenario(
    '平板 744×1133',
    Size(744, 1133),
    dpr: 2,
    textScale: 1.0,
    paddingTop: 24,
    paddingBottom: 20,
  );
  for (final device in [...normalTextPhones, tablet]) {
    testWidgets('🚨 $device：分頁的範圍停在導覽列、系統橫條上緣', (tester) async {
      applyPhoneScenario(tester, device);
      late double inset;
      await tester.pumpWidget(
        buildProviderTestApp(
          inPhoneShell(
            Builder(
              builder: (context) {
                inset = MediaQuery.paddingOf(context).bottom;
                return const SizedBox.expand(key: Key('tab'));
              },
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      final bar = find.byType(NavigationBar);
      expect(bar, device == tablet ? findsNothing : findsOneWidget);
      expect(
        tester.getRect(find.byKey(const Key('tab'))).bottom,
        device == tablet
            ? device.size.height - device.paddingBottom
            : tester.getRect(bar).top,
      );
      expect(inset, 0, reason: '已經讓出來了，分頁自己不用再留一次');
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('🚨 導覽列不透出後面的內容（${brightness.name}）', (tester) async {
      final onBlack = await barPixels(tester, brightness, Colors.black);
      await tester.pumpWidget(const SizedBox());
      final onWhite = await barPixels(tester, brightness, Colors.white);

      expect(onBlack, isNotEmpty);
      var different = 0;
      for (var i = 0; i < onBlack.length; i += 4) {
        if (onBlack[i] != onWhite[i]) different++;
      }
      expect(different, 0, reason: '跟著後面內容變色的像素數');
    });
  }

  // 導覽列跟卡片（深色）、頁面（淺色）同色，少了線看不出清單到哪裡為止
  for (final brightness in Brightness.values) {
    testWidgets('導覽列上緣有一條線（${brightness.name}）', (tester) async {
      final pixels = await barPixels(tester, brightness, Colors.black);
      final width = phoneScenarios.last.size.width.round();
      Color row(int y) => Color.fromARGB(
        255,
        pixels[y * width * 4],
        pixels[y * width * 4 + 1],
        pixels[y * width * 4 + 2],
      );

      final theme = brightness == Brightness.light
          ? AppTheme.lightTheme
          : AppTheme.darkTheme;
      expect(row(0), theme.colorScheme.outlineVariant);
      expect(row(1), theme.navigationBarTheme.backgroundColor);
    });
  }

  test('導覽列的底色不透明', () {
    for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
      expect(theme.navigationBarTheme.backgroundColor!.a, 1);
    }
  });
}
