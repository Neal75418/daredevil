import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/domain/services/market_status.dart';
import 'package:daredevil/presentation/providers/market_status_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';

/// 牆上時間＝起點＋假時間經過的時間＋[jump]（模擬電腦睡著：牆上時間往前
/// 跳，計時器沒有跟著走）
class _Clock implements AppClock {
  _Clock(this.start, this.async);
  final DateTime start;
  final FakeAsync async;
  Duration jump = Duration.zero;

  @override
  DateTime now() => start.add(async.elapsed).add(jump);
}

void main() {
  group('nextCheckDelay', () {
    test('下一個整分鐘在 5 秒內：等到整分鐘再多 1 毫秒', () {
      expect(
        MarketStatusNotifier.nextCheckDelay(DateTime(2026, 12, 9, 8, 0, 58)),
        const Duration(seconds: 2, milliseconds: 1),
      );
    });

    test('離下一個整分鐘超過 5 秒：最多等 5 秒', () {
      expect(
        MarketStatusNotifier.nextCheckDelay(DateTime(2026, 12, 9, 8)),
        const Duration(seconds: 5),
      );
    });
  });

  test('一開始就是當下的狀態', () {
    fakeAsync((async) {
      final clock = _Clock(DateTime(2026, 12, 9, 8, 58, 30), async);
      final container = ProviderContainer(
        overrides: [appClockProvider.overrideWithValue(clock)],
      );
      addTearDown(container.dispose);

      expect(
        container.read(marketStatusProvider),
        const MarketStatus.preOpen(minutesLeft: 2),
      );
    });
  });

  test('跨過整分鐘就更新倒數，跨過 09:00 就變盤中', () {
    fakeAsync((async) {
      final clock = _Clock(DateTime(2026, 12, 9, 8, 58, 30), async);
      final container = ProviderContainer(
        overrides: [appClockProvider.overrideWithValue(clock)],
      );
      addTearDown(container.dispose);
      final sub = container.listen(marketStatusProvider, (_, _) {});
      addTearDown(sub.close);

      async.elapse(const Duration(seconds: 29, milliseconds: 999));
      expect(sub.read(), const MarketStatus.preOpen(minutesLeft: 2));

      async.elapse(const Duration(milliseconds: 2)); // 08:59:00.001
      expect(sub.read(), const MarketStatus.preOpen(minutesLeft: 1));

      async.elapse(const Duration(seconds: 60)); // 09:00:00.001
      expect(sub.read(), const MarketStatus.open(minutesLeft: 270));
    });
  });

  test('牆上時間往前跳（電腦睡醒）時，最慢 5 秒更正', () {
    fakeAsync((async) {
      final clock = _Clock(DateTime(2026, 12, 9, 8, 0, 0, 500), async);
      final container = ProviderContainer(
        overrides: [appClockProvider.overrideWithValue(clock)],
      );
      addTearDown(container.dispose);
      final sub = container.listen(marketStatusProvider, (_, _) {});
      addTearDown(sub.close);

      clock.jump = const Duration(hours: 2); // 10:00:00.5，計時器沒走
      expect(sub.read(), const MarketStatus.preOpen(minutesLeft: 60));

      async.elapse(const Duration(seconds: 5)); // 10:00:05.5
      expect(sub.read(), const MarketStatus.open(minutesLeft: 210));
    });
  });

  test('狀態沒變的重算不通知（不重畫）', () {
    fakeAsync((async) {
      final clock = _Clock(DateTime(2026, 12, 9, 8, 0, 0, 500), async);
      final container = ProviderContainer(
        overrides: [appClockProvider.overrideWithValue(clock)],
      );
      addTearDown(container.dispose);
      var notified = 0;
      final sub = container.listen(marketStatusProvider, (_, _) => notified++);
      addTearDown(sub.close);

      async.elapse(const Duration(seconds: 59)); // 重算多次，仍是 60 分
      expect(notified, 0);

      async.elapse(const Duration(seconds: 1)); // 08:01:00.5
      expect(notified, 1);
    });
  });
}
