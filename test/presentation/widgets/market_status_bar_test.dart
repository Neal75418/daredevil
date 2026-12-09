import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/widgets/market_status_bar.dart';

import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

class _FixedClock implements AppClock {
  const _FixedClock(this.value);
  final DateTime value;
  @override
  DateTime now() => value;
}

final _barText = find.descendant(
  of: find.byType(MarketStatusBar),
  matching: find.byType(Text),
);

/// 狀態列的文字（不含圓點的佔位字元）
String barText(WidgetTester tester) {
  final text = tester.widget<Text>(_barText);
  return text.data ?? text.textSpan!.toPlainText(includePlaceholders: false);
}

final _dot = find.descendant(
  of: find.byType(MarketStatusBar),
  matching: find.byWidgetPredicate(
    (w) =>
        w is Container &&
        w.decoration is BoxDecoration &&
        (w.decoration! as BoxDecoration).shape == BoxShape.circle,
  ),
);

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  Future<void> pumpBar(
    WidgetTester tester,
    DateTime now, {
    bool english = false,
  }) async {
    await tester.pumpWidget(
      buildProviderTestApp(
        const MarketStatusBar(),
        zhTranslations: !english,
        enTranslations: english,
        overrides: [appClockProvider.overrideWithValue(_FixedClock(now))],
      ),
    );
    await tester.pumpAndSettle();
  }

  // 2026-12-09 週三、12/10 週四、12/12 週六、12/14 週一
  group('中文', () {
    final cases = <String, (DateTime, String)>{
      '開盤前，小時與分': (DateTime(2026, 12, 9, 7, 37), '開盤前 · 距開盤 1 小時 23 分'),
      '開盤前，整小時': (DateTime(2026, 12, 9, 8), '開盤前 · 距開盤 1 小時'),
      '開盤前，不到一小時': (DateTime(2026, 12, 9, 8, 55), '開盤前 · 距開盤 5 分'),
      '盤中': (DateTime(2026, 12, 9, 13), '盤中 · 距收盤 30 分'),
      '已收盤': (DateTime(2026, 12, 9, 14), '已收盤 · 下個交易日 12/10（四）'),
      '休市': (DateTime(2026, 12, 12, 10), '休市 · 下個交易日 12/14（一）'),
    };
    for (final MapEntry(key: name, value: (now, text)) in cases.entries) {
      testWidgets(name, (tester) async {
        await pumpBar(tester, now);
        expect(barText(tester), text);
      });
    }
  });

  // 測試字型每個字都是字級見方的方塊：2 倍要兩行、3 倍要三行
  for (final (scale, lines) in [(2.0, 2), (3.0, 3)]) {
    testWidgets('窄螢幕加大字級（$scale 倍）時換成 $lines 行，不截掉倒數', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await pumpBar(tester, DateTime(2026, 12, 9, 7, 37));

      expect(barText(tester), '開盤前 · 距開盤 1 小時 23 分');
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byType(MarketStatusBar),
          matching: find.byType(RichText),
        ),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      // 單行高度是字級 12 × 行高 4/3 × 倍數
      expect(
        paragraph.size.height,
        closeTo(16 * scale * lines, 0.5),
        reason: '要真的換成 $lines 行',
      );
      // 換行時圓點在第一行正中，不落在整段中間
      final paragraphRect = tester.getRect(_barText);
      expect(
        tester.getCenter(_dot).dy,
        closeTo(paragraphRect.top + paragraphRect.height / lines / 2, 1),
      );
    });
  }

  group('英文', () {
    testWidgets('開盤前', (tester) async {
      await pumpBar(tester, DateTime(2026, 12, 9, 7, 37), english: true);
      expect(barText(tester), 'Pre-open · opens in 1h 23m');
    });

    testWidgets('盤中', (tester) async {
      await pumpBar(tester, DateTime(2026, 12, 9, 12), english: true);
      expect(barText(tester), 'Market open · closes in 1h 30m');
    });

    testWidgets('已收盤', (tester) async {
      await pumpBar(tester, DateTime(2026, 12, 9, 14), english: true);
      expect(barText(tester), 'Closed · next session Thu 12/10');
    });

    testWidgets('休市', (tester) async {
      await pumpBar(tester, DateTime(2026, 12, 12, 10), english: true);
      expect(barText(tester), 'Market holiday · next session Mon 12/14');
    });
  });

  test('星期一到日的字串兩個語系都有（動態組 key，字面比對的守門抓不到）', () {
    for (final locale in ['zh-TW', 'en']) {
      final json =
          jsonDecode(
                File('assets/translations/$locale.json').readAsStringSync(),
              )
              as Map<String, dynamic>;
      final section = json['marketStatus'] as Map<String, dynamic>?;
      for (var weekday = 1; weekday <= 7; weekday++) {
        expect(
          section,
          contains('weekday$weekday'),
          reason: '$locale 缺 marketStatus.weekday$weekday',
        );
      }
    }
  });

  test('main.dart 的 MaterialApp.router 用 MarketStatusFrame 包住導覽器', () {
    // DaredevilApp 依賴整套 provider 與全域 router，測試裡建不起來；改讀原始碼
    // 確認接線還在（拿掉就只剩下面的外框測試，App 實際上看不到狀態列）
    expect(
      File('lib/main.dart').readAsStringSync(),
      matches(
        RegExp(r'builder:\s*\(context,\s*child\)\s*=>\s*MarketStatusFrame\('),
      ),
    );
  });

  group('MarketStatusFrame（App 最外層）', () {
    GoRouter twoPages() => GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: TextButton(
              onPressed: () => context.push('/detail'),
              child: const Text('go'),
            ),
          ),
        ),
        GoRoute(
          path: '/detail',
          builder: (context, _) => Scaffold(
            body: Builder(
              builder: (context) =>
                  Text('detail top ${MediaQuery.paddingOf(context).top}'),
            ),
          ),
        ),
      ],
    );

    Widget app(GoRouter router) => ProviderScope(
      overrides: [
        appClockProvider.overrideWithValue(
          _FixedClock(DateTime(2026, 12, 9, 10)),
        ),
      ],
      child: MediaQuery(
        data: const MediaQueryData(padding: EdgeInsets.only(top: 24)),
        child: MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => MarketStatusFrame(child: child!),
        ),
      ),
    );

    testWidgets('另外開的頁面也看得到狀態列', (tester) async {
      final router = twoPages();
      await tester.pumpWidget(app(router));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();

      expect(router.state.matchedLocation, '/detail');
      expect(find.byType(MarketStatusBar), findsOneWidget);
    });

    testWidgets('狀態列吃掉頂端安全區域，下方頁面不再重複留白', (tester) async {
      final router = twoPages();
      await tester.pumpWidget(app(router));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();

      expect(find.text('detail top 0.0'), findsOneWidget);
      final bar = tester.getRect(find.byType(MarketStatusBar));
      final text = tester.getRect(_barText);
      expect(text.top - bar.top, greaterThanOrEqualTo(24));
    });

    testWidgets('狀態列撐滿整個寬度（文字只有一行時也是）', (tester) async {
      await tester.pumpWidget(app(twoPages()));

      final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
      // 前提：文字放成一行也比可用寬度窄（換成兩行時段落本來就會撐到最寬）
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byType(MarketStatusBar),
          matching: find.byType(RichText),
        ),
      );
      expect(
        paragraph.getMaxIntrinsicWidth(double.infinity),
        lessThan(screen.width - 2 * DesignTokens.spacing16),
      );
      final bar = tester.getRect(find.byType(MarketStatusBar));
      expect(bar.left, 0);
      expect(bar.width, screen.width);
    });

    testWidgets('螢幕閱讀器讀得到狀態列（頁面與對話框的語意不會把它擋掉）', (tester) async {
      final semantics = tester.ensureSemantics();
      final router = twoPages();
      await tester.pumpWidget(app(router));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();

      final label = barText(tester);
      expect(find.bySemanticsLabel(label), findsOneWidget);
      // 文字掛在狀態列自己的語意節點上，不是包住整個 App 的那一個（焦點框
      // 只框狀態列）
      final node = tester.getSemantics(find.byType(MarketStatusBar));
      expect(node.label, label);
      expect(node.rect.size, tester.getSize(find.byType(MarketStatusBar)));

      showDialog<void>(
        context: tester.element(find.textContaining('detail top')),
        builder: (_) => const AlertDialog(content: Text('dialog')),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(label), findsOneWidget);
      semantics.dispose();
    });
  });
}
