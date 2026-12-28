// 一次抓完：什麼時候跑、什麼時候停、畫面看到什麼狀態。補資料本身換成假的
// （真的在 history_catch_up_test.dart）。
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/cached_accessor.dart';
import 'package:daredevil/domain/services/update/history_catch_up.dart';
import 'package:daredevil/presentation/providers/connectivity_provider.dart';
import 'package:daredevil/presentation/providers/data_update_epoch_provider.dart';
import 'package:daredevil/presentation/providers/history_catch_up_provider.dart';
import 'package:daredevil/presentation/providers/market_overview_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/today_provider.dart';

class _Today extends TodayNotifier {
  _Today(this.initial);
  final TodayState initial;
  @override
  TodayState build() => initial;
  void set(TodayState next) => state = next;
}

class _Market extends MarketOverviewNotifier {
  int loads = 0;
  @override
  MarketOverviewState build() => const MarketOverviewState();
  @override
  Future<void> loadData() async => loads++;
}

class _MockCache extends Mock implements CachedDatabaseAccessor {}

typedef _Call = ({
  bool Function() shouldStop,
  void Function(HistoryCatchUpProgress) onProgress,
  void Function() onRescored,
  Completer<HistoryCatchUpOutcome> done,
});

class _Service extends Fake implements HistoryCatchUp {
  HistoryCatchUpWork? work = _work(100);
  Object? planError;
  Completer<void>? planGate;
  int plans = 0;
  final calls = <_Call>[];

  @override
  Future<HistoryCatchUpWork?> plan() async {
    plans++;
    await planGate?.future;
    if (planError case final error?) throw error;
    return work;
  }

  @override
  Future<HistoryCatchUpOutcome> run({
    required bool Function() shouldStop,
    required void Function(HistoryCatchUpProgress progress) onProgress,
    required void Function() onRescored,
  }) {
    final done = Completer<HistoryCatchUpOutcome>();
    calls.add((
      shouldStop: shouldStop,
      onProgress: onProgress,
      onRescored: onRescored,
      done: done,
    ));
    return done.future;
  }
}

HistoryCatchUpWork _work(int remaining) => HistoryCatchUpWork({
  for (final stage in HistoryCatchUpStage.values)
    stage: (remaining: remaining, total: 100),
});

void main() {
  final day = DateTime(2026, 12, 24);
  final loaded = TodayState(dataDate: day);

  late _Service service;
  late _Market market;
  late _MockCache cache;
  late StreamController<NetworkKind> network;
  late ProviderContainer container;

  /// [on] 為 null 時一直不知道是哪種網路
  void start({TodayState? today, NetworkKind? on = NetworkKind.other}) {
    service = _Service();
    market = _Market();
    cache = _MockCache();
    network = StreamController<NetworkKind>();
    // 沒有人聽過的話 close() 不會完成，不等它
    addTearDown(() => unawaited(network.close()));
    if (on != null) network.add(on);
    container = ProviderContainer(
      overrides: [
        todayProvider.overrideWith(() => _Today(today ?? loaded)),
        marketOverviewProvider.overrideWith(() => market),
        cachedDbProvider.overrideWithValue(cache),
        networkKindProvider.overrideWith((ref) => network.stream),
        historyCatchUpServiceProvider.overrideWithValue(service),
      ],
    );
    container.listen(historyCatchUpProvider, (_, _) {});
  }

  HistoryCatchUpState state() => container.read(historyCatchUpProvider);
  HistoryCatchUpNotifier notifier() =>
      container.read(historyCatchUpProvider.notifier);
  void setToday(TodayState next) =>
      (container.read(todayProvider.notifier) as _Today).set(next);
  int epoch() => container.read(dataUpdateEpochProvider);

  setUp(() => HistoryCatchUpNotifier.enabled = true);
  tearDown(() {
    HistoryCatchUpNotifier.enabled = false;
    container.dispose();
  });

  Future<void> finish(HistoryCatchUpOutcome outcome) async {
    service.calls.last.done.complete(outcome);
    await pumpEventQueue();
  }

  group('要不要開始', () {
    test('有資料、還沒補完：自己開始，進度照實顯示', () async {
      start();
      expect(state().checked, isFalse);
      await pumpEventQueue();
      expect(service.calls, hasLength(1));
      expect(service.calls.single.shouldStop(), isFalse);
      expect(state().checked, isTrue);
      expect(state().phase, HistoryCatchUpPhase.running);
      expect(state().stage, isNull);

      final work = _work(40);
      service.calls.single.onProgress(
        HistoryCatchUpProgress(
          stage: HistoryCatchUpStage.prices,
          work: work,
          day: DateTime(2026, 3, 2),
        ),
      );
      expect(state().stage, HistoryCatchUpStage.prices);
      expect(state().day, DateTime(2026, 3, 2));
      expect(state().work, work);
      expect(state().checked, isTrue);
    });

    test('沒有要補的：不跑、不顯示', () async {
      start();
      service.work = null;
      await pumpEventQueue();
      expect(service.calls, isEmpty);
      expect(state().phase, HistoryCatchUpPhase.idle);
      expect(state().checked, isTrue);
    });

    test('全新安裝還沒有資料：等第一次更新寫進資料日', () async {
      start(today: const TodayState());
      await pumpEventQueue();
      expect(service.calls, isEmpty);

      setToday(const TodayState(isUpdating: true));
      await pumpEventQueue();
      setToday(const TodayState());
      await pumpEventQueue();
      expect(service.calls, isEmpty);

      setToday(loaded);
      await pumpEventQueue();
      expect(service.calls, hasLength(1));
    });

    test('正在每日更新：等它做完', () async {
      start(today: TodayState(dataDate: day, isUpdating: true));
      await pumpEventQueue();
      expect(service.calls, isEmpty);
      expect(state().phase, HistoryCatchUpPhase.idle);
      // 今日頁第一屏不能等更新跑完
      expect(state().checked, isTrue);

      setToday(loaded);
      await pumpEventQueue();
      expect(service.calls, hasLength(1));
    });

    test('判斷到一半開始每日更新：不跑', () async {
      start();
      service.planGate = Completer();
      await pumpEventQueue();
      setToday(TodayState(dataDate: day, isUpdating: true));
      service.planGate!.complete();
      await pumpEventQueue();
      expect(service.calls, isEmpty);
    });

    test('判斷時出錯：不顯示、不影響今日頁，錯誤有送出去', () async {
      final reported = <Object>[];
      AppLogger.setSentryDelegates(
        capture: (error, _, _, _) => reported.add(error),
      );
      addTearDown(AppLogger.setSentryDelegates);
      start();
      service.planError = StateError('x');
      await pumpEventQueue();
      expect(service.calls, isEmpty);
      expect(state().phase, HistoryCatchUpPhase.idle);
      expect(state().checked, isTrue);
      expect(reported, [isA<StateError>()]);
    });

    test('沒有打開（測試的預設）：什麼都不做', () async {
      HistoryCatchUpNotifier.enabled = false;
      start();
      await pumpEventQueue();
      expect(service.calls, isEmpty);
      expect(state().checked, isTrue);
    });
  });

  group('要停就停', () {
    for (final (name, stopIt, resumeIt) in [
      (
        '每日更新開始',
        () => setToday(TodayState(dataDate: day, isUpdating: true)),
        () => setToday(loaded),
      ),
      (
        '改用行動網路',
        () => network.add(NetworkKind.mobile),
        () => network.add(NetworkKind.other),
      ),
      (
        '斷線',
        () => network.add(NetworkKind.offline),
        () => network.add(NetworkKind.other),
      ),
      (
        '手機退到背景',
        () => notifier().enterBackground(),
        () => notifier().leaveBackground(),
      ),
      ('按暫停', () => notifier().pause(), () => notifier().start()),
    ]) {
      test('$name：正在跑的停下來，解除後接著補', () async {
        start();
        await pumpEventQueue();
        stopIt();
        await pumpEventQueue();
        expect(service.calls.single.shouldStop(), isTrue);

        await finish(HistoryCatchUpOutcome.stopped);
        expect(service.calls, hasLength(1));

        resumeIt();
        await pumpEventQueue();
        expect(service.calls, hasLength(2));
        expect(service.calls.last.shouldStop(), isFalse);
        expect(state().phase, HistoryCatchUpPhase.running);
      });

      test('$name又馬上解除：那一輪照樣停到底，停了才重新開始', () async {
        start();
        await pumpEventQueue();
        stopIt();
        await pumpEventQueue();
        resumeIt();
        await pumpEventQueue();
        // 途中斷掉的連線才不會被當成來源連不上
        expect(service.calls.single.shouldStop(), isTrue);

        await finish(HistoryCatchUpOutcome.stopped);
        expect(service.calls, hasLength(2));
      });
    }

    test('App 要結束：停下來，之後不再開始', () async {
      start();
      await pumpEventQueue();
      notifier().shutDown();
      expect(service.calls.single.shouldStop(), isTrue);
      await finish(HistoryCatchUpOutcome.stopped);
      setToday(TodayState(dataDate: DateTime(2026, 12, 25)));
      await pumpEventQueue();
      expect(service.calls, hasLength(1));
      // 資料庫已經關了：不再查還缺什麼，也不叫各頁重讀
      expect(service.plans, 1);
      expect(epoch(), 0);
    });

    test('App 要結束時剛好跑完：各頁和大盤都不重讀', () async {
      start();
      await pumpEventQueue();
      notifier().shutDown();
      await finish(HistoryCatchUpOutcome.completed);
      expect(epoch(), 0);
      expect(market.loads, 0);
    });

    test('判斷到一半 App 要結束：不開始', () async {
      start();
      service.planGate = Completer();
      await pumpEventQueue();
      notifier().shutDown();
      service.planGate!.complete();
      await pumpEventQueue();
      expect(service.calls, isEmpty);
    });

    test('判斷到一半退到背景：不開始，回來才開始', () async {
      start();
      service.planGate = Completer();
      await pumpEventQueue();
      notifier().enterBackground();
      service.planGate!.complete();
      await pumpEventQueue();
      expect(service.calls, isEmpty);
      notifier().leaveBackground();
      await pumpEventQueue();
      expect(service.calls, hasLength(1));
    });

    test('判斷到一半資料庫被關掉：不當成錯誤送出去', () async {
      final reported = <Object>[];
      AppLogger.setSentryDelegates(
        capture: (error, _, _, _) => reported.add(error),
      );
      addTearDown(AppLogger.setSentryDelegates);
      start();
      service
        ..planGate = Completer()
        ..planError = StateError('資料庫已關閉');
      await pumpEventQueue();
      notifier().shutDown();
      service.planGate!.complete();
      await pumpEventQueue();
      expect(service.plans, 1);
      expect(reported, isEmpty);
    });

    test('正在跑的時候整個被丟掉：停下來，不再碰其他 provider', () async {
      start();
      await pumpEventQueue();
      container.dispose();
      expect(service.calls.single.shouldStop(), isTrue);
      service.calls.single.onRescored();
      await finish(HistoryCatchUpOutcome.stopped);
      expect(service.plans, 1);
    });

    test('同一種網路重複回報：不停', () async {
      start();
      await pumpEventQueue();
      network
        ..add(NetworkKind.other)
        ..add(NetworkKind.other);
      await pumpEventQueue();
      expect(service.calls.single.shouldStop(), isFalse);
    });

    test('按繼續：馬上看得到，不必等重新判斷', () async {
      start();
      await pumpEventQueue();
      notifier().pause();
      await finish(HistoryCatchUpOutcome.stopped);
      expect(state().phase, HistoryCatchUpPhase.paused);
      notifier().start();
      expect(state().phase, HistoryCatchUpPhase.running);
    });

    test('暫停馬上看得到，正在收尾的那一步不會把它蓋掉', () async {
      start();
      await pumpEventQueue();
      final work = state().work;
      notifier().pause();
      expect(state().phase, HistoryCatchUpPhase.paused);
      expect(state().work, work);
      service.calls.single.onProgress(
        HistoryCatchUpProgress(
          stage: HistoryCatchUpStage.prices,
          work: _work(40),
        ),
      );
      expect(state().phase, HistoryCatchUpPhase.paused);
    });

    for (final (name, kind, phase) in [
      ('改用行動網路', NetworkKind.mobile, HistoryCatchUpPhase.mobileData),
      ('斷線', NetworkKind.offline, HistoryCatchUpPhase.offline),
    ]) {
      test('$name馬上看得到，正在收尾的那一步不會把它蓋掉', () async {
        start();
        await pumpEventQueue();
        network.add(kind);
        await pumpEventQueue();
        expect(state().phase, phase);
        expect(state().work, isNotNull);

        service.calls.single.onProgress(
          HistoryCatchUpProgress(
            stage: HistoryCatchUpStage.prices,
            work: _work(50),
          ),
        );
        expect(state().phase, phase);
      });
    }

    test('暫停時換了網路：還是暫停', () async {
      start();
      await pumpEventQueue();
      notifier().pause();
      final phases = <HistoryCatchUpPhase>[];
      container.listen(
        historyCatchUpProvider,
        (_, next) => phases.add(next.phase),
      );
      network.add(NetworkKind.mobile);
      await pumpEventQueue();
      expect(state().phase, HistoryCatchUpPhase.paused);
      expect(phases, everyElement(HistoryCatchUpPhase.paused));
    });

    test('暫停後每日更新跑完：還是暫停', () async {
      start();
      await pumpEventQueue();
      notifier().pause();
      await finish(HistoryCatchUpOutcome.stopped);
      setToday(TodayState(dataDate: day, isUpdating: true));
      await pumpEventQueue();
      setToday(loaded);
      await pumpEventQueue();
      expect(service.calls, hasLength(1));
      expect(state().phase, HistoryCatchUpPhase.paused);
    });
  });

  group('補到的東西什麼時候叫各頁與大盤重讀', () {
    void expectReloads(int times) {
      expect(epoch(), times);
      expect(market.loads, times);
      if (times == 0) {
        verifyNever(cache.invalidateCache);
      } else {
        verify(cache.invalidateCache).called(times);
      }
    }

    test('會接著補的不叫，補完才叫一次', () async {
      start();
      await pumpEventQueue();
      notifier().enterBackground();
      await finish(HistoryCatchUpOutcome.stopped);
      notifier().leaveBackground();
      await pumpEventQueue();
      expect(service.calls, hasLength(2));
      expectReloads(0);

      service.work = null;
      await finish(HistoryCatchUpOutcome.completed);
      expectReloads(1);
    });

    test('在背景時不叫，回來已經沒有要補的就叫', () async {
      start();
      await pumpEventQueue();
      notifier().enterBackground();
      await finish(HistoryCatchUpOutcome.stopped);
      expectReloads(0);
      expect(service.plans, 1);

      service.work = null;
      notifier().leaveBackground();
      await pumpEventQueue();
      expectReloads(1);
    });

    test('回來時改用行動網路、要先問：叫', () async {
      start();
      await pumpEventQueue();
      notifier().enterBackground();
      await finish(HistoryCatchUpOutcome.stopped);
      network.add(NetworkKind.mobile);
      await pumpEventQueue();
      notifier().leaveBackground();
      await pumpEventQueue();
      expect(state().phase, HistoryCatchUpPhase.mobileData);
      expectReloads(1);
    });

    test('按暫停：叫；之後狀況再變也不重複叫', () async {
      start();
      await pumpEventQueue();
      notifier().pause();
      await finish(HistoryCatchUpOutcome.stopped);
      expectReloads(1);

      network.add(NetworkKind.mobile);
      await pumpEventQueue();
      expect(epoch(), 1);
      expect(market.loads, 1);
    });

    test('斷線：各頁讀資料庫照樣叫，大盤要連網路不叫', () async {
      start();
      await pumpEventQueue();
      network.add(NetworkKind.offline);
      await pumpEventQueue();
      await finish(HistoryCatchUpOutcome.stopped);
      expect(epoch(), 1);
      expect(market.loads, 0);
    });

    for (final outcome in [
      HistoryCatchUpOutcome.blocked,
      HistoryCatchUpOutcome.stuck,
      HistoryCatchUpOutcome.completed,
    ]) {
      test('${outcome.name}、還有沒補到的：叫', () async {
        start();
        await pumpEventQueue();
        await finish(outcome);
        expect(service.calls, hasLength(1));
        expectReloads(1);
      });
    }

    test('補到一半出錯：下次判斷不會接著補時叫', () async {
      start();
      await pumpEventQueue();
      service.calls.single.done.completeError(StateError('x'));
      await pumpEventQueue();
      service.work = null;
      setToday(TodayState(dataDate: DateTime(2026, 12, 25)));
      await pumpEventQueue();
      expectReloads(1);
    });

    test('沒有補過：不叫', () async {
      start(on: NetworkKind.mobile);
      await pumpEventQueue();
      expect(state().phase, HistoryCatchUpPhase.mobileData);
      service.work = null;
      network.add(NetworkKind.other);
      await pumpEventQueue();
      expect(state().phase, HistoryCatchUpPhase.idle);
      expectReloads(0);
    });

    test('途中重新評分：馬上叫各頁，大盤等補完', () async {
      start();
      await pumpEventQueue();
      service.calls.single.onRescored();
      expect(epoch(), 1);
      expect(market.loads, 0);
      verify(cache.invalidateCache).called(1);
    });
  });

  group('行動網路', () {
    test('先問，不自己開始；同意後這次開 App 都用', () async {
      start(on: NetworkKind.mobile);
      await pumpEventQueue();
      expect(service.calls, isEmpty);
      expect(state().phase, HistoryCatchUpPhase.mobileData);
      expect(state().work, isNotNull);

      notifier().start();
      await pumpEventQueue();
      expect(service.calls, hasLength(1));
      expect(service.calls.single.shouldStop(), isFalse);

      // 換了網路，手上的連線多半斷了：停下來重新開始，不必再問
      for (final kind in [NetworkKind.other, NetworkKind.mobile]) {
        final runs = service.calls.length;
        network.add(kind);
        await pumpEventQueue();
        expect(service.calls.last.shouldStop(), isTrue);
        expect(state().phase, HistoryCatchUpPhase.running);
        await finish(HistoryCatchUpOutcome.stopped);
        expect(service.calls, hasLength(runs + 1));
        expect(service.calls.last.shouldStop(), isFalse);
      }
    });

    test('接上 Wi-Fi：自己開始', () async {
      start(on: NetworkKind.mobile);
      await pumpEventQueue();
      network.add(NetworkKind.other);
      await pumpEventQueue();
      expect(service.calls, hasLength(1));
    });

    test('Wi-Fi 時按過暫停再繼續，不算同意用行動網路', () async {
      start();
      await pumpEventQueue();
      notifier().pause();
      await finish(HistoryCatchUpOutcome.stopped);
      notifier().start();
      await pumpEventQueue();
      network.add(NetworkKind.mobile);
      await pumpEventQueue();
      expect(service.calls.last.shouldStop(), isTrue);
    });

    test('查不到是哪種網路：先問', () async {
      start(on: null);
      network.addError(StateError('x'));
      await pumpEventQueue();
      expect(service.calls, isEmpty);
      expect(state().phase, HistoryCatchUpPhase.mobileData);
    });

    test('還不知道是哪種網路：等知道再決定，不會先冒出行動網路的提示', () async {
      start(on: null);
      final phases = <HistoryCatchUpPhase>[];
      container.listen(
        historyCatchUpProvider,
        (_, next) => phases.add(next.phase),
      );
      await pumpEventQueue();
      expect(state().checked, isFalse);

      network.add(NetworkKind.other);
      await pumpEventQueue();
      expect(state().phase, HistoryCatchUpPhase.running);
      expect(phases, isNot(contains(HistoryCatchUpPhase.mobileData)));
    });

    test('一直沒有回應：不會讓今日頁一直等', () {
      fakeAsync((async) {
        start(on: null);
        async.elapse(const Duration(seconds: 10));
        expect(state().checked, isTrue);
        expect(state().phase, HistoryCatchUpPhase.mobileData);
      });
    });
  });

  test('沒有網路：不開始，同意過用行動網路也一樣；接上就自己開始', () async {
    start(on: NetworkKind.mobile);
    await pumpEventQueue();
    notifier().start();
    await pumpEventQueue();
    network.add(NetworkKind.offline);
    await finish(HistoryCatchUpOutcome.stopped);
    expect(service.calls, hasLength(1));
    expect(state().phase, HistoryCatchUpPhase.offline);

    network.add(NetworkKind.mobile);
    await pumpEventQueue();
    expect(service.calls, hasLength(2));
  });

  group('跑完之後', () {
    const wait = Duration(minutes: ApiConfig.historyCatchUpRetryMinutes);

    test('都補齊了：提示消失', () async {
      start();
      await pumpEventQueue();
      service.work = null;
      await finish(HistoryCatchUpOutcome.completed);
      expect(state().phase, HistoryCatchUpPhase.idle);
    });

    test('跑到底還有缺：不重跑，等下次更新或再試一次', () async {
      start();
      await pumpEventQueue();
      await finish(HistoryCatchUpOutcome.completed);
      expect(state().phase, HistoryCatchUpPhase.gaveUp);
      expect(service.calls, hasLength(1));

      notifier().start();
      await pumpEventQueue();
      expect(service.calls, hasLength(2));
      await finish(HistoryCatchUpOutcome.completed);
      expect(state().phase, HistoryCatchUpPhase.gaveUp);

      setToday(TodayState(dataDate: day, isUpdating: true));
      await pumpEventQueue();
      setToday(loaded);
      await pumpEventQueue();
      expect(service.calls, hasLength(3));
    });

    void settle(FakeAsync async, HistoryCatchUpOutcome outcome) {
      service.calls.last.done.complete(outcome);
      async.flushMicrotasks();
    }

    test('來源被擋：過幾分鐘再試', () {
      fakeAsync((async) {
        start();
        async.flushMicrotasks();
        settle(async, HistoryCatchUpOutcome.blocked);
        expect(state().phase, HistoryCatchUpPhase.retrying);

        async.elapse(wait - const Duration(seconds: 1));
        expect(service.calls, hasLength(1));
        async.elapse(const Duration(seconds: 1));
        expect(service.calls, hasLength(2));
        expect(state().phase, HistoryCatchUpPhase.running);
      });
    });

    test('換了網路：不必等', () {
      fakeAsync((async) {
        start();
        async.flushMicrotasks();
        settle(async, HistoryCatchUpOutcome.blocked);
        network.add(NetworkKind.mobile);
        async.flushMicrotasks();
        expect(state().phase, HistoryCatchUpPhase.mobileData);
        network.add(NetworkKind.other);
        async.flushMicrotasks();
        expect(service.calls, hasLength(2));
        // 原本的計時不會再叫一次
        settle(async, HistoryCatchUpOutcome.stopped);
        final runs = service.calls.length;
        async.elapse(wait * 2);
        expect(service.calls, hasLength(runs));
      });
    });

    test('連續幾次什麼都沒補到：不再試；中間有進展就重新算', () {
      const limit = ApiConfig.historyCatchUpMaxStuckRuns;
      fakeAsync((async) {
        start();
        async.flushMicrotasks();
        void again(HistoryCatchUpOutcome outcome) {
          settle(async, outcome);
          async.elapse(wait);
        }

        for (var i = 1; i < limit; i++) {
          // 每次都要等，不能馬上重跑
          settle(async, HistoryCatchUpOutcome.stuck);
          expect(state().phase, HistoryCatchUpPhase.retrying);
          expect(service.calls, hasLength(i));
          async.elapse(wait);
        }
        again(HistoryCatchUpOutcome.blocked);
        for (var i = 1; i < limit; i++) {
          again(HistoryCatchUpOutcome.stuck);
        }
        expect(state().phase, HistoryCatchUpPhase.running);

        final runs = service.calls.length;
        again(HistoryCatchUpOutcome.stuck);
        expect(state().phase, HistoryCatchUpPhase.gaveUp);
        async.elapse(wait * 5);
        expect(service.calls, hasLength(runs));

        // 按再試一次：次數重新算
        notifier().start();
        async.flushMicrotasks();
        settle(async, HistoryCatchUpOutcome.stuck);
        expect(state().phase, HistoryCatchUpPhase.retrying);
      });
    });

    test('判斷時出錯：過幾分鐘再試', () {
      fakeAsync((async) {
        start();
        service.planError = StateError('x');
        async.flushMicrotasks();
        expect(state().phase, HistoryCatchUpPhase.idle);

        service.planError = null;
        async.elapse(wait - const Duration(seconds: 1));
        expect(service.calls, isEmpty);
        async.elapse(const Duration(seconds: 1));
        expect(service.calls, hasLength(1));
      });
    });

    test('補的時候出錯：提示消失，過幾分鐘再試；連續幾次就等下次更新', () {
      const limit = ApiConfig.historyCatchUpMaxStuckRuns;
      fakeAsync((async) {
        start();
        async.flushMicrotasks();
        for (var i = 1; i <= limit; i++) {
          expect(service.calls, hasLength(i));
          service.calls.last.done.completeError(StateError('x'));
          async.flushMicrotasks();
          expect(state().phase, HistoryCatchUpPhase.idle);
          expect(state().checked, isTrue);
          async.elapse(wait);
        }
        async.elapse(wait * 5);
        expect(service.calls, hasLength(limit));

        setToday(TodayState(dataDate: day, isUpdating: true));
        async.flushMicrotasks();
        setToday(loaded);
        async.flushMicrotasks();
        expect(service.calls, hasLength(limit + 1));
      });
    });

    test('等待中關掉：計時器不留著', () {
      fakeAsync((async) {
        start();
        async.flushMicrotasks();
        settle(async, HistoryCatchUpOutcome.blocked);
        container.dispose();
        expect(async.pendingTimers, isEmpty);
      });
    });

    test('關掉之後那一輪才回報被擋：不再計時', () {
      fakeAsync((async) {
        start();
        async.flushMicrotasks();
        container.dispose();
        settle(async, HistoryCatchUpOutcome.blocked);
        expect(async.pendingTimers, isEmpty);
      });
    });
  });
}
