// 今日訊號「法人未到」：跟推薦清單讀同一個分析日
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/scoring_mode.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/cached_accessor.dart';
import 'package:daredevil/data/database/dao/analysis_dao.dart';
import 'package:daredevil/data/repositories/analysis_repository.dart';
import 'package:daredevil/presentation/providers/data_update_epoch_provider.dart';
import 'package:daredevil/presentation/providers/mode_recommendation_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';

class MockAppDatabase extends Mock implements AppDatabase {}

class MockCachedDatabaseAccessor extends Mock
    implements CachedDatabaseAccessor {}

class MockAnalysisRepository extends Mock implements AnalysisRepository {}

void main() {
  late MockAppDatabase db;
  late MockCachedDatabaseAccessor cachedDb;
  late MockAnalysisRepository repo;
  late ProviderContainer container;

  // 價格已經到 24 日、分析還停在 23 日：要看 23 日
  final priceDate = DateTime(2026, 12, 24);
  final analysisDate = DateTime(2026, 12, 23);

  setUpAll(() {
    registerFallbackValue(<String>[]);
    registerFallbackValue(analysisDate);
  });

  setUp(() {
    db = MockAppDatabase();
    cachedDb = MockCachedDatabaseAccessor();
    repo = MockAnalysisRepository();
    when(() => db.getLatestDataDate()).thenAnswer((_) async => priceDate);
    when(
      () => db.getInstitutionalPendingMarkets(any()),
    ).thenAnswer((_) async => {MarketCode.tpex});
    when(
      () => db.getInstitutionalPendingMarkets(analysisDate),
    ).thenAnswer((_) async => {MarketCode.twse});
    when(() => db.getActiveWarningsMapBatch(any())).thenAnswer((_) async => {});
    when(
      () => repo.findLatestAnalysisDate(),
    ).thenAnswer((_) async => analysisDate);
    when(() => repo.getMarketRegime(any())).thenAnswer((_) async => null);
    when(
      () => repo.getModeStockScores(any(), any()),
    ).thenAnswer((_) async => const <ModeStockScore>[]);
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        cachedDbProvider.overrideWithValue(cachedDb),
        analysisRepositoryProvider.overrideWithValue(repo),
      ],
    );
  });

  tearDown(() => container.dispose());

  /// 推薦清單算完之後同步讀，跟畫面一樣
  Future<Set<String>> pending() async {
    await container.read(
      modeRecommendationsProvider(ScoringMode.strengthObserve).future,
    );
    return container.read(institutionalPendingMarketsProvider);
  }

  test('沒有任何推薦也照樣回報；看的是分析日、不是最新價格日', () async {
    expect(await pending(), {MarketCode.twse});
  });

  test('有推薦時也回報', () async {
    when(() => repo.getModeStockScores(any(), any())).thenAnswer((inv) async {
      final codes = inv.positionalArguments[1] as List<String>;
      return codes.contains('VOLUME_SPIKE')
          ? const [
              ModeStockScore(
                symbol: 'AAA',
                modeScoreShort: 40,
                modeScoreLong: 40,
              ),
            ]
          : const <ModeStockScore>[];
    });
    when(
      () => cachedDb.loadStockListData(
        symbols: any(named: 'symbols'),
        analysisDate: any(named: 'analysisDate'),
        historyStart: any(named: 'historyStart'),
      ),
    ).thenAnswer(
      (_) async => (
        stocks: {
          'AAA': StockMasterEntry(
            symbol: 'AAA',
            name: '甲',
            market: MarketCode.twse,
            industry: '電子工業',
            isActive: true,
            updatedAt: analysisDate,
          ),
        },
        latestPrices: <String, DailyPriceEntry>{},
        analyses: <String, DailyAnalysisEntry>{},
        reasons: <String, List<DailyReasonEntry>>{},
        priceHistories: <String, List<DailyPriceEntry>>{},
      ),
    );
    expect(await pending(), {MarketCode.twse});
    expect(
      await container.read(
        modeRecommendationsProvider(ScoringMode.strengthObserve).future,
      ),
      hasLength(1),
      reason: '前提：走的是有推薦的那條回傳',
    );
  });

  test('沒有分析日（全新安裝）→ 空集合', () async {
    when(() => repo.findLatestAnalysisDate()).thenAnswer((_) async => null);
    expect(await pending(), isEmpty);
  });

  test('資料更新後重新讀', () async {
    expect(await pending(), {MarketCode.twse});
    when(
      () => db.getInstitutionalPendingMarkets(any()),
    ).thenAnswer((_) async => {});
    container.read(dataUpdateEpochProvider.notifier).bump();
    expect(await pending(), isEmpty);
  });
}
