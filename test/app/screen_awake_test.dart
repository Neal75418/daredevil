import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/app/screen_awake.dart';
import 'package:daredevil/presentation/providers/history_catch_up_provider.dart';
import 'package:daredevil/presentation/providers/today_provider.dart';

class _Today extends TodayNotifier {
  @override
  TodayState build() => const TodayState();
  void set(TodayState next) => state = next;
}

class _CatchUp extends HistoryCatchUpNotifier {
  @override
  HistoryCatchUpState build() => const HistoryCatchUpState();
  void set(HistoryCatchUpPhase phase) =>
      state = HistoryCatchUpState(phase: phase);
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('daredevil/screen');

  test('正在更新、補過去的資料或等著再試時開著，其他時候不要', () {
    final container = ProviderContainer(
      overrides: [
        todayProvider.overrideWith(_Today.new),
        historyCatchUpProvider.overrideWith(_CatchUp.new),
      ],
    );
    addTearDown(container.dispose);
    final keepOn = container.listen(keepScreenOnProvider, (_, _) {}).read;
    final today = container.read(todayProvider.notifier) as _Today;
    final catchUp = container.read(historyCatchUpProvider.notifier) as _CatchUp;

    expect(keepOn(), isFalse);
    today.set(const TodayState(isUpdating: true));
    expect(keepOn(), isTrue);
    today.set(const TodayState());
    expect(keepOn(), isFalse);
    for (final phase in HistoryCatchUpPhase.values) {
      catchUp.set(phase);
      expect(
        keepOn(),
        phase == HistoryCatchUpPhase.running ||
            phase == HistoryCatchUpPhase.retrying,
        reason: phase.name,
      );
    }
  });

  group('告訴原生端', () {
    late List<Object?> sent;
    setUp(() {
      sent = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'keepOn');
        sent.add(call.arguments);
        return null;
      });
    });
    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    for (final platform in TargetPlatform.values) {
      final isPhone =
          platform == TargetPlatform.android || platform == TargetPlatform.iOS;
      test('${platform.name}：${isPhone ? '會' : '不會'}', () async {
        debugDefaultTargetPlatformOverride = platform;
        await keepScreenOn(true);
        await keepScreenOn(false);
        expect(sent, isPhone ? [true, false] : isEmpty);
      });
    }

    test('原生端失敗不影響 App', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      messenger.setMockMethodCallHandler(
        channel,
        (_) => throw PlatformException(code: 'x'),
      );
      await keepScreenOn(true);
    });
  });
}
