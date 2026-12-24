// 全市場外資持股同步：上市（證交所 MI_QFIIS）與上櫃（櫃買中心的股票＋公開
// 資訊觀測站的 ETF），都是免費、一次抓一整天、支援歷史日期。
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/market_dataset.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/mops_client.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/data/repositories/market_day_fetch_ledger.dart';
import 'package:daredevil/data/repositories/shareholding_repository.dart';

class MockTwseClient extends Mock implements TwseClient {}

class MockTpexClient extends Mock implements TpexClient {}

class MockMopsClient extends Mock implements MopsClient {}

void main() {
  late AppDatabase db;
  late MockTwseClient twse;
  late MockTpexClient tpex;
  late MockMopsClient mops;
  late ShareholdingRepository repo;

  final date = DateTime.utc(2026, 8, 14);

  TwseForeignShareholding row(String symbol, double ratio) =>
      TwseForeignShareholding(
        symbol: symbol,
        date: date,
        sharesIssued: 1000000,
        foreignRemainingShares: 500000,
        foreignSharesRatio: ratio,
        foreignUpperLimitRatio: 100,
      );

  setUp(() async {
    db = AppDatabase.forTesting();
    twse = MockTwseClient();
    tpex = MockTpexClient();
    mops = MockMopsClient();
    repo = ShareholdingRepository(
      database: db,
      twseClient: twse,
      tpexClient: tpex,
      mopsClient: mops,
    );
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '2330', name: '台積電', market: 'TWSE'),
      StockMasterCompanion.insert(symbol: '2317', name: '鴻海', market: 'TWSE'),
    ]);
  });
  tearDown(() async => db.close());

  test('全市場寫入,回傳筆數', () async {
    when(
      () => twse.getAllForeignShareholding(date: any(named: 'date')),
    ).thenAnswer((_) async => [row('2330', 69.17), row('2317', 40.69)]);

    expect(
      await repo.syncAllMarketShareholding(market: MarketCode.twse, date: date),
      2,
    );

    final rows = await db
        .customSelect('SELECT symbol, foreign_shares_ratio r FROM shareholding')
        .get();
    expect(rows, hasLength(2));
    expect(
      rows
          .firstWhere((e) => e.read<String>('symbol') == '2330')
          .read<double>('r'),
      69.17,
    );
  });

  test('🚨 stock_master 沒有的代號要濾掉(FK constraint)', () async {
    // MI_QFIIS 含 ETF 與剛上市未進 master 的標的,直接寫會炸 FK
    when(
      () => twse.getAllForeignShareholding(date: any(named: 'date')),
    ).thenAnswer(
      (_) async => [row('2330', 69.17), row('00400A', 5.13), row('9999', 1.0)],
    );

    expect(
      await repo.syncAllMarketShareholding(market: MarketCode.twse, date: date),
      1,
    );
    final rows = await db.customSelect('SELECT * FROM shareholding').get();
    expect(rows, hasLength(1));
  });

  test('API 回空清單不寫入也不拋例外', () async {
    when(
      () => twse.getAllForeignShareholding(date: any(named: 'date')),
    ).thenAnswer((_) async => []);
    expect(
      await repo.syncAllMarketShareholding(market: MarketCode.twse, date: date),
      0,
    );
  });

  test('🚨 已有當日資料時預設跳過,force 則覆蓋', () async {
    when(
      () => twse.getAllForeignShareholding(date: any(named: 'date')),
    ).thenAnswer((_) async => [row('2330', 69.17)]);
    await repo.syncAllMarketShareholding(market: MarketCode.twse, date: date);

    // 第二次:資料已存在
    when(
      () => twse.getAllForeignShareholding(date: any(named: 'date')),
    ).thenAnswer((_) async => [row('2330', 88.88)]);

    expect(
      await repo.syncAllMarketShareholding(market: MarketCode.twse, date: date),
      0,
      reason: '新鮮度檢查',
    );
    var r = await db
        .customSelect(
          "SELECT foreign_shares_ratio r FROM shareholding WHERE symbol='2330'",
        )
        .getSingle();
    expect(r.read<double>('r'), 69.17, reason: '沒 force 不該被覆蓋');

    expect(
      await repo.syncAllMarketShareholding(
        market: MarketCode.twse,
        date: date,
        force: true,
      ),
      1,
    );
    r = await db
        .customSelect(
          "SELECT foreign_shares_ratio r FROM shareholding WHERE symbol='2330'",
        )
        .getSingle();
    expect(r.read<double>('r'), 88.88, reason: 'force 必須真的重抓並覆蓋');
  });

  test('🚨 API 回的日期 ≠ 請求日期時整批丟棄(端點失效防護)', () async {
    // TWSE 對非交易日/無資料日會回「最近有資料的那天」——client 用回應
    // 自帶的日期落庫,而新鮮度檢查用的是**請求日期**。少了這道守衛,
    // 回補 6 天時每一輪都可能寫成同一天,用 insertOrReplace 蓋掉當日快照,
    // 而被跳過的日子因為始終查不到而永遠重抓。
    // 同款守衛見 trading_repository 的 `keep()`(2026-08-16 code review)。
    when(
      () => twse.getAllForeignShareholding(date: any(named: 'date')),
    ).thenAnswer(
      (_) async => [
        TwseForeignShareholding(
          symbol: '2330',
          date: DateTime.utc(2026, 8, 7), // 回的是別天
          foreignSharesRatio: 69.17,
        ),
      ],
    );

    expect(
      await repo.syncAllMarketShareholding(
        market: MarketCode.twse,
        date: date,
      ), // 請求 8/14
      0,
      reason: '日期不符整批丟棄,不得寫進 DB',
    );
    final rows = await db.customSelect('SELECT * FROM shareholding').get();
    expect(rows, isEmpty);
  });

  test('日期相符時照常寫入(確認不是把功能關掉)', () async {
    when(
      () => twse.getAllForeignShareholding(date: any(named: 'date')),
    ).thenAnswer((_) async => [row('2330', 69.17)]);
    expect(
      await repo.syncAllMarketShareholding(market: MarketCode.twse, date: date),
      1,
    );
  });

  test('寫入後回報 (foreignShareholding, TWSE, 請求日, 列數)', () async {
    when(
      () => twse.getAllForeignShareholding(date: any(named: 'date')),
    ).thenAnswer((_) async => [row('2330', 69.17), row('2317', 40.69)]);
    final ledger = MarketDayFetchLedger(
      database: db,
      fetchedAt: DateTime(2026, 8, 15),
    );
    final n = await repo.syncAllMarketShareholding(
      market: MarketCode.twse,
      date: date,
      ledger: ledger,
    );
    final r = ledger.recorded.single;
    expect(
      (r.dataset, r.market, r.rows),
      (MarketDataset.foreignShareholding, MarketCode.twse, n),
    );
    expect(DateContext.isSameDay(r.date, date), isTrue);
  });

  group('上櫃', () {
    final day = DateTime(2026, 12, 22);

    TpexForeignShareholding otc(
      String symbol, {
      double ratio = 26,
      DateTime? on,
    }) => TpexForeignShareholding(
      symbol: symbol,
      date: on ?? day,
      sharesIssued: 1000000,
      foreignRemainingShares: 740000,
      foreignSharesRatio: ratio,
      foreignUpperLimitRatio: 100,
    );

    void respond({
      List<TpexForeignShareholding> stocks = const [],
      List<TpexForeignShareholding> etfs = const [],
    }) {
      when(
        () => tpex.getAllForeignShareholding(date: any(named: 'date')),
      ).thenAnswer((_) async => stocks);
      when(
        () => mops.getOtcEtfForeignShareholding(date: any(named: 'date')),
      ).thenAnswer((_) async => etfs);
    }

    Future<int> sync({bool force = true, MarketDayFetchLedger? ledger}) =>
        repo.syncAllMarketShareholding(
          market: MarketCode.tpex,
          date: day,
          force: force,
          ledger: ledger,
        );

    Future<Map<String, double?>> stored() async => {
      for (final r in await db.select(db.shareholding).get())
        r.symbol: r.foreignSharesRatio,
    };

    setUp(() async {
      await db.upsertStocks([
        for (final s in ['9911', '9912', '009901'])
          StockMasterCompanion.insert(symbol: s, name: s, market: 'TPEx'),
      ]);
    });

    test('股票與 ETF 一起寫入，不在主檔的不寫；四個欄位都存', () async {
      respond(
        stocks: [otc('9911'), otc('9999')],
        etfs: [otc('009901', ratio: 1.42)],
      );
      expect(await sync(), 2);
      expect(await stored(), {'9911': 26.0, '009901': 1.42});
      final r = (await db.getShareholdingHistory(
        '9911',
        startDate: day,
      )).single;
      expect(r.date, day);
      expect(r.sharesIssued, 1000000);
      expect(r.foreignRemainingShares, 740000);
      expect(r.foreignUpperLimitRatio, 100);
      verifyNever(
        () => twse.getAllForeignShareholding(date: any(named: 'date')),
      );
    });

    test('回報上櫃的定案狀態，列數含 ETF', () async {
      respond(stocks: [otc('9911')], etfs: [otc('009901')]);
      final ledger = MarketDayFetchLedger(
        database: db,
        fetchedAt: DateTime(2026, 12, 23),
      );
      await sync(ledger: ledger);
      final r = ledger.recorded.single;
      expect(
        (r.dataset, r.market, r.date, r.rows),
        (MarketDataset.foreignShareholding, MarketCode.tpex, day, 2),
      );
    });

    for (final (name, error) in [
      ('斷線', const NetworkException('x') as Exception),
      ('限流', const RateLimitException('x')),
      ('格式變了', const FormatException('x')),
    ]) {
      test('ETF 來源$name：股票照寫，不往上拋', () async {
        respond(stocks: [otc('9911')]);
        when(
          () => mops.getOtcEtfForeignShareholding(date: any(named: 'date')),
        ).thenAnswer((_) async => throw error);
        expect(await sync(), 1);
        expect(await stored(), {'9911': 26.0});
      });
    }

    test('股票還沒公布：不抓 ETF、不寫入（只有 ETF 的日子會看起來像有資料）', () async {
      respond(etfs: [otc('009901')]);
      expect(await sync(), 0);
      expect(await stored(), isEmpty);
      verifyNever(
        () => mops.getOtcEtfForeignShareholding(date: any(named: 'date')),
      );
    });

    test('股票來源斷線、限流照樣往上拋', () async {
      for (final e in [
        const NetworkException('x'),
        const RateLimitException('x'),
      ]) {
        when(
          () => tpex.getAllForeignShareholding(date: any(named: 'date')),
        ).thenAnswer((_) async => throw e);
        await expectLater(sync(), throwsA(same(e)));
      }
    });

    test('完整度分市場算：上市當天已到齊，上櫃照抓', () async {
      when(
        () => twse.getAllForeignShareholding(date: any(named: 'date')),
      ).thenAnswer(
        (_) async => [
          for (final s in ['2330', '2317'])
            TwseForeignShareholding(symbol: s, date: day),
        ],
      );
      await repo.syncAllMarketShareholding(market: MarketCode.twse, date: day);
      respond(stocks: [otc('9911'), otc('9912')]);
      expect(await sync(force: false), 2);
      // 上櫃 3 檔到 2 檔、過了一半：第二次不再抓
      expect(await sync(force: false), 0);
    });

    test('上櫃 3 檔只有 1 檔：不算到齊，照抓', () async {
      respond(stocks: [otc('9911')]);
      expect(await sync(), 1);
      respond(stocks: [otc('9911'), otc('9912')]);
      expect(await sync(force: false), 2);
    });

    test('蓋掉同一天 FinMind 留下的列，不會變成兩列', () async {
      await db.insertShareholdingData([
        ShareholdingCompanion.insert(
          symbol: '9911',
          date: DateTime.parse('2026-12-22'),
          foreignSharesRatio: const Value(1),
        ),
      ]);
      respond(stocks: [otc('9911')]);
      await sync();
      expect(await db.select(db.shareholding).get(), hasLength(1));
      expect(await stored(), {'9911': 26.0});
    });
  });
}
