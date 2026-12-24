import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/insider_repository.dart';
import 'package:daredevil/data/repositories/market_day_fetch_ledger.dart';
import 'package:daredevil/data/repositories/shareholding_repository.dart';
import 'package:daredevil/data/repositories/trading_repository.dart';
import 'package:daredevil/data/repositories/warning_repository.dart';
import 'package:daredevil/domain/services/update/market_data_updater.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockAppDatabase extends Mock implements AppDatabase {}

class MockTradingRepository extends Mock implements TradingRepository {}

class MockShareholdingRepository extends Mock
    implements ShareholdingRepository {}

class MockWarningRepository extends Mock implements WarningRepository {}

class MockInsiderRepository extends Mock implements InsiderRepository {}

class _FakeLedger extends Fake implements MarketDayFetchLedger {}

void main() {
  late MockAppDatabase db;
  late MockTradingRepository trading;
  late MockShareholdingRepository shareholding;
  late MarketDataUpdater updater;
  final date = DateTime(2026, 12, 23);

  setUpAll(() => registerFallbackValue(DateTime(2026)));

  setUp(() {
    db = MockAppDatabase();
    trading = MockTradingRepository();
    shareholding = MockShareholdingRepository();
    when(
      () => shareholding.syncAllMarketShareholding(
        market: any(named: 'market'),
        date: any(named: 'date'),
        force: any(named: 'force'),
        ledger: any(named: 'ledger'),
      ),
    ).thenAnswer((_) async => 918);
    when(
      () => shareholding.backfillForeignShareholding(
        market: any(named: 'market'),
        asOf: any(named: 'asOf'),
        days: any(named: 'days'),
        ledger: any(named: 'ledger'),
      ),
    ).thenAnswer((_) async => 3);
    updater = MarketDataUpdater(
      database: db,
      tradingRepository: trading,
      shareholdingRepository: shareholding,
      warningRepository: MockWarningRepository(),
      insiderRepository: MockInsiderRepository(),
    );
  });

  test('syncMarketWideData 只抓上市的外資持股，並補規則要比的那幾天', () async {
    when(
      () => trading.syncAllDayTradingFromTwse(
        date: any(named: 'date'),
        force: any(named: 'force'),
      ),
    ).thenAnswer((_) async => 0);
    when(
      () => trading.syncAllDayTradingFromTpex(force: any(named: 'force')),
    ).thenAnswer((_) async => 0);
    when(
      () => trading.syncAllMarginTrading(
        date: any(named: 'date'),
        force: any(named: 'force'),
      ),
    ).thenAnswer((_) async => 0);

    // 主檔 0 檔：略過當沖、融資券的 40 天回補
    when(() => db.countStocksByMarket(any())).thenAnswer((_) async => 0);

    final result = await updater.syncMarketWideData(date: date, force: true);

    expect(result.foreignShareholdingCount, 918);
    verify(
      () => shareholding.syncAllMarketShareholding(
        market: MarketCode.twse,
        date: date,
        force: true,
      ),
    ).called(1);
    verify(
      () => shareholding.backfillForeignShareholding(
        market: MarketCode.twse,
        asOf: date,
        days: InstitutionalParams.foreignShareholdingLookbackDays + 1,
      ),
    ).called(1);
    verifyNoMoreInteractions(shareholding);
  });

  group('syncTpexForeignShareholding', () {
    test('抓上櫃當天（強制重抓）、再補規則要比的那幾天，回傳當天筆數', () async {
      final ledger = _FakeLedger();
      expect(
        await updater.syncTpexForeignShareholding(date: date, ledger: ledger),
        918,
      );

      // 當天 18:00 與 22:00 各更新一次，已經有資料也要重抓
      verify(
        () => shareholding.syncAllMarketShareholding(
          market: MarketCode.tpex,
          date: date,
          force: true,
          ledger: ledger,
        ),
      ).called(1);
      verify(
        () => shareholding.backfillForeignShareholding(
          market: MarketCode.tpex,
          asOf: date,
          days: InstitutionalParams.foreignShareholdingLookbackDays + 1,
          ledger: ledger,
        ),
      ).called(1);
    });

    for (final e in [
      const NetworkException('斷線'),
      const RateLimitException(),
      const DatabaseException('欄名變了'),
    ]) {
      test('當天抓取失敗往上拋（${e.runtimeType}）', () async {
        when(
          () => shareholding.syncAllMarketShareholding(
            market: any(named: 'market'),
            date: any(named: 'date'),
            force: any(named: 'force'),
            ledger: any(named: 'ledger'),
          ),
        ).thenAnswer((_) async => throw e);
        await expectLater(
          updater.syncTpexForeignShareholding(date: date),
          throwsA(same(e)),
        );
      });
    }
  });
}
