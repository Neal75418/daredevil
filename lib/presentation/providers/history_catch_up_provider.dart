import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/domain/services/update/history_catch_up.dart';
import 'package:daredevil/domain/services/update_service_factory.dart';
import 'package:daredevil/presentation/providers/connectivity_provider.dart';
import 'package:daredevil/presentation/providers/data_update_epoch_provider.dart';
import 'package:daredevil/presentation/providers/market_overview_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/today_provider.dart';

final historyCatchUpServiceProvider = Provider<HistoryCatchUp>(
  (ref) => UpdateServiceFactory.buildHistoryCatchUp(
    database: ref.watch(databaseProvider),
    twseClient: ref.watch(twseClientProvider),
    tpexClient: ref.watch(tpexClientProvider),
    updateService: ref.watch(updateServiceProvider),
    clock: ref.watch(appClockProvider),
  ),
);

enum HistoryCatchUpPhase {
  /// 沒有要補的，或還輪不到（沒有資料、正在每日更新）
  idle,
  running,

  /// 使用者按了暫停，只管這一次開 App
  paused,

  /// 正在用行動網路，等使用者同意或接上 Wi-Fi
  mobileData,

  /// 沒有網路，接上就自動繼續
  offline,

  /// 來源被擋，等一陣子自動再試
  retrying,

  /// 這次補不完，等下一次更新、換網路或使用者再試一次
  gaveUp,
}

class HistoryCatchUpState {
  const HistoryCatchUpState({
    this.phase = HistoryCatchUpPhase.idle,
    this.checked = false,
    this.work,
    this.stage,
    this.day,
  });

  final HistoryCatchUpPhase phase;

  /// 判斷過要不要補了沒。今日頁第一屏等這個，提示才不會晚一步冒出來
  final bool checked;

  /// [HistoryCatchUpPhase.idle] 以外都有值
  final HistoryCatchUpWork? work;

  /// 正在補哪一種資料，還沒開始時是 null
  final HistoryCatchUpStage? stage;

  /// 行情補到哪一天
  final DateTime? day;
}

/// 第一次更新之後，在 App 開著的時候把過去的資料一次補齊
/// （補什麼、照什麼順序見 [HistoryCatchUp]）。
///
/// 這裡只管什麼時候跑、什麼時候停：
/// - 任何狀況改變都叫 [_evaluate]：該停就叫正在跑的那一輪停，停了再從頭判斷一次
/// - 每日更新開始、按暫停、網路種類改變或斷線、手機退到背景、App 要結束時停；
///   手機退到背景一定要停：App 會被凍結、連線會斷，回來時會被當成來源連不上
class HistoryCatchUpNotifier extends Notifier<HistoryCatchUpState> {
  /// 測試預設關閉，`main.dart` 啟動時打開（同
  /// [TodayNotifier.autoColdStartUpdateEnabled]）
  static bool enabled = false;

  /// 今日頁第一屏在等，不能一直等不到
  static const _networkWait = Duration(seconds: 5);

  bool _disposed = false;
  bool _exiting = false;
  bool _inBackground = false;
  bool _paused = false;
  bool _mobileDataAllowed = false;

  /// 跑到底了，或一直補不到：等下一次更新、換網路或使用者再試一次
  bool _finished = false;
  int _stuckRuns = 0;
  Timer? _retryTimer;

  bool _busy = false;
  bool _again = false;

  /// 叫正在跑的那一輪停。原因馬上消失也要停到底、再重新開始：App 被凍結或換
  /// 網路時斷掉的連線，會被當成來源連不上，要等幾分鐘才再試
  bool _stopping = false;

  /// 補過了、還沒叫各頁重讀
  bool _unannounced = false;

  @override
  HistoryCatchUpState build() {
    if (!enabled) return const HistoryCatchUpState(checked: true);
    ref.onDispose(() {
      _disposed = true;
      _stopping = true;
      _retryTimer?.cancel();
    });
    ref.listen(todayProvider.select((s) => s.isUpdating), (_, isUpdating) {
      if (!isUpdating) _startOver();
      unawaited(_evaluate());
    });
    ref.listen(
      todayProvider.select((s) => s.dataDate),
      (_, _) => unawaited(_evaluate()),
    );
    ref.listen(networkKindProvider, (_, _) {
      _startOver();
      // 同意過用行動網路、不必再問時也要停：手上的連線多半已經斷了
      _stopping = true;
      // 手上那一步可能要等到逾時才停，先換畫面
      if (state.phase == HistoryCatchUpPhase.running) {
        if (_networkHold case final hold?) _show(hold);
      }
      unawaited(_evaluate());
    });
    scheduleMicrotask(() => unawaited(_evaluate()));
    return const HistoryCatchUpState();
  }

  void pause() {
    _paused = true;
    _show(HistoryCatchUpPhase.paused);
    unawaited(_evaluate());
  }

  /// 繼續、同意用行動網路、再試一次
  void start() {
    if (state.phase == HistoryCatchUpPhase.mobileData) {
      _mobileDataAllowed = true;
    }
    _paused = false;
    _startOver();
    _show(HistoryCatchUpPhase.running);
    unawaited(_evaluate());
  }

  void enterBackground() {
    _inBackground = true;
    _stopping = true;
  }

  void leaveBackground() {
    _inBackground = false;
    unawaited(_evaluate());
  }

  /// App 要結束、資料庫要關了
  void shutDown() {
    _exiting = true;
    _stopping = true;
  }

  void _startOver() {
    _finished = false;
    _stuckRuns = 0;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  /// 不能再讀 provider 或資料庫了
  bool get _isClosing => _disposed || _exiting;

  bool get _isSuspended => _isClosing || _inBackground;

  /// 要不要等網路，不必等時是 null。查不到是哪種網路時當成行動網路、先問
  HistoryCatchUpPhase? get _networkHold =>
      switch (ref.read(networkKindProvider).value) {
        NetworkKind.other => null,
        NetworkKind.offline => HistoryCatchUpPhase.offline,
        NetworkKind.mobile ||
        null => _mobileDataAllowed ? null : HistoryCatchUpPhase.mobileData,
      };

  /// 正在判斷或正在跑的話，做完再判斷一次
  Future<void> _evaluate() async {
    if (_paused || ref.read(todayProvider).isUpdating) _stopping = true;
    _again = true;
    if (_busy) return;
    _busy = true;
    try {
      while (_again) {
        await _step();
      }
    } catch (e, st) {
      if (_isClosing) return;
      AppLogger.error('HistoryCatchUpNotifier', '補齊過去的資料失敗', e, st);
      _retryOrGiveUp();
      state = const HistoryCatchUpState(checked: true);
    } finally {
      _busy = false;
    }
  }

  Future<void> _step() async {
    await _networkKnown();
    // 狀況都從這裡開始讀，之前的改變不必再判斷一次
    _again = false;
    if (_isSuspended) return;
    final today = ref.read(todayProvider);
    if (today.isUpdating || today.dataDate == null) {
      state = HistoryCatchUpState(checked: today.isUpdating);
      return;
    }
    final service = ref.read(historyCatchUpServiceProvider);
    final work = await service.plan();
    if (_again || _isSuspended) return;
    if (work == null) {
      _announce();
      state = const HistoryCatchUpState(checked: true);
      return;
    }
    final waiting = _paused
        ? HistoryCatchUpPhase.paused
        : _networkHold ??
              (_finished
                  ? HistoryCatchUpPhase.gaveUp
                  : _retryTimer != null
                  ? HistoryCatchUpPhase.retrying
                  : null);
    state = HistoryCatchUpState(
      phase: waiting ?? HistoryCatchUpPhase.running,
      checked: true,
      work: work,
    );
    if (waiting != null) {
      _announce();
      return;
    }

    _stopping = false;
    _unannounced = true;
    final outcome = await service.run(
      shouldStop: () => _stopping,
      onProgress: (progress) {
        if (_stopping) return;
        state = HistoryCatchUpState(
          phase: HistoryCatchUpPhase.running,
          checked: true,
          work: progress.work,
          stage: progress.stage,
          day: progress.day,
        );
      },
      onRescored: _notifyDataChanged,
    );
    if (_isClosing) return;
    // 跑完的結果決定接下來顯示什麼，再判斷一次
    _again = true;
    switch (outcome) {
      case HistoryCatchUpOutcome.stopped:
        break;
      case HistoryCatchUpOutcome.completed:
        _finished = true;
      case HistoryCatchUpOutcome.blocked:
        _stuckRuns = 0;
        _retryLater();
      case HistoryCatchUpOutcome.stuck:
        _retryOrGiveUp();
    }
  }

  Future<void> _networkKnown() async {
    try {
      await ref.read(networkKindProvider.future).timeout(_networkWait);
    } catch (_) {
      // 查不到就先問（見 [_networkHold]）
    }
  }

  /// 什麼都沒補到或出錯：等一陣子再試，連續幾次就不再試
  void _retryOrGiveUp() {
    if (++_stuckRuns < ApiConfig.historyCatchUpMaxStuckRuns) {
      _retryLater();
    } else {
      _finished = true;
    }
  }

  void _retryLater() {
    _retryTimer?.cancel();
    _retryTimer = Timer(
      const Duration(minutes: ApiConfig.historyCatchUpRetryMinutes),
      () {
        _retryTimer = null;
        unawaited(_evaluate());
      },
    );
  }

  /// 不會馬上接著補時才叫各頁重讀：手機常常切來切去，每次停下來都重讀的話，
  /// 捲到一半的清單會一直回到開頭
  void _announce() {
    if (!_unannounced) return;
    _unannounced = false;
    _notifyDataChanged();
    // 大盤總覽還要連網路，沒有網路時重讀只會有幾塊變成讀不到
    if (_networkHold == HistoryCatchUpPhase.offline) return;
    unawaited(ref.read(marketOverviewProvider.notifier).loadData());
  }

  void _notifyDataChanged() {
    if (_isClosing) return;
    ref.read(cachedDbProvider).invalidateCache();
    ref.read(dataUpdateEpochProvider.notifier).bump();
  }

  void _show(HistoryCatchUpPhase phase) => state = HistoryCatchUpState(
    phase: phase,
    checked: true,
    work: state.work,
    stage: state.stage,
    day: state.day,
  );
}

final historyCatchUpProvider =
    NotifierProvider<HistoryCatchUpNotifier, HistoryCatchUpState>(
      HistoryCatchUpNotifier.new,
    );
