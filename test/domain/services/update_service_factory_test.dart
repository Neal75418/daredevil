import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/domain/services/update/history_catch_up.dart';
import 'package:daredevil/domain/services/update_service.dart';
import 'package:daredevil/domain/services/update_service_factory.dart';

class _MockTwse extends Mock implements TwseClient {}

class _MockTpex extends Mock implements TpexClient {}

class _MockUpdateService extends Mock implements UpdateService {}

class _FixedClock implements AppClock {
  const _FixedClock();
  @override
  DateTime now() => DateTime(2026, 12, 26, 12);
}

void main() {
  // 各元件的行為在它們自己的測試與 history_catch_up_test，這裡只驗組裝。五個
  // 元件是不是接在同一個資料庫上，這裡看不出來
  test('buildHistoryCatchUp：量得到各階段、指數放慢、評分交給 UpdateService', () async {
    final db = AppDatabase.forTesting();
    addTearDown(db.close);
    final dataDate = DateTime(2026, 12, 24);
    await db.upsertStocks([
      for (final (symbol, market) in [
        ('2330', MarketCode.twse),
        ('6488', MarketCode.tpex),
      ])
        StockMasterCompanion.insert(
          symbol: symbol,
          name: symbol,
          market: market,
        ),
    ]);
    await db.insertPrices([
      DailyPriceCompanion.insert(
        symbol: '2330',
        date: dataDate,
        close: const Value(100),
      ),
    ]);
    final updateService = _MockUpdateService();
    when(() => updateService.rescore(dataDate)).thenAnswer((_) async => true);
    final catchUp = UpdateServiceFactory.buildHistoryCatchUp(
      database: db,
      twseClient: _MockTwse(),
      tpexClient: _MockTpex(),
      updateService: updateService,
      clock: const _FixedClock(),
    );

    // 每日更新的間隔連打 200 天會被證交所擋
    expect(
      catchUp.indices.requestDelay.inMilliseconds,
      ApiConfig.historyCatchUpIndexDelayMs,
    );

    final work = (await catchUp.plan())!;
    expect(work.remaining(HistoryCatchUpStage.prices), greaterThan(500));
    expect(work.remaining(HistoryCatchUpStage.revenue), greaterThan(300));
    expect(work.remaining(HistoryCatchUpStage.financials), 2);
    expect(work.remaining(HistoryCatchUpStage.recentDividends), 26);
    expect(work.remaining(HistoryCatchUpStage.dividends), greaterThan(90));
    expect(work.remaining(HistoryCatchUpStage.indices), greaterThan(200));

    await db.setSetting(DataFreshness.historyCatchUpUnscoredKey, '2026-12-24');
    var stop = false;
    final result = await catchUp.run(
      shouldStop: () => stop,
      onProgress: (_) {},
      onRescored: () => stop = true,
    );
    expect(result, HistoryCatchUpOutcome.stopped);
    verify(() => updateService.rescore(dataDate)).called(1);
  });
}
