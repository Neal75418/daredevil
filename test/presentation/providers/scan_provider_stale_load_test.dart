import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/calibrated_scores/horizon.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/l10n/app_strings.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/cached_accessor.dart';
import 'package:daredevil/data/repositories/analysis_repository.dart';
import 'package:daredevil/domain/services/data_sync_service.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/scan_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';

class _MockDb extends Mock implements AppDatabase {}

class _MockCachedDb extends Mock implements CachedDatabaseAccessor {}

class _MockAnalysisRepo extends Mock implements AnalysisRepository {}

class _MockSync extends Mock implements DataSyncService {}

class _FakeWatchlist extends WatchlistNotifier {
  final calls = <String>[];
  var fails = false;

  /// 失敗時寫進自選狀態的原因（寫入資料庫失敗時有；股票不在名冊時沒有）
  String? failure;

  /// 寫入停在這裡
  Completer<void>? held;

  @override
  WatchlistState build() => WatchlistState();

  @override
  Future<bool> addStock(String symbol) async {
    calls.add('add $symbol');
    await held?.future;
    return _finish();
  }

  @override
  Future<bool> removeStock(String symbol) async {
    calls.add('remove $symbol');
    return _finish();
  }

  bool _finish() {
    if (fails) state = state.copyWith(error: failure);
    return !fails;
  }

  /// 在別的畫面改了自選
  void emit(Set<String> symbols) => state = WatchlistState(
    items: [for (final s in symbols) WatchlistItemData(symbol: s)],
  );
}

/// 資料庫某一刻的內容
class _Contents {
  const _Contents({
    required this.day,
    required this.scores,
    this.universe = 0,
    this.pending = const {},
    this.reasons = const {},
  });

  final DateTime day;

  /// 代號 → 分數。60 以上是有訊號，8～12 是觀察區
  final Map<String, double> scores;
  final int universe;
  final Set<String> pending;

  /// 有 [_filter] 那個訊號的代號。觀察區的都有（產業也是），所以怎麼切換，
  /// 觀察區的檔數都看得出讀到的是哪一天
  final Set<String> reasons;

  /// 分數由高到低、由低到高的有訊號代號（沒有歷史價時，預設排序也是分數由高到低）
  List<String> get descending => _ranked((a, b) => b.compareTo(a));
  List<String> get ascending => _ranked((a, b) => a.compareTo(b));

  List<String> _ranked(int Function(double, double) compare) => [
    for (final e
        in scores.entries.where((e) => e.value >= 60).toList()
          ..sort((a, b) => compare(a.value, b.value)))
      e.key,
  ];
}

const _filter = ScanFilter.institutionalBuyStreak;
const _industry = '半導體業';
const _otherIndustry = '金融業';

void main() {
  late _MockDb db;
  late _MockCachedDb cachedDb;
  late _FakeWatchlist watchlist;
  late ProviderContainer container;

  /// 讀取看到的內容（以讀取開始那一刻為準）
  late _Contents contents;
  late Map<String, Set<String>> industries;

  /// 停住的步驟、會失敗的步驟（都以讀取開始那一刻為準）
  late Map<String, Completer<void>> gates;
  late Set<String> failing;

  /// 開始過的讀取
  late List<String> reads;

  final symbols = [for (var i = 0; i < 60; i++) '${1000 + i}'];

  /// 第一天：1000 分數最高
  final day1 = _Contents(
    day: DateTime.utc(2026, 12, 24),
    scores: {for (final (i, s) in symbols.indexed) s: 90 - i * 0.5, '7001': 10},
    universe: 850,
    reasons: {'1003', '1004', '7001'},
  );

  /// 第二天：同一批股票、名次整個反過來
  final day2 = _Contents(
    day: DateTime.utc(2026, 12, 25),
    scores: {
      for (final (i, s) in symbols.indexed) s: 60 + i * 0.5,
      '7001': 10,
      '7002': 9,
    },
    universe: 900,
    pending: {MarketCode.twse},
    reasons: {'1010', '1011', '1012', '7001', '7002'},
  );

  Future<T> read<T>(String step, T Function() value) async {
    reads.add(step);
    final result = value();
    final gate = gates[step];
    final fails = failing.contains(step);
    await gate?.future;
    if (fails) throw Exception('$step 讀取失敗');
    return result;
  }

  /// 之後開始的 [step] 都停住，直到 [letGo]；[letNextPass] 之後開始的不停
  Completer<void> hold(String step) => gates[step] = Completer<void>();
  void letNextPass(String step) => gates.remove(step);
  Future<void> letGo(String step, [Completer<void>? held]) async {
    (held ?? gates[step]!).complete();
    if (held == null) gates.remove(step);
    await pumpEventQueue();
  }

  setUp(() {
    contents = day1;
    industries = {
      _industry: {
        for (var i = 0; i < 60; i += 6) '${1000 + i}',
        '7001',
        '7002',
      },
      _otherIndustry: {'1001', '1002', '7001', '7002'},
    };
    gates = {};
    failing = {};
    reads = [];
    db = _MockDb();
    cachedDb = _MockCachedDb();
    watchlist = _FakeWatchlist();
    final repo = _MockAnalysisRepo();
    final sync = _MockSync();

    when(() => repo.findLatestAnalyses(horizon: Horizon.long)).thenAnswer(
      (_) => read('analyses', () {
        final c = contents;
        return (
          targetDate: c.day,
          analyses: [
            for (final e in c.scores.entries)
              DailyAnalysisEntry(
                symbol: e.key,
                date: c.day,
                trendState: 'BULLISH',
                reversalState: 'NONE',
                scoreShort: e.value,
                scoreLong: e.value,
                computedAt: c.day,
              ),
          ],
        );
      }),
    );
    when(() => db.getLatestDataDate()).thenAnswer((_) async => contents.day);
    when(
      () => db.getLatestInstitutionalDate(),
    ).thenAnswer((_) async => contents.day);
    when(
      () => sync.getDisplayDataDate(any(), any()),
    ).thenAnswer((inv) => inv.positionalArguments[0] as DateTime);
    when(
      () => db.getTradeableUniverseCount(any()),
    ).thenAnswer((_) => read('universe', () => contents.universe));
    when(
      () => db.getInstitutionalPendingMarkets(any()),
    ).thenAnswer((_) async => contents.pending);
    when(
      () => db.getDistinctIndustries(),
    ).thenAnswer((_) async => industries.keys.toList());
    when(() => db.getSymbolsByIndustry(any())).thenAnswer((inv) {
      final industry = inv.positionalArguments[0] as String;
      return read('industry $industry', () => industries[industry]!);
    });
    when(
      () => db.getPriceHistoryBatch(
        any(),
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) async => {});
    when(
      () => db.getLatestPricesBatch(any()),
    ).thenAnswer((_) => read('latestPrices', () => {}));
    when(
      () => db.getWatchlist(),
    ).thenAnswer((_) => read('watchlist', () => []));
    when(() => cachedDb.getReasonsBatch(any(), any())).thenAnswer(
      (_) => read('reasons', () {
        final c = contents;
        return {
          for (final s in c.reasons)
            s: [
              DailyReasonEntry(
                symbol: s,
                date: c.day,
                rank: 1,
                reasonType: _filter.reasonCode!,
                evidenceJson: '{}',
                ruleScoreShort: 10,
                ruleScoreLong: 10,
              ),
            ],
        };
      }),
    );
    when(
      () => cachedDb.loadScanData(
        symbols: any(named: 'symbols'),
        analysisDate: any(named: 'analysisDate'),
        historyStart: any(named: 'historyStart'),
      ),
    ).thenAnswer(
      (_) => read(
        'list',
        () => (
          stocks: <String, StockMasterEntry>{},
          latestPrices: <String, DailyPriceEntry>{},
          reasons: <String, List<DailyReasonEntry>>{},
          priceHistories: <String, List<DailyPriceEntry>>{},
        ),
      ),
    );

    ScanNotifier.resetStaticIndustryCacheForTesting();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        cachedDbProvider.overrideWithValue(cachedDb),
        analysisRepositoryProvider.overrideWithValue(repo),
        dataSyncServiceProvider.overrideWithValue(sync),
        watchlistProvider.overrideWith(() => watchlist),
      ],
    );
    addTearDown(container.dispose);
  });

  ScanNotifier notifier() => container.read(scanProvider.notifier);
  ScanState state() => container.read(scanProvider);
  List<String> shown() => [for (final s in state().stocks) s.symbol];

  /// 標頭（日期、檔數、觀察區、法人未到）是 [c] 的，也不在任何一種載入中
  void expectSettledOn(_Contents c) {
    expect(state().dataDate, c.day);
    expect(state().tradeableUniverseCount, c.universe);
    expect(state().totalAnalyzedCount, 60);
    expect(state().observations, hasLength(c.scores.length - 60));
    expect(state().institutionalPendingMarkets, c.pending);
    expect(state().industries, industries.keys);
    expect(state().isLoading, isFalse);
    expect(state().isFiltering, isFalse);
    expect(state().isLoadingMore, isFalse);
    expect(state().error, isNull);
  }

  Future<void> loadFirst() async {
    await notifier().loadData();
    expect(shown(), day1.descending.take(50));
    expectSettledOn(day1);
  }

  /// 三種切換，與切換後 [_Contents] 應該排出來的完整清單
  final choices =
      <
        ({
          String what,
          void Function(ScanNotifier) choose,
          List<String> Function(_Contents) expected,
        })
      >[
        (
          what: '排序',
          choose: (n) => n.setSort(ScanSort.scoreAsc),
          expected: (c) => c.ascending,
        ),
        (
          what: '訊號篩選',
          choose: (n) => unawaited(n.setFilter(_filter)),
          expected: (c) => [
            for (final s in c.descending)
              if (c.reasons.contains(s)) s,
          ],
        ),
        (
          what: '產業',
          choose: (n) => unawaited(n.setIndustryFilter(_industry)),
          expected: (c) => [
            for (final s in c.descending)
              if (industries[_industry]!.contains(s)) s,
          ],
        ),
      ];

  for (final (:what, :choose, :expected) in choices) {
    group('切換$what', () {
      test('第一次載入還沒回來 → 維持載入中；回來後照新條件排，標頭是讀到的資料', () async {
        hold('universe');
        unawaited(notifier().loadData());
        await pumpEventQueue();

        choose(notifier());
        await pumpEventQueue();
        expect(state().isLoading, isTrue);
        expect(state().stocks, isEmpty);

        await letGo('universe');
        expect(shown(), expected(day1).take(50));
        expect(state().totalCount, expected(day1).length);
        expectSettledOn(day1);
        expect(reads.where((r) => r == 'analyses'), hasLength(1));
      });

      test('重新載入還沒回來 → 先用手上的資料排；回來後清單與標頭都換成新的', () async {
        await loadFirst();
        contents = day2;
        hold('analyses');
        unawaited(notifier().loadData());
        contents = day1;
        await pumpEventQueue();

        choose(notifier());
        await pumpEventQueue();
        expect(shown(), expected(day1).take(50));
        expect(state().dataDate, day1.day);
        expect(state().isLoading, isTrue);

        contents = day2;
        await letGo('analyses');
        expect(shown(), expected(day2).take(50));
        expect(state().totalCount, expected(day2).length);
        expectSettledOn(day2);
      });

      test('重新載入只剩第一頁還沒回來 → 用新讀到的資料排；晚回來的第一頁不蓋掉', () async {
        await loadFirst();
        contents = day2;
        // 觀察區先讀、第一頁後讀：放行觀察區，停住第一頁
        final observation = hold('list');
        unawaited(notifier().loadData());
        await pumpEventQueue();
        final firstPage = hold('list');
        await letGo('list', observation);
        letNextPass('list');

        choose(notifier());
        await pumpEventQueue();
        expect(shown(), expected(day2).take(50));
        expectSettledOn(day2);

        await letGo('list', firstPage);
        expect(shown(), expected(day2).take(50));
        expectSettledOn(day2);
      });

      test('第一次載入失敗之後 → 重新載入，照新條件排', () async {
        failing.add('universe');
        await notifier().loadData();
        expect(state().error, isNotNull);
        failing.clear();

        choose(notifier());
        expect(state().isLoading, isTrue);
        expect(state().error, isNull);
        await pumpEventQueue();

        expect(shown(), expected(day1).take(50));
        expectSettledOn(day1);
      });

      test('切換中、切換後讀取失敗 → 清單與觀察區都不留上一個條件的', () async {
        await loadFirst();
        failing.add('list');
        hold('list');
        choose(notifier());
        await pumpEventQueue();
        expect(state().isFiltering, isTrue);
        expect(shown(), isEmpty);
        expect(state().observations, isEmpty);

        await letGo('list');
        expect(state().error, isNotNull);
        expect(shown(), isEmpty);
        expect(state().observations, isEmpty);
      });

      test('還沒回來時捲到底 → 不會把下一頁接上來', () async {
        await loadFirst();
        hold('list');
        choose(notifier());
        await pumpEventQueue();

        unawaited(notifier().loadMore());
        await letGo('list');

        expect(shown(), expected(day1).take(50));
        expectSettledOn(day1);
      });

      test('重新載入讀到一半 → 載完再讀下一頁，跟第一頁接得起來', () async {
        await loadFirst();
        // 篩選與產業也要多過一頁
        final many = symbols.take(55).toSet();
        industries[_industry] = many;
        final next = _Contents(
          day: day2.day,
          scores: day2.scores,
          universe: day2.universe,
          reasons: many,
        );
        contents = next;
        hold('latestPrices');
        unawaited(notifier().loadData());
        await pumpEventQueue();

        choose(notifier());
        await letGo('latestPrices');
        expect(shown(), expected(next).take(50));
        expect(state().hasMore, isTrue);
        await notifier().loadMore();

        expect(shown(), expected(next));
        expect(state().hasMore, isFalse);
      });

      test('上一次的錯誤一切換就不再顯示', () async {
        await loadFirst();
        failing.add('list');
        await notifier().loadMore();
        expect(state().error, isNotNull);
        failing.clear();

        choose(notifier());
        expect(state().error, isNull);
        await pumpEventQueue();
        expect(state().error, isNull);
      });

      test('用手上的資料排失敗、重新載入還沒回來 → 不顯示錯誤，由它收尾', () async {
        await loadFirst();
        contents = day2;
        hold('analyses');
        unawaited(notifier().loadData());
        failing.add('list');

        choose(notifier());
        await pumpEventQueue();
        expect(state().error, isNull);
        expect(state().isLoading, isTrue);

        failing.clear();
        await letGo('analyses');
        expect(shown(), expected(day2).take(50));
        expectSettledOn(day2);
      });
    });
  }

  test('重新載入正在查產業名單時選回不限 → 之後載入更多是全部，不是那個產業的', () async {
    await loadFirst();
    await notifier().setIndustryFilter(_industry);
    await pumpEventQueue();
    hold('industry $_industry');
    unawaited(notifier().loadData());
    await pumpEventQueue();

    unawaited(notifier().setIndustryFilter(null));
    await letGo('industry $_industry');
    await notifier().loadMore();

    expect(shown(), day1.descending);
  });

  group('產業名單查詢失敗之後改排序', () {
    Future<void> failOtherIndustry() async {
      await loadFirst();
      await notifier().setIndustryFilter(_industry);
      await pumpEventQueue();
      expect(shown(), isNotEmpty);
      failing.add('industry $_otherIndustry');
      await notifier().setIndustryFilter(_otherIndustry);
      await pumpEventQueue();
      expect(state().error, isNotNull);
    }

    test('這次查得到 → 是選的那個產業，不是上一個', () async {
      await failOtherIndustry();
      failing.clear();

      notifier().setSort(ScanSort.scoreAsc);
      await pumpEventQueue();

      expect(state().industryFilter, _otherIndustry);
      expect(shown(), ['1002', '1001']);
      expectSettledOn(day1);
    });

    test('還是失敗 → 仍是錯誤，不顯示上一個產業的清單', () async {
      await failOtherIndustry();

      notifier().setSort(ScanSort.scoreAsc);
      await pumpEventQueue();

      expect(shown(), isEmpty);
      expect(state().error, isNotNull);
      expect(state().isFiltering, isFalse);
    });
  });

  test('切換還沒回來時整頁重新載入、結果一檔都沒有 → 不停在切換中', () async {
    await loadFirst();
    final list = hold('list');
    notifier().setSort(ScanSort.scoreAsc);
    await pumpEventQueue();
    expect(state().isFiltering, isTrue);

    letNextPass('list');
    contents = _Contents(day: day2.day, scores: const {});
    await notifier().loadData();
    await letGo('list', list);

    expect(shown(), isEmpty);
    expect(state().isFiltering, isFalse);
    expect(state().isLoading, isFalse);
    expect(state().hasMore, isFalse);
    expect(state().dataDate, day2.day);
  });

  group('兩次整頁載入', () {
    test('先前那次失敗 → 後來那次仍在載入中、不顯示錯誤', () async {
      final first = hold('universe');
      failing.add('universe');
      unawaited(notifier().loadData());
      await pumpEventQueue();
      failing.clear();
      final second = hold('universe');
      unawaited(notifier().loadData());
      await pumpEventQueue();

      await letGo('universe', first);
      expect(state().isLoading, isTrue);
      expect(state().error, isNull);

      await letGo('universe', second);
      expect(shown(), day1.descending.take(50));
      expectSettledOn(day1);
    });

    test('先前那次晚回來 → 不蓋掉後來那次的', () async {
      final first = hold('universe');
      unawaited(notifier().loadData());
      await pumpEventQueue();
      letNextPass('universe');
      contents = day2;
      await notifier().loadData();
      expectSettledOn(day2);

      await letGo('universe', first);
      await notifier().loadMore();
      expect(shown(), day2.descending);
      expectSettledOn(day2);
    });
  });

  group('讀訊號原因', () {
    test('失敗 → 顯示錯誤、可以重試，不是按了沒反應', () async {
      await loadFirst();
      failing.add('reasons');

      await notifier().setFilter(_filter);
      await pumpEventQueue();
      expect(state().filter, _filter);
      expect(shown(), isEmpty);
      expect(state().error, isNotNull);
      expect(state().isFiltering, isFalse);

      failing.clear();
      await notifier().loadData();
      expect(shown(), ['1003', '1004']);
      expectSettledOn(day1);
    });

    test('還沒回來就按「全部」→ 是全部', () async {
      await loadFirst();
      hold('reasons');
      unawaited(notifier().setFilter(_filter));
      await pumpEventQueue();
      expect(state().filter, _filter);
      expect(state().isFiltering, isTrue);

      unawaited(notifier().setFilter(ScanFilter.all));
      await letGo('reasons');

      expect(state().filter, ScanFilter.all);
      expect(shown(), day1.descending.take(50));
      expectSettledOn(day1);
    });

    test('還沒回來就整頁重新載入到新的一天 → 用新一天的原因篩，再切換排序也是', () async {
      await loadFirst();
      final oldReasons = hold('reasons');
      unawaited(notifier().setFilter(_filter));
      await pumpEventQueue();
      letNextPass('reasons');
      contents = day2;
      await notifier().loadData();
      expect(shown(), ['1012', '1011', '1010']);

      await letGo('reasons', oldReasons);
      expect(shown(), ['1012', '1011', '1010']);
      notifier().setSort(ScanSort.scoreAsc);
      await pumpEventQueue();
      expect(shown(), ['1010', '1011', '1012']);
      expectSettledOn(day2);
    });
  });

  group('載入更多還沒回來', () {
    test('整頁重新載入讀完、第一頁失敗 → 留著原本的清單，之後還能再載入更多', () async {
      await loadFirst();
      final more = hold('list');
      unawaited(notifier().loadMore());
      await pumpEventQueue();
      expect(state().isLoadingMore, isTrue);
      letNextPass('list');
      failing.add('list');
      // 沒有觀察區：整頁載入只有第一頁會讀清單資料
      contents = _Contents(
        day: day2.day,
        scores: {...day2.scores}..removeWhere((_, score) => score < 60),
      );
      await notifier().loadData();
      expect(state().error, isNotNull);
      expect(state().isLoading, isFalse);
      expect(state().isLoadingMore, isFalse);
      expect(shown(), day1.descending.take(50));

      failing.clear();
      await letGo('list', more);
      expect(shown(), day1.descending.take(50));

      clearInteractions(cachedDb);
      await notifier().loadMore();
      expect(shown(), day1.descending);
      // 接在第一天的清單後面，資料也要是第一天的
      final read = verify(
        () => cachedDb.loadScanData(
          symbols: any(named: 'symbols'),
          analysisDate: captureAny(named: 'analysisDate'),
          historyStart: any(named: 'historyStart'),
        ),
      ).captured;
      expect(read, [DateTime(2026, 12, 24)]);
    });

    test('整頁重新載入沒讀到資料就失敗 → 清單沒換，那一頁照樣接上', () async {
      await loadFirst();
      final more = hold('list');
      unawaited(notifier().loadMore());
      await pumpEventQueue();
      failing.add('analyses');
      await notifier().loadData();
      expect(state().error, isNotNull);

      await letGo('list', more);

      expect(shown(), day1.descending);
      expect(state().isLoadingMore, isFalse);
      expect(state().error, isNotNull);
    });

    test('整頁重新載入先回來 → 是新的第一頁，那一頁不接上，之後還能再載入更多', () async {
      await loadFirst();
      final more = hold('list');
      unawaited(notifier().loadMore());
      await pumpEventQueue();
      letNextPass('list');
      contents = day2;
      await notifier().loadData();
      expectSettledOn(day2);

      await letGo('list', more);
      expect(shown(), day2.descending.take(50));

      await notifier().loadMore();
      expect(shown(), day2.descending);
    });

    test('整頁重新載入還在讀時那一頁失敗 → 不顯示錯誤，讀完也沒有', () async {
      await loadFirst();
      failing.add('list');
      final more = hold('list');
      unawaited(notifier().loadMore());
      await pumpEventQueue();
      failing.clear();
      letNextPass('list');
      contents = day2;
      hold('universe');
      unawaited(notifier().loadData());
      await pumpEventQueue();

      await letGo('list', more);
      expect(state().error, isNull);
      expect(state().isLoadingMore, isFalse);

      await letGo('universe');
      expect(shown(), day2.descending.take(50));
      expectSettledOn(day2);
    });

    test('又捲到一次底 → 只讀一次；全部載完之後再捲到底什麼都不做', () async {
      await loadFirst();
      hold('list');
      unawaited(notifier().loadMore());
      unawaited(notifier().loadMore());
      await letGo('list');
      expect(shown(), day1.descending);

      final before = state();
      await notifier().loadMore();
      expect(state(), same(before));
    });

    test('切換後新清單也在載入更多 → 先前那次回來不影響它', () async {
      await loadFirst();
      final oldMore = hold('list');
      unawaited(notifier().loadMore());
      await pumpEventQueue();
      letNextPass('list');
      notifier().setSort(ScanSort.scoreAsc);
      await pumpEventQueue();
      expect(state().isLoadingMore, isFalse);

      hold('list');
      unawaited(notifier().loadMore());
      await pumpEventQueue();
      await letGo('list', oldMore);
      expect(state().isLoadingMore, isTrue);
      expect(shown(), day1.ascending.take(50));

      await letGo('list');
      expect(shown(), day1.ascending);
      expectSettledOn(day1);
    });
  });

  group('星號', () {
    bool starred(String symbol) => [
      ...state().stocks,
      ...state().observations,
    ].singleWhere((s) => s.symbol == symbol).isInWatchlist;

    for (final (what, symbol, holdAt) in [
      ('讀自選', '1000', () async => hold('watchlist')),
      ('讀觀察區', '7001', () async => hold('list')),
      (
        '讀第一頁',
        '1000',
        () async {
          // 觀察區先讀、第一頁後讀
          final observation = hold('list');
          scheduleMicrotask(() async {
            await pumpEventQueue();
            hold('list');
            observation.complete();
          });
        },
      ),
    ]) {
      test('整頁重新載入停在$what時加自選 → 載完星號還在，再按一次是移除', () async {
        await loadFirst();
        await holdAt();
        final reload = notifier().loadData();
        await pumpEventQueue(times: 60);
        expect(state().isLoading, isTrue);

        await notifier().toggleWatchlist(symbol);
        expect(starred(symbol), isTrue);
        for (final step in gates.keys.toList()) {
          await letGo(step);
        }
        await reload;

        expect(starred(symbol), isTrue);
        await notifier().toggleWatchlist(symbol);
        expect(watchlist.calls, ['add $symbol', 'remove $symbol']);
        expect(starred(symbol), isFalse);
      });
    }

    test('讀清單途中在別的畫面改了自選 → 第一頁、下一頁、觀察區都照改過的標', () async {
      hold('list');
      final load = notifier().loadData();
      await pumpEventQueue();
      watchlist.emit({'7001'});
      await letGo('list');
      await load;
      expect(starred('7001'), isTrue);

      hold('list');
      notifier().setSort(ScanSort.scoreAsc);
      await pumpEventQueue();
      watchlist.emit({'1059'});
      await letGo('list');
      expect(starred('1059'), isTrue);
      expect(starred('7001'), isFalse);

      hold('list');
      unawaited(notifier().loadMore());
      await pumpEventQueue();
      watchlist.emit({'1000'});
      await letGo('list');
      expect(shown().last, '1000');
      expect(starred('1000'), isTrue);
      expect(starred('1059'), isFalse);
    });

    test('整頁重新載入停在讀觀察區時在別的畫面改了自選 → 以改過的為準', () async {
      await loadFirst();
      hold('list');
      final reload = notifier().loadData();
      await pumpEventQueue();
      watchlist.emit({'1000'});
      await letGo('list');
      await reload;

      expect(starred('1000'), isTrue);
      await notifier().toggleWatchlist('1000');
      expect(watchlist.calls, ['remove 1000']);
    });

    test('在別的畫面改了自選 → 清單與觀察區的卡片馬上跟著變', () async {
      await loadFirst();

      watchlist.emit({'1000', '7001'});
      await pumpEventQueue();

      expect(starred('1000'), isTrue);
      expect(starred('7001'), isTrue);
    });

    for (final (what, step, start) in [
      ('載入更多', 'list', (ScanNotifier n) => n.loadMore()),
      ('切換條件', 'reasons', (ScanNotifier n) => n.setFilter(_filter)),
      ('重新載入', 'universe', (ScanNotifier n) => n.loadData()),
    ]) {
      test('$what失敗之後按星號成功 → 那個錯誤還在', () async {
        await loadFirst();
        failing.add(step);
        await start(notifier());
        final error = state().error;
        expect(error, isNotNull, reason: '前提');

        await notifier().toggleWatchlist('1000');

        expect(watchlist.calls, ['add 1000']);
        expect(state().error, error);
      });

      test('星號還沒寫完時$what失敗 → 寫完之後那個錯誤還在', () async {
        await loadFirst();
        final held = watchlist.held = Completer<void>();
        final toggle = notifier().toggleWatchlist('1000');
        failing.add(step);
        await start(notifier());
        final error = state().error;
        expect(error, isNotNull, reason: '前提');

        held.complete();
        await toggle;

        expect(state().error, error);
      });
    }

    for (final (action, message) in [
      ('加入', S.watchlistAddFailed),
      ('移除', S.watchlistRemoveFailed),
    ]) {
      for (final hasError in [false, true]) {
        test('$action失敗、${hasError ? '已經有' : '沒有'}讀取的錯誤 → '
            '丟出說得出原因的例外，讀取的錯誤與星號都不變', () async {
          await loadFirst();
          if (action == '移除') await notifier().toggleWatchlist('1000');
          if (hasError) {
            failing.add('list');
            await notifier().loadMore();
          }
          final error = state().error;
          expect(error, hasError ? isNotNull : isNull, reason: '前提');
          final wasStarred = starred('1000');
          expect(wasStarred, action == '移除', reason: '前提');

          watchlist.fails = true;
          await expectLater(
            notifier().toggleWatchlist('1000'),
            throwsA(
              isA<StateError>().having((e) => e.message, 'message', message),
            ),
          );

          expect(state().error, error);
          expect(starred('1000'), wasStarred);
        });
      }

      test('$action失敗、自選寫了原因 → 例外的訊息就是那個原因', () async {
        await loadFirst();
        if (action == '移除') await notifier().toggleWatchlist('1000');

        watchlist
          ..fails = true
          ..failure = '資料庫忙碌';
        await expectLater(
          notifier().toggleWatchlist('1000'),
          throwsA(
            isA<StateError>().having((e) => e.message, 'message', '資料庫忙碌'),
          ),
        );
        expect(starred('1000'), action == '移除');
      });
    }

    test('觀察區的卡片按了也跟著變，切換排序後還在', () async {
      await loadFirst();

      await notifier().toggleWatchlist('7001');
      expect(starred('7001'), isTrue);

      notifier().setSort(ScanSort.scoreAsc);
      await pumpEventQueue();
      expect(starred('7001'), isTrue);
    });
  });

  for (final (what, step, start) in [
    ('整頁載入', 'universe', (ScanNotifier n) => n.loadData()),
    ('整頁載入最後一步', 'list', (ScanNotifier n) => n.loadData()),
    ('第一頁', 'list', (ScanNotifier n) => n.setFilter(_filter)),
    ('載入更多', 'list', (ScanNotifier n) => n.loadMore()),
  ]) {
    for (final fails in [false, true]) {
      test('$what還沒回來 provider 就收掉，之後${fails ? '失敗' : '回來'} → 不拋例外', () async {
        await loadFirst();
        final held = hold(step);
        if (fails) failing.add(step);
        final pending = start(notifier());
        await pumpEventQueue();

        container.dispose();
        held.complete();

        await expectLater(pending, completes);
      });
    }
  }
}
