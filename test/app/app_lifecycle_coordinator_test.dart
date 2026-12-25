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
      stopIntraday: () => calls.add('stop'),
      startIntraday: () => calls.add('start'),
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
        stopIntraday: () {},
        startIntraday: () {},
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
}
