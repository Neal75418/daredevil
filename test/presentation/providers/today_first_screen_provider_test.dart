import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/scoring_mode.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/analysis_repository.dart';
import 'package:daredevil/domain/models/close_summary.dart';
import 'package:daredevil/domain/services/update/history_coverage.dart';
import 'package:daredevil/presentation/providers/close_summary_provider.dart';
import 'package:daredevil/presentation/providers/history_coverage_provider.dart';
import 'package:daredevil/presentation/providers/mode_recommendation_provider.dart';
import 'package:daredevil/presentation/providers/pinned_thesis_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/today_first_screen_provider.dart';
import 'package:daredevil/presentation/providers/today_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';

class _MockAnalysisRepo extends Mock implements AnalysisRepository {}

class _MockDb extends Mock implements AppDatabase {}

class _Today extends TodayNotifier {
  _Today(this.initial);
  final TodayState initial;
  @override
  TodayState build() => initial;
  void set(TodayState next) => state = next;
}

class _Watchlist extends WatchlistNotifier {
  _Watchlist(this.initial);
  final WatchlistState initial;
  @override
  WatchlistState build() => initial;
  void set(WatchlistState next) => state = next;
}

class _Pinned extends PinnedThesisNotifier {
  _Pinned(this.load);
  final Future<PinnedThesisState> Function() load;
  @override
  Future<PinnedThesisState> build() => load();
}

void main() {
  const coverage = HistoryCoverage(covered: 1, total: 1);

  /// 每一塊預設都已載完；用正式環境的重試設定（不傳 `retry`）
  ProviderContainer build({
    TodayState today = const TodayState(),
    WatchlistState? watchlist,
    Future<CloseSummary?> Function()? closeSummary,
    Future<HistoryCoverage> Function(Ref)? historyCoverage,
    Future<PinnedThesisState> Function()? pinned,
    bool signalsReady = true,
  }) {
    final container = ProviderContainer(
      overrides: [
        modeRecommendationsReadyProvider.overrideWithValue(signalsReady),
        todayProvider.overrideWith(() => _Today(today)),
        watchlistProvider.overrideWith(
          () => _Watchlist(watchlist ?? WatchlistState()),
        ),
        closeSummaryProvider.overrideWith(
          (ref) => closeSummary?.call() ?? SynchronousFuture(null),
        ),
        historyCoverageProvider.overrideWith(
          (ref) => historyCoverage?.call(ref) ?? SynchronousFuture(coverage),
        ),
        pinnedThesisProvider.overrideWith(
          () => _Pinned(
            pinned ?? () => SynchronousFuture(const PinnedThesisState()),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  /// 掛著 listener 讀（autoDispose，不掛著每次讀都是重新開始）
  bool Function() ready(ProviderContainer container) =>
      container.listen(todayFirstScreenReadyProvider, (_, _) {}).read;

  test('每一塊都載完 → 可以載入其他的', () {
    expect(ready(build())(), isTrue);
  });

  group('還有一塊沒載完就要等，載完才放行', () {
    test('今日訊號', () {
      expect(ready(build(signalsReady: false))(), isFalse);
    });

    test('更新狀態與資料日', () {
      final container = build(today: const TodayState(isLoading: true));
      final isReady = ready(container);
      expect(isReady(), isFalse);
      (container.read(todayProvider.notifier) as _Today).set(
        const TodayState(),
      );
      expect(isReady(), isTrue);
    });

    test('自選股（均線警示條）', () {
      final container = build(watchlist: WatchlistState(isLoading: true));
      final isReady = ready(container);
      expect(isReady(), isFalse);
      (container.read(watchlistProvider.notifier) as _Watchlist).set(
        WatchlistState(),
      );
      expect(isReady(), isTrue);
    });

    test('收盤摘要', () async {
      final load = Completer<CloseSummary?>();
      final isReady = ready(build(closeSummary: () => load.future));
      expect(isReady(), isFalse);
      load.complete(null);
      await pumpEventQueue();
      expect(isReady(), isTrue);
    });

    test('釘選論點', () async {
      final load = Completer<PinnedThesisState>();
      final isReady = ready(build(pinned: () => load.future));
      expect(isReady(), isFalse);
      load.complete(const PinnedThesisState());
      await pumpEventQueue();
      expect(isReady(), isTrue);
    });

    test('🚨 歷史建置進度：資料日出來後才真的開始算，那一次也要等', () async {
      final load = Completer<HistoryCoverage>();
      final container = build(
        today: const TodayState(isLoading: true),
        historyCoverage: (ref) {
          final day = ref.watch(todayProvider.select((s) => s.dataDate));
          return day == null ? SynchronousFuture(coverage) : load.future;
        },
      );
      final isReady = ready(container);
      expect(isReady(), isFalse);
      (container.read(todayProvider.notifier) as _Today).set(
        TodayState(dataDate: DateTime(2026, 7, 16)),
      );
      expect(isReady(), isFalse);
      load.complete(coverage);
      await pumpEventQueue();
      expect(isReady(), isTrue);
    });
  });

  // Riverpod 會自動重試 Exception，全部試完要幾十秒
  group('🚨 失敗也算載完，不等自動重試', () {
    Future<T> fail<T>() async => throw const DatabaseException('讀取失敗');

    test('收盤摘要', () async {
      final isReady = ready(build(closeSummary: fail));
      await pumpEventQueue();
      expect(isReady(), isTrue);
    });

    test('釘選論點', () async {
      final isReady = ready(build(pinned: fail));
      await pumpEventQueue();
      expect(isReady(), isTrue);
    });

    test('歷史建置進度', () async {
      final isReady = ready(build(historyCoverage: (_) => fail()));
      await pumpEventQueue();
      expect(isReady(), isTrue);
    });

    test('今日訊號（真的計算流程）', () async {
      final repo = _MockAnalysisRepo();
      when(repo.findLatestAnalysisDate).thenAnswer((_) => fail());
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(_MockDb()),
          analysisRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);
      final isReady = container
          .listen(modeRecommendationsReadyProvider, (_, _) {})
          .read;
      final list = container
          .listen(
            modeRecommendationsProvider(ScoringMode.momentumEntry),
            (_, _) {},
          )
          .read;
      expect(isReady(), isFalse);
      await pumpEventQueue();

      expect(list().hasError, isFalse, reason: '前提：清單本身在重試期間看不出失敗，不能拿它判斷');
      expect(isReady(), isTrue);
    });
  });
}
