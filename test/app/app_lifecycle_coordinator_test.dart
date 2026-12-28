import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/app/app_lifecycle_coordinator.dart';

/// App 生命週期的副作用集中在這裡測：這段曾在 macOS 上失效——
/// 只綁 paused，而 macOS 不會進 paused，回前景就不重載。
void main() {
  final t0 = DateTime(2026, 9, 25, 9);
  late List<String> calls;
  late AppLifecycleCoordinator c;

  setUp(() {
    calls = [];
    c = AppLifecycleCoordinator(
      staleAfter: const Duration(minutes: 30),
      reload: () => calls.add('reload'),
      onPaused: () => calls.add('stop'),
      onResumedFromPause: () => calls.add('start'),
      closeDatabase: () async => calls.add('close'),
    );
  });

  void go(AppLifecycleState s, [Duration after = Duration.zero]) =>
      c.onStateChanged(s, t0.add(after));

  group('macOS（沒有 paused）', () {
    test('🚨 失焦超過門檻後回來 → 重載', () {
      go(AppLifecycleState.inactive);
      go(AppLifecycleState.resumed, const Duration(minutes: 31));
      expect(calls, contains('reload'));
    });

    test('只是失焦（仍可見）→ 不停盤中輪詢', () {
      go(AppLifecycleState.inactive);
      expect(calls, isEmpty);
    });
  });

  group('手機', () {
    test('退背景 → 停盤中輪詢；回來重新啟動', () {
      go(AppLifecycleState.inactive);
      go(AppLifecycleState.hidden);
      go(AppLifecycleState.paused);
      expect(calls, ['stop']);

      calls.clear();
      go(AppLifecycleState.resumed, const Duration(minutes: 5));
      expect(calls, ['start'], reason: '未滿門檻不重載，但輪詢要恢復');

      calls.clear();
      go(AppLifecycleState.inactive, const Duration(minutes: 6));
      go(AppLifecycleState.resumed, const Duration(minutes: 6));
      expect(calls, isEmpty, reason: '只有退過背景的那次要恢復');
    });

    test('拉下通知列又收回（inactive↔resumed）→ 不重啟盤中輪詢', () {
      go(AppLifecycleState.inactive);
      go(AppLifecycleState.resumed, const Duration(minutes: 1));
      expect(calls, isEmpty);
    });

    test('退背景超過門檻回來 → 重載且重啟輪詢', () {
      go(AppLifecycleState.paused);
      calls.clear();
      go(AppLifecycleState.resumed, const Duration(minutes: 45));
      expect(calls, containsAll(['reload', 'start']));
    });
  });

  group('即時報價可見性', () {
    late List<bool> visible;

    setUp(() {
      visible = [];
      c = AppLifecycleCoordinator(
        staleAfter: const Duration(minutes: 30),
        reload: () {},
        onPaused: () {},
        onResumedFromPause: () {},
        closeDatabase: () async {},
        onAppVisibilityChanged: visible.add,
      );
    });

    test('resumed、inactive 看得到;hidden、paused、detached 看不到', () {
      for (final (state, expected) in const [
        (AppLifecycleState.resumed, true),
        (AppLifecycleState.inactive, true),
        (AppLifecycleState.hidden, false),
        (AppLifecycleState.paused, false),
        (AppLifecycleState.detached, false),
      ]) {
        visible.clear();
        go(state);
        expect(visible, [expected], reason: state.name);
      }
    });

    test('🚨 macOS 視窗失焦但看得到(inactive)→ 繼續更新', () {
      go(AppLifecycleState.inactive);
      expect(visible, [true]);
    });

    test('🚨 macOS 啟動先 hidden 再 resumed → 看得到', () {
      go(AppLifecycleState.hidden);
      go(AppLifecycleState.resumed);
      expect(visible, [false, true]);
    });

    test('🚨 resumed → hidden → resumed 也正確', () {
      go(AppLifecycleState.resumed);
      go(AppLifecycleState.hidden);
      go(AppLifecycleState.resumed);
      expect(visible, [true, false, true]);
    });

    test('isVisible:啟動時同步報價中心用,與 onStateChanged 同一條規則', () {
      for (final (state, expected) in const [
        (AppLifecycleState.resumed, true),
        (AppLifecycleState.inactive, true),
        (AppLifecycleState.hidden, false),
        (AppLifecycleState.paused, false),
        (AppLifecycleState.detached, false),
      ]) {
        expect(
          AppLifecycleCoordinator.isVisible(state),
          expected,
          reason: state.name,
        );
      }
    });
  });

  group('結束 App', () {
    test('🚨 資料庫關好才回覆可以結束', () async {
      final closing = Completer<void>();
      c = AppLifecycleCoordinator(
        staleAfter: const Duration(minutes: 30),
        reload: () {},
        onPaused: () {},
        onResumedFromPause: () {},
        closeDatabase: () => closing.future,
      );

      AppExitResponse? answer;
      final pending = c.onExitRequested().then((r) => answer = r);
      await pumpEventQueue();
      expect(answer, isNull, reason: '資料庫還沒關好就回覆了');

      closing.complete();
      await pending;
      expect(answer, AppExitResponse.exit);
    });

    test('只有要結束時才關資料庫', () {
      for (final state in AppLifecycleState.values) {
        go(state);
      }
      expect(calls, isNot(contains('close')));
    });

    test('main.dart 把結束要求接到這裡，並關掉 App 用的那個資料庫', () {
      // DaredevilApp 依賴整套外掛，測試裡跑不起來；改讀原始碼確認接線還在
      final source = File('lib/main.dart').readAsStringSync();
      expect(
        source,
        contains(
          'Future<AppExitResponse> didRequestAppExit() => '
          '_lifecycle.onExitRequested();',
        ),
      );
      expect(
        source,
        contains(
          '    closeDatabase: () {\n'
          '      ref.read(historyCatchUpProvider.notifier).shutDown();\n'
          '      return shutDownDatabaseForExit(ref.read(databaseProvider));\n'
          '    },\n',
        ),
        reason: '補過去的資料要先停：資料庫關掉後還在寫會拋錯',
      );
    });

    test('macOS：先把視窗收起來，再照 Flutter 原本的流程結束', () {
      final source = File('macos/Runner/AppDelegate.swift').readAsStringSync();
      final start = source.indexOf('override func applicationShouldTerminate(');
      expect(start, isNot(-1));
      final body = source.substring(start, source.indexOf('\n  }', start));
      final hide = body.indexOf('sender.hide(nil)');
      final quit = body.indexOf(
        'return super.applicationShouldTerminate(sender)',
      );
      expect(hide, isNot(-1), reason: '沒有收起視窗');
      expect(quit, greaterThan(hide), reason: '要先收視窗，再交給 Flutter 結束');
    });
  });
}
