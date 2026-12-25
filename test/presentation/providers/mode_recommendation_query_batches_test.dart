import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/scoring_mode.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/cached_accessor.dart';
import 'package:daredevil/data/database/dao/analysis_dao.dart';
import 'package:daredevil/data/repositories/analysis_repository.dart';
import 'package:daredevil/domain/models/market_regime.dart';
import 'package:daredevil/presentation/providers/mode_recommendation_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';

class _MockDb extends Mock implements AppDatabase {}

class _MockCachedDb extends Mock implements CachedDatabaseAccessor {}

class _MockAnalysisRepo extends Mock implements AnalysisRepository {}

/// 今日訊號的查詢分批一起送出。
///
/// 所有查詢在同一條資料庫連線上排隊，前一個查完才送下一個的話，每一步都要
/// 重新排到隊伍最後面——剛開 App 時前面排著好幾秒的查詢。
void main() {
  late _MockDb db;
  late _MockCachedDb cachedDb;
  late _MockAnalysisRepo repo;
  late ProviderContainer container;
  final day = DateTime(2026, 7, 16);

  setUpAll(() {
    registerFallbackValue(<String>[]);
    registerFallbackValue(day);
  });

  const emptyData = (
    stocks: <String, StockMasterEntry>{},
    latestPrices: <String, DailyPriceEntry>{},
    analyses: <String, DailyAnalysisEntry>{},
    reasons: <String, List<DailyReasonEntry>>{},
    priceHistories: <String, List<DailyPriceEntry>>{},
  );

  setUp(() {
    db = _MockDb();
    cachedDb = _MockCachedDb();
    repo = _MockAnalysisRepo();
    when(() => repo.findLatestAnalysisDate()).thenAnswer((_) async => day);
    when(() => repo.getMarketRegime(any())).thenAnswer((_) async => null);
    when(
      () => db.getInstitutionalPendingMarkets(any()),
    ).thenAnswer((_) async => {});
    when(() => repo.getModeStockScores(any(), any())).thenAnswer(
      (_) async => const [
        ModeStockScore(symbol: '2330', modeScoreShort: 50, modeScoreLong: 50),
      ],
    );
    when(
      () => cachedDb.loadStockListData(
        symbols: any(named: 'symbols'),
        analysisDate: any(named: 'analysisDate'),
        historyStart: any(named: 'historyStart'),
      ),
    ).thenAnswer((_) async => emptyData);
    when(() => db.getActiveWarningsMapBatch(any())).thenAnswer((_) async => {});
    container = ProviderContainer(
      // 只看第一次的結果：Riverpod 會自動重試 Exception
      retry: (_, _) => null,
      overrides: [
        databaseProvider.overrideWithValue(db),
        cachedDbProvider.overrideWithValue(cachedDb),
        analysisRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.dispose);
  });

  Future<List<ModeRecommendation>> load() => container.read(
    modeRecommendationsProvider(ScoringMode.momentumEntry).future,
  );

  void verifyScoresSent(int count) =>
      verify(() => repo.getModeStockScores(any(), any())).called(count);

  void verifyStockDataSent() => verify(
    () => cachedDb.loadStockListData(
      symbols: any(named: 'symbols'),
      analysisDate: any(named: 'analysisDate'),
      historyStart: any(named: 'historyStart'),
    ),
  ).called(1);

  test('大盤判定、法人未到、三個分頁的分數：同一批送出，不等前一個', () async {
    final regime = Completer<MarketRegimeReading?>();
    final pending = Completer<Set<String>>();
    when(() => repo.getMarketRegime(any())).thenAnswer((_) => regime.future);
    when(
      () => db.getInstitutionalPendingMarkets(any()),
    ).thenAnswer((_) => pending.future);

    final result = load();
    await pumpEventQueue();
    verify(() => repo.getMarketRegime(any())).called(1);
    verify(() => db.getInstitutionalPendingMarkets(any())).called(1);
    verifyScoresSent(ScoringMode.userFacingModes.length);

    regime.complete(null);
    pending.complete({});
    await result;
  });

  test('個股資料與警示：同一批送出，不等前一個', () async {
    final data = Completer<StockListBatchData>();
    when(
      () => cachedDb.loadStockListData(
        symbols: any(named: 'symbols'),
        analysisDate: any(named: 'analysisDate'),
        historyStart: any(named: 'historyStart'),
      ),
    ).thenAnswer((_) => data.future);

    final result = load();
    await pumpEventQueue();
    verifyStockDataSent();
    verify(() => db.getActiveWarningsMapBatch(any())).called(1);

    data.complete(emptyData);
    await result;
  });

  test('🚨 同一批裡好幾個都失敗 → 拋出原本的例外，沒有漏接的錯誤', () async {
    when(
      () => db.getInstitutionalPendingMarkets(any()),
    ).thenAnswer((_) async => throw const DatabaseException('法人'));
    when(
      () => repo.getModeStockScores(any(), any()),
    ).thenAnswer((_) async => throw const DatabaseException('分數'));

    await expectLater(load(), throwsA(isA<DatabaseException>()));
    await pumpEventQueue();
  });

  test('🚨 警示查詢失敗 → 拋出原本的例外（不能當成沒有處置股）', () async {
    when(
      () => db.getActiveWarningsMapBatch(any()),
    ).thenAnswer((_) async => throw const DatabaseException('警示'));

    await expectLater(load(), throwsA(isA<DatabaseException>()));
    await pumpEventQueue();
  });
}
