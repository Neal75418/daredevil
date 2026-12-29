import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages, 換掉存檔的平台實作才測得到寫入失敗
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/cached_accessor.dart';
import 'package:daredevil/data/database/dao/user_dao.dart';
import 'package:daredevil/data/repositories/analysis_repository.dart';
import 'package:daredevil/data/repositories/insider_repository.dart';
import 'package:daredevil/data/repositories/warning_repository.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';

class MockAppDatabase extends Mock implements AppDatabase {}

class MockCachedDatabaseAccessor extends Mock
    implements CachedDatabaseAccessor {}

class MockWarningRepository extends Mock implements WarningRepository {}

class MockAnalysisRepository extends Mock implements AnalysisRepository {}

class MockInsiderRepository extends Mock implements InsiderRepository {}

class _FakeSettings extends SettingsNotifier {
  @override
  SettingsState build() => const SettingsState();
}

/// 寫入可以設成失敗的存檔
class _FlakyStore extends InMemorySharedPreferencesStore {
  _FlakyStore() : super.empty();

  /// null＝正常寫入；false＝回報沒寫成；其他＝拋出
  Object? failure;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    switch (failure) {
      case null:
        return super.setValue(valueType, key, value);
      case false:
        return false;
      case final Object error:
        throw error;
    }
  }
}

const _keySort = 'watchlist_sort';
const _keyGroup = 'watchlist_group';
const _keyCollapsed = 'watchlist_collapsed_groups';

void main() {
  late MockAppDatabase mockDb;
  late ProviderContainer container;

  /// 自選有兩檔：1101 先加入、2330 後加入
  setUp(() {
    mockDb = MockAppDatabase();
    final mockCachedDb = MockCachedDatabaseAccessor();
    final mockWarningRepo = MockWarningRepository();
    final mockInsiderRepo = MockInsiderRepository();
    final mockAnalysisRepo = MockAnalysisRepository();

    when(
      () => mockAnalysisRepo.findLatestAnalysisDate(),
    ).thenAnswer((_) async => DateTime(2026, 10, 5));
    when(() => mockDb.getWatchlistWithGroups()).thenAnswer(
      (_) async => [
        WatchlistWithGroup(
          entry: WatchlistEntry(symbol: '1101', createdAt: DateTime(2026, 9)),
        ),
        WatchlistWithGroup(
          entry: WatchlistEntry(
            symbol: '2330',
            createdAt: DateTime(2026, 9, 2),
          ),
        ),
      ],
    );
    when(() => mockDb.getWatchlistGroups()).thenAnswer((_) async => []);
    when(
      () => mockCachedDb.loadStockListData(
        symbols: any(named: 'symbols'),
        analysisDate: any(named: 'analysisDate'),
        historyStart: any(named: 'historyStart'),
      ),
    ).thenAnswer(
      (_) async => (
        stocks: <String, StockMasterEntry>{},
        latestPrices: <String, DailyPriceEntry>{},
        analyses: <String, DailyAnalysisEntry>{},
        reasons: <String, List<DailyReasonEntry>>{},
        priceHistories: <String, List<DailyPriceEntry>>{},
      ),
    );
    when(
      () => mockWarningRepo.getWatchlistWarnings(any()),
    ).thenAnswer((_) async => {});
    when(
      () => mockInsiderRepo.getWatchlistHighPledgeStocks(
        any(),
        threshold: any(named: 'threshold'),
      ),
    ).thenAnswer((_) async => {});

    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(mockDb),
        cachedDbProvider.overrideWithValue(mockCachedDb),
        warningRepositoryProvider.overrideWithValue(mockWarningRepo),
        insiderRepositoryProvider.overrideWithValue(mockInsiderRepo),
        analysisRepositoryProvider.overrideWithValue(mockAnalysisRepo),
        settingsProvider.overrideWith(_FakeSettings.new),
      ],
    );
    addTearDown(container.dispose);
  });

  WatchlistNotifier notifier() => container.read(watchlistProvider.notifier);
  WatchlistState state() => container.read(watchlistProvider);
  List<String> order() => [for (final i in state().items) i.symbol];

  /// 等存檔寫完
  Future<SharedPreferences> savedPrefs() async {
    await pumpEventQueue();
    return SharedPreferences.getInstance();
  }

  group('選了就存起來', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('排序', () async {
      notifier().setSort(WatchlistSort.scoreDesc);

      expect((await savedPrefs()).getString(_keySort), 'scoreDesc');
    });

    test('分組方式', () async {
      notifier().setGroup(WatchlistGroup.trend);

      expect((await savedPrefs()).getString(_keyGroup), 'trend');
    });

    test('收合一組；再按一次展開，存檔也拿掉', () async {
      notifier().toggleGroupCollapsed('trend:up');
      notifier().toggleGroupCollapsed('status:quiet');

      expect(state().collapsedGroups, {'trend:up', 'status:quiet'});
      expect((await savedPrefs()).getStringList(_keyCollapsed), [
        'trend:up',
        'status:quiet',
      ]);

      notifier().toggleGroupCollapsed('trend:up');

      expect(state().collapsedGroups, {'status:quiet'});
      expect((await savedPrefs()).getStringList(_keyCollapsed), [
        'status:quiet',
      ]);
    });
  });

  group('存檔寫不進去', () {
    late _FlakyStore store;
    late List<String> warnings;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      store = _FlakyStore();
      SharedPreferencesStorePlatform.instance = store;
      warnings = [];
      AppLogger.setSentryDelegates(
        breadcrumb: (message, _, _, _) => warnings.add(message),
      );
      addTearDown(AppLogger.setSentryDelegates);
    });

    for (final (how, failure) in [
      ('拋出例外', StateError('disk full')),
      ('回報沒寫成', false),
    ]) {
      test('$how → 畫面上的選擇照樣生效、記一筆警告，下一次照常寫入', () async {
        store.failure = failure;
        notifier().setSort(WatchlistSort.scoreDesc);
        await pumpEventQueue();

        expect(state().sort, WatchlistSort.scoreDesc);
        expect(warnings, ['[WatchlistNotifier] 儲存自選頁的排序與分組失敗']);

        store.failure = null;
        notifier().setGroup(WatchlistGroup.trend);
        await pumpEventQueue();

        expect(await store.getAll(), {'flutter.$_keyGroup': 'trend'});
        expect(warnings, hasLength(1));
      });
    }
  });

  group('第一次載入時還原', () {
    test('沒存過 → 預設：新加入的在前、不分組、沒有收合', () async {
      SharedPreferences.setMockInitialValues({});

      await notifier().loadData();

      expect(state().sort, WatchlistSort.addedDesc);
      expect(state().group, WatchlistGroup.none);
      expect(state().collapsedGroups, isEmpty);
      expect(order(), ['2330', '1101']);
    });

    test('上次的排序、分組方式、收合的分組；清單照還原的排序排', () async {
      SharedPreferences.setMockInitialValues({
        _keySort: 'addedAsc',
        _keyGroup: 'trend',
        _keyCollapsed: ['trend:up', 'category:3'],
      });

      await notifier().loadData();

      expect(state().sort, WatchlistSort.addedAsc);
      expect(state().group, WatchlistGroup.trend);
      expect(state().collapsedGroups, {'trend:up', 'category:3'});
      expect(order(), ['1101', '2330']);
    });

    test('存的名稱不認得 → 那一項用預設，其他照還原', () async {
      SharedPreferences.setMockInitialValues({
        _keySort: 'byMarketCap',
        _keyGroup: 'trend',
      });

      await notifier().loadData();

      expect(state().sort, WatchlistSort.addedDesc);
      expect(state().group, WatchlistGroup.trend);
    });

    test('讀偏好時拋錯（存的型別不對）→ 清單照樣載入、用預設', () async {
      SharedPreferences.setMockInitialValues({_keySort: 7});

      await notifier().loadData();

      expect(state().error, isNull);
      expect(state().isLoading, isFalse);
      expect(state().sort, WatchlistSort.addedDesc);
      expect(order(), ['2330', '1101']);
    });

    test('只還原一次：之後重新載入不再讀存檔', () async {
      SharedPreferences.setMockInitialValues({_keySort: 'addedAsc'});
      await notifier().loadData();
      SharedPreferences.setMockInitialValues({_keySort: 'nameAsc'});

      await notifier().loadData();

      expect(state().sort, WatchlistSort.addedAsc);
    });

    test('provider 重建後（畫面回到預設）下一次載入再還原一次', () async {
      SharedPreferences.setMockInitialValues({_keySort: 'addedAsc'});
      await notifier().loadData();
      container.invalidate(watchlistProvider);
      expect(state().sort, WatchlistSort.addedDesc);

      await notifier().loadData();

      expect(state().sort, WatchlistSort.addedAsc);
    });

    test('還原到一半 provider 被丟棄 → 安靜結束：不讀資料庫、不記警告', () async {
      final warnings = <String>[];
      AppLogger.setSentryDelegates(
        breadcrumb: (message, _, _, _) => warnings.add(message),
      );
      addTearDown(AppLogger.setSentryDelegates);
      SharedPreferences.setMockInitialValues({_keySort: 'addedAsc'});
      final n = notifier();

      final loading = n.loadData();
      container.dispose();
      await loading;

      expect(warnings, isEmpty);
      verifyNever(() => mockDb.getWatchlistWithGroups());
    });
  });
}
