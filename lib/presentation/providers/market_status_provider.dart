import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart' show visibleForTesting;

import 'package:daredevil/domain/services/market_status.dart';
import 'package:daredevil/presentation/providers/providers.dart';

/// 市場狀態列的狀態（見 [MarketStatus]）：兩次重算最多隔 5 秒，跨過整分鐘
/// 時一定重算；狀態沒變不通知。
final marketStatusProvider =
    NotifierProvider<MarketStatusNotifier, MarketStatus>(
      MarketStatusNotifier.new,
    );

class MarketStatusNotifier extends Notifier<MarketStatus> {
  /// 每次重算之間最多等多久（見 [nextCheckDelay]）
  static const maxCheckInterval = Duration(seconds: 5);

  Timer? _timer;

  @override
  MarketStatus build() {
    ref.onDispose(() => _timer?.cancel());
    final now = ref.watch(appClockProvider).now();
    _schedule(now);
    return MarketStatus.at(now);
  }

  void _schedule(DateTime now) {
    _timer?.cancel();
    _timer = Timer(nextCheckDelay(now), () {
      final t = ref.read(appClockProvider).now();
      state = MarketStatus.at(t);
      _schedule(t);
    });
  }

  @override
  bool updateShouldNotify(MarketStatus previous, MarketStatus next) =>
      previous != next;

  /// 下次重算要等多久：到下一個整分鐘再多 1 毫秒（計時器略早觸發時，重算
  /// 用的「現在」才不會還在整分鐘前），但最多等 [maxCheckInterval]。電腦
  /// 睡著時計時器不會觸發；每次最多等 5 秒，醒來後最慢約 5 秒就更正。
  @visibleForTesting
  static Duration nextCheckDelay(DateTime now) {
    final nextMinute = DateTime(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute + 1,
    );
    final untilMinute =
        nextMinute.difference(now) + const Duration(milliseconds: 1);
    return untilMinute < maxCheckInterval ? untilMinute : maxCheckInterval;
  }
}
