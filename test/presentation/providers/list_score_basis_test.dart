// 同一檔股票在掃描頁與自選頁的卡片是同一個分數。兩頁的卡片長得一樣，用不同的
// 權重算會看到兩個數字。真的資料庫，從每日分析一路讀到兩頁拿的資料。
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/lru_cache.dart';
import 'package:daredevil/core/utils/taiwan_time.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/cached_accessor.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/scan_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';

class _FakeSettings extends SettingsNotifier {
  @override
  SettingsState build() => const SettingsState();
}

void main() {
  final day = DateTime(2026, 12, 31);

  /// 代號 → 5 日、60 日的總分
  const scores = {
    '1111': (0.0, 25.0),
    '2222': (57.0, 80.0),
    '3333': (51.0, 51.0),
    '4444': (35.0, 28.0),
  };

  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    TaiwanTime.debugNowOverride = () => DateTime(2027, 1, 2, 10);
    db = AppDatabase.forTesting();
    await db.upsertStocks([
      for (final symbol in scores.keys)
        StockMasterCompanion.insert(
          symbol: symbol,
          name: '股$symbol',
          market: 'TWSE',
        ),
    ]);
    await db.insertPrices([
      for (final symbol in scores.keys)
        for (final (date, close) in [
          (DateTime(2026, 12, 30), 98.0),
          (day, 100.0),
        ])
          DailyPriceCompanion.insert(
            symbol: symbol,
            date: date,
            close: Value(close),
            volume: const Value(1000000),
          ),
    ]);
    for (final MapEntry(key: symbol, value: (short, long)) in scores.entries) {
      await db.insertAnalysis(
        DailyAnalysisCompanion.insert(
          symbol: symbol,
          date: day,
          trendState: 'UP',
          scoreShort: Value(short),
          scoreLong: Value(long),
        ),
      );
    }
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        cachedDbProvider.overrideWithValue(
          CachedDatabaseAccessor(
            db: db,
            cache: BatchQueryCacheManager(
              maxSize: 50,
              ttl: const Duration(seconds: 30),
            ),
          ),
        ),
        settingsProvider.overrideWith(_FakeSettings.new),
      ],
    );
  });

  tearDown(() async {
    TaiwanTime.debugNowOverride = null;
    container.dispose();
    await db.close();
  });

  Future<Map<String, double>> scanScores() async {
    await container.read(scanProvider.notifier).loadData();
    final state = container.read(scanProvider);
    expect(state.error, isNull);
    return {for (final s in state.stocks) s.symbol: s.score};
  }

  Map<String, double?> watchlistScores() {
    final state = container.read(watchlistProvider);
    expect(state.error, isNull);
    return {for (final i in state.items) i.symbol: i.score};
  }

  test('🚨 自選頁整頁載入：每一檔的分數跟掃描頁相同', () async {
    for (final symbol in scores.keys) {
      await db.addToWatchlist(symbol);
    }
    final scan = await scanScores();
    expect(scan, hasLength(scores.length), reason: '前提：四檔都在掃描頁');

    await container.read(watchlistProvider.notifier).loadData();

    expect(watchlistScores(), scan);
  });

  test('🚨 剛加進自選的那一檔也相同', () async {
    final scan = await scanScores();

    for (final symbol in scores.keys) {
      await container.read(watchlistProvider.notifier).addStock(symbol);
    }

    expect(watchlistScores(), scan);
  });

  // 每日更新先寫價格、後評分；這中間價格比分析新一天
  group('價格已經有隔天的、分析還沒有', () {
    setUp(() async {
      await db.insertPrices([
        for (final symbol in scores.keys)
          DailyPriceCompanion.insert(
            symbol: symbol,
            date: DateTime(2027, 1, 1),
            close: const Value(106),
            volume: const Value(1000000),
          ),
      ]);
    });

    test('🚨 剛加進自選的那一檔，分數照樣跟掃描頁相同', () async {
      final scan = await scanScores();
      expect(scan, hasLength(scores.length), reason: '前提：掃描頁還是前一天的分析');

      for (final symbol in scores.keys) {
        await container.read(watchlistProvider.notifier).addStock(symbol);
      }

      expect(watchlistScores(), scan);
    });

    // 分析停在前一天，價格就也要停在前一天，不然同一張卡片混了兩天
    test('🚨 剛加進自選的那張卡片，跟重新整理之後的相同', () async {
      List<Object?> card() {
        final item = container.read(watchlistProvider).items.single;
        return [
          item.score,
          item.trendState,
          item.latestClose,
          item.priceChange,
          item.priceChangeAmount,
          item.priceDate,
          item.recentPrices,
          item.reasons,
        ];
      }

      await container.read(watchlistProvider.notifier).addStock('2222');
      final added = card();
      await container.read(watchlistProvider.notifier).loadData();

      expect(container.read(watchlistProvider).error, isNull);
      expect(card().take(3), [80.0, 'UP', 100.0], reason: '前提：都是分析那一天的');
      expect(added, card());
    });
  });
}
