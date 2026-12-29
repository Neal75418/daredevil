import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/app/startup_guard.dart';

void main() {
  group('guardStartup', () {
    test('這一步做完：回 true，不畫任何東西', () async {
      final shown = <Widget>[];
      var ran = false;

      final ok = await guardStartup(
        StartupStage.prepare,
        () async => ran = true,
        show: shown.add,
      );

      expect(ok, isTrue);
      expect(ran, isTrue);
      expect(shown, isEmpty);
    });

    test('這一步失敗：回 false，畫出錯誤畫面，帶著是哪一步與原因', () async {
      final shown = <Widget>[];
      final error = StateError('boom');

      final ok = await guardStartup(
        StartupStage.database,
        () async => throw error,
        show: shown.add,
      );

      expect(ok, isFalse);
      final app = shown.single as StartupErrorApp;
      expect(app.stage, StartupStage.database);
      expect(app.error, same(error));
    });

    test('還沒到第一個 await 就拋出的也接得到', () async {
      final shown = <Widget>[];

      final ok = await guardStartup(
        StartupStage.prepare,
        () => throw const FormatException('sync'),
        show: shown.add,
      );

      expect(ok, isFalse);
      expect(shown.single, isA<StartupErrorApp>());
    });

    test('失敗時把例外與堆疊交給 onError', () async {
      final reported = <(Object, StackTrace)>[];
      final error = StateError('boom');
      final thrownAt = StackTrace.fromString('拋出的地方');

      await guardStartup(
        StartupStage.database,
        () async => Error.throwWithStackTrace(error, thrownAt),
        show: (_) {},
        onError: (e, stack) => reported.add((e, stack)),
      );

      expect(reported.single.$1, same(error));
      expect('${reported.single.$2}', contains('拋出的地方'));
    });

    test('onError 自己拋例外：錯誤畫面照樣畫', () async {
      final shown = <Widget>[];

      final ok = await guardStartup(
        StartupStage.database,
        () async => throw StateError('boom'),
        show: shown.add,
        onError: (_, _) => throw StateError('回報也失敗'),
      );

      expect(ok, isFalse);
      expect(shown.single, isA<StartupErrorApp>());
    });
  });

  group('runWithErrorReporting', () {
    test('init 準備好就呼叫 appRunner：App 開一次', () async {
      var runs = 0;

      await runWithErrorReporting(
        init: (appRunner) => appRunner(),
        run: () async => runs++,
      );

      expect(runs, 1);
    });

    test('init 還沒呼叫 appRunner 就失敗：App 照樣開起來', () async {
      var runs = 0;

      await runWithErrorReporting(
        init: (appRunner) async => throw ArgumentError('DSN 格式不對'),
        run: () async => runs++,
      );

      expect(runs, 1);
    });

    test('appRunner 跑過之後 init 才失敗：不開第二次，例外照樣往外丟', () async {
      var runs = 0;

      await expectLater(
        runWithErrorReporting(
          init: (appRunner) async {
            await appRunner();
            throw StateError('之後才壞');
          },
          run: () async => runs++,
        ),
        throwsStateError,
      );

      expect(runs, 1);
    });
  });

  // main.dart 沒辦法在測試裡跑起來，只能守住寫法：`_prepare()`、讀資料庫、
  // 載入校準表這三步各自交給 guard、失敗就停在那裡，`runApp` 排在最後
  group('lib/main.dart 的接線', () {
    // 空白與換行壓成一格再比。排版讓括號後多一格、多出結尾逗號時錨點要
    // 跟著改：那時是這裡紅，不會漏掉接線被改
    String read() => File(
      'lib/main.dart',
    ).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');

    int at(String text) {
      final source = read();
      expect(text.allMatches(source), hasLength(1), reason: text);
      return source.indexOf(text);
    }

    test('準備步驟只在 guard 裡跑，失敗就不往下', () {
      at(
        'final prepared = await guardStartup(StartupStage.prepare, () async { '
        'container = await _prepare(); }); if (!prepared) return;',
      );
      expect(
        '_prepare()'.allMatches(read()),
        hasLength(2),
        reason: '定義一處、guard 裡呼叫一處',
      );
    });

    test('啟動 Sentry 交給 runWithErrorReporting', () {
      at(
        'await runWithErrorReporting( init: (appRunner) => '
        'SentryFlutter.init((options) {',
      );
      at('}, appRunner: appRunner), run: () => _runApp(container), );');
    });

    test('不送錯誤回報時直接開 App', () {
      at(
        'if (reportsToSentry && isDisclaimerAccepted) { '
        'await runWithErrorReporting(',
      );
      at('); } else { await _runApp(container); }');
      expect(
        '_runApp(container)'.allMatches(read()),
        hasLength(2),
        reason: '兩條路各一處，沒有第三處',
      );
    });

    test('讀資料庫、載入校準表各自在 guard 裡，都過了才 runApp', () {
      final opened = at(
        'final opened = await guardStartup(StartupStage.database, () async { '
        'cached = await container.read(databaseProvider).getCachedCalibration(); '
        '}, onError: report); if (!opened) return;',
      );
      final loaded = at(
        'final loaded = await guardStartup( StartupStage.prepare, '
        '() => CalibratedScoresRegistry.instance.loadWithOverride(',
      );
      final run = at('onError: report, ); if (!loaded) return; runApp(');
      expect([opened, loaded, run], [opened, loaded, run]..sort());
      expect(
        RegExp(r'(?<![\w.])runApp\(').allMatches(read()),
        hasLength(1),
        reason: '只有 guard 都過了之後的那一個',
      );
    });
  });

  group('StartupErrorApp', () {
    const zh = Locale('zh', 'TW');
    const en = Locale('en', 'US');

    testWidgets('資料庫那一步：說資料庫打不開，列出原始錯誤', (tester) async {
      await tester.pumpWidget(
        StartupErrorApp(
          stage: StartupStage.database,
          error: Exception('file is not a database'),
          locale: zh,
        ),
      );

      expect(find.text('Daredevil 無法啟動'), findsOneWidget);
      expect(find.textContaining('資料庫打不開'), findsOneWidget);
      expect(find.textContaining('file is not a database'), findsOneWidget);
    });

    testWidgets('其他步驟：不說是資料庫的問題', (tester) async {
      await tester.pumpWidget(
        StartupErrorApp(
          stage: StartupStage.prepare,
          error: Exception('asset missing'),
          locale: zh,
        ),
      );

      expect(find.text('Daredevil 無法啟動'), findsOneWidget);
      expect(find.textContaining('資料庫'), findsNothing);
      expect(find.textContaining('asset missing'), findsOneWidget);
    });

    testWidgets('不是中文的語言：英文', (tester) async {
      await tester.pumpWidget(
        StartupErrorApp(
          stage: StartupStage.database,
          error: Exception('file is not a database'),
          locale: en,
        ),
      );

      expect(find.text("Daredevil couldn't start"), findsOneWidget);
      expect(find.textContaining('database couldn'), findsOneWidget);
      expect(find.textContaining('無法啟動'), findsNothing);
    });

    testWidgets('沒指定語言：看系統語言', (tester) async {
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);

      tester.platformDispatcher.localeTestValue = en;
      await tester.pumpWidget(
        StartupErrorApp(stage: StartupStage.prepare, error: Exception('x')),
      );
      expect(find.text("Daredevil couldn't start"), findsOneWidget);

      tester.platformDispatcher.localeTestValue = zh;
      await tester.pumpWidget(
        StartupErrorApp(
          key: UniqueKey(),
          stage: StartupStage.prepare,
          error: Exception('x'),
        ),
      );
      expect(find.text('Daredevil 無法啟動'), findsOneWidget);
    });

    for (final size in const [Size(320, 480), Size(800, 600)]) {
      testWidgets(
        '${size.width.toInt()}×${size.height.toInt()}、錯誤訊息很長：不溢位，捲得到最後',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            StartupErrorApp(
              stage: StartupStage.database,
              error: Exception('${'很長的錯誤訊息 ' * 400}結尾'),
              locale: zh,
            ),
          );

          expect(tester.takeException(), isNull);
          final message = find.byType(SelectableText);
          expect(tester.getRect(message).bottom, greaterThan(size.height));

          final scrollable = tester.state<ScrollableState>(
            find.byType(Scrollable).first,
          );
          scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
          await tester.pump();

          expect(
            tester.getRect(message).bottom,
            lessThanOrEqualTo(size.height),
          );
        },
      );
    }
  });
}
