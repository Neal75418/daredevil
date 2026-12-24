// 股票清單同步：公司來自兩份官方名冊、ETF 由每日行情建檔
//
// 用真的記憶體資料庫：要驗的是「寫進去之後誰還在市」，mock 資料層驗不到。
import 'dart:async';

import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/company_roster.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/data/repositories/stock_repository.dart';
import 'package:daredevil/presentation/widgets/api_rate_limit_dialog.dart';

class MockTwseClient extends Mock implements TwseClient {}

class MockTpexClient extends Mock implements TpexClient {}

void main() {
  late AppDatabase db;
  late MockTwseClient twse;
  late MockTpexClient tpex;
  late StockRepository repo;

  /// 剛好 [n] 家的名冊：1000、1001…（上市）或 5000、5001…（上櫃）
  List<CompanyListing> filler(int n, {required int from}) => [
    for (var i = 0; i < n; i++)
      (code: '${from + i}', name: '公司${from + i}', industryCode: '01'),
  ];

  /// 過得了下限的上市名冊，另加 [extra]
  List<CompanyListing> twseRoster([List<CompanyListing> extra = const []]) => [
    ...filler(ApiConfig.twseCompanyRosterFloor, from: 1000),
    ...extra,
  ];

  /// 過得了下限的上櫃名冊，另加 [extra]
  List<CompanyListing> tpexRoster([List<CompanyListing> extra = const []]) => [
    ...filler(ApiConfig.tpexCompanyRosterFloor, from: 5000),
    ...extra,
  ];

  void stub({
    Future<List<CompanyListing>> Function()? twseAnswer,
    Future<List<CompanyListing>> Function()? tpexAnswer,
  }) {
    when(
      () => twse.getCompanyRoster(),
    ).thenAnswer((_) => (twseAnswer ?? () async => twseRoster())());
    when(
      () => tpex.getCompanyRoster(),
    ).thenAnswer((_) => (tpexAnswer ?? () async => tpexRoster())());
  }

  Future<void> seed(
    String symbol,
    String market, {
    String name = '舊名',
    String? industry = '其他',
    bool isActive = true,
  }) => db.upsertStocks([
    StockMasterCompanion.insert(
      symbol: symbol,
      name: name,
      market: market,
      industry: Value(industry),
      isActive: Value(isActive),
    ),
  ]);

  Future<void> price(String symbol, DateTime day) => db.insertPrices([
    DailyPriceCompanion.insert(
      symbol: symbol,
      date: day,
      close: const Value(10),
    ),
  ]);

  Future<bool?> active(String symbol) async =>
      (await db.getStock(symbol))?.isActive;

  /// [market] 在 [day] 有 [count] 檔股票有行情
  Future<void> marketDay(
    String market,
    DateTime day, {
    int count = kMinSymbolsForCompleteTradingDay,
  }) async {
    final from = market == MarketCode.twse ? 1000 : 5000;
    await db.upsertStocks([
      for (var i = 0; i < count; i++)
        StockMasterCompanion.insert(
          symbol: '${from + i}',
          name: '公司${from + i}',
          market: market,
        ),
    ]);
    await db.insertPrices([
      for (var i = 0; i < count; i++)
        DailyPriceCompanion.insert(
          symbol: '${from + i}',
          date: day,
          close: const Value(10),
        ),
    ]);
  }

  /// 兩個市場的最新行情日：停用與否都是跟它比
  final latest = DateTime(2026, 12, 24);

  Future<void> bothMarketDays() async {
    await marketDay(MarketCode.twse, latest);
    await marketDay(MarketCode.tpex, latest);
  }

  setUp(() {
    db = AppDatabase.forTesting();
    twse = MockTwseClient();
    tpex = MockTpexClient();
    repo = StockRepository(database: db, twseClient: twse, tpexClient: tpex);
    stub();
  });
  tearDown(() => db.close());

  group('公司名冊', () {
    test('兩份名冊寫進主檔：市場、名稱、產業，回傳家數', () async {
      stub(
        twseAnswer: () async =>
            twseRoster([(code: '2330', name: '台積電', industryCode: '24')]),
        tpexAnswer: () async =>
            tpexRoster([(code: '6488', name: '環球晶', industryCode: '31')]),
      );

      final count = await repo.syncStockList();

      expect(
        count,
        ApiConfig.twseCompanyRosterFloor + ApiConfig.tpexCompanyRosterFloor + 2,
      );
      final listed = (await db.getStock('2330'))!;
      expect(
        (listed.market, listed.name, listed.industry, listed.isActive),
        (MarketCode.twse, '台積電', '半導體業', true),
      );
      final otc = (await db.getStock('6488'))!;
      expect(
        (otc.market, otc.name, otc.industry),
        (MarketCode.tpex, '環球晶', '其他電子類'),
        reason: '上櫃也用官方代碼，名稱收斂成既有的寫法',
      );
    });

    test('存託憑證（代碼 91）標「存託憑證」：熱力圖靠這個字排除它們', () async {
      stub(
        twseAnswer: () async =>
            twseRoster([(code: '9103', name: '美德醫療-DR', industryCode: '91')]),
      );
      await repo.syncStockList();
      expect((await db.getStock('9103'))!.industry, '存託憑證');
    });

    test('只收四碼公司：六碼存託憑證不寫', () async {
      stub(
        twseAnswer: () async =>
            twseRoster([(code: '910322', name: '康師傅-DR', industryCode: '91')]),
      );
      await repo.syncStockList();
      expect(await db.getStock('910322'), isNull);
    });

    test('沒見過的產業代碼：保留原本的產業，並留 warning', () async {
      await seed('2330', MarketCode.twse, industry: '半導體業');
      stub(
        twseAnswer: () async =>
            twseRoster([(code: '2330', name: '台積電', industryCode: '77')]),
      );
      final logs = await _capture(repo.syncStockList);
      expect((await db.getStock('2330'))!.industry, '半導體業');
      expect(
        logs.where((l) => l.contains('[W]') && l.contains('77')),
        isNotEmpty,
      );
    });

    test('不在名冊上的公司停用：下市、興櫃；重新回到名冊就恢復', () async {
      await bothMarketDays();
      await seed('3474', MarketCode.twse);
      await price('3474', DateTime(2026, 6, 1));
      await seed('7000', MarketCode.tpex);
      await seed('6488', MarketCode.tpex, isActive: false);
      stub(
        tpexAnswer: () async =>
            tpexRoster([(code: '6488', name: '環球晶', industryCode: '24')]),
      );

      await repo.syncStockList();

      expect(await active('3474'), isFalse);
      expect(await active('7000'), isFalse);
      expect(await active('6488'), isTrue);
      expect(await active('1999'), isTrue);
    });

    test('不在名冊上但還有行情的不停用：名冊會晚幾天才收錄新股', () async {
      await bothMarketDays();
      // 較舊的完整交易日：要跟最新的那天比
      await marketDay(MarketCode.tpex, DateTime(2026, 6, 1));
      for (final s in ['7001', '7002', '7003']) {
        await seed(s, MarketCode.tpex);
      }
      await price('7001', latest);
      await price('7002', DateTime(2026, 6, 1));
      await price('7002', DateTime(2026, 12, 17)); // 最後一筆剛好舊 7 天
      await price('7003', DateTime(2026, 12, 16)); // 8 天
      await repo.syncStockList();
      expect(await active('7001'), isTrue);
      expect(await active('7002'), isTrue);
      expect(await active('7003'), isFalse);
    });

    test('日誌只報這一次停用的檔數，不重複算已停用的', () async {
      await bothMarketDays();
      await seed('7000', MarketCode.tpex);
      Future<List<String>> removed() async => (await _capture(
        repo.syncStockList,
      )).where((l) => l.contains('停用')).toList();
      expect(await removed(), [contains('停用 1 檔')]);
      expect(await removed(), isEmpty);
    });

    test('興櫃停用後掛牌：有了行情就留著，不等名冊收錄', () async {
      await bothMarketDays();
      await seed('7000', MarketCode.tpex, industry: '半導體業');
      await repo.syncStockList();
      expect(await active('7000'), isFalse);

      // 掛牌日的每日行情：恢復在市、不動產業
      await db.upsertStocks([
        StockMasterCompanion.insert(
          symbol: '7000',
          name: '新股',
          market: MarketCode.twse,
          isActive: const Value(true),
        ),
      ]);
      await price('7000', latest);
      await repo.syncStockList();
      expect(await active('7000'), isTrue);
    });

    test('產業是空的不算新股：沒有行情照樣停用', () async {
      await bothMarketDays();
      await seed('3474', MarketCode.twse, industry: null);
      await price('3474', DateTime(2026, 6, 1));
      await repo.syncStockList();
      expect(await active('3474'), isFalse);
    });

    test('只有少數股票有行情的日子不算市場最新行情日：公司與 ETF 都不停用', () async {
      await bothMarketDays();
      await seed('7001', MarketCode.twse);
      await price('7001', latest);
      await seed('0050', MarketCode.twse);
      await price('0050', latest);
      await marketDay(
        MarketCode.twse,
        DateTime(2027, 3, 1),
        count: kMinSymbolsForCompleteTradingDay - 1,
      );
      await repo.syncStockList();
      expect(await active('7001'), isTrue);
      expect(await active('0050'), isTrue);
    });

    test('跟自己的市場比：上櫃行情整個停在很久以前時，上櫃公司不停用', () async {
      await marketDay(MarketCode.twse, latest);
      await marketDay(MarketCode.tpex, DateTime(2026, 6, 1));
      await seed('7000', MarketCode.tpex);
      await price('7000', DateTime(2026, 6, 1));
      await repo.syncStockList();
      expect(await active('7000'), isTrue);
    });

    test('上櫃轉上市：市場改成上市、仍在市', () async {
      await seed('6789', MarketCode.tpex);
      stub(
        twseAnswer: () async =>
            twseRoster([(code: '6789', name: '采鈺', industryCode: '24')]),
      );
      await repo.syncStockList();
      final stock = (await db.getStock('6789'))!;
      expect((stock.market, stock.isActive), (MarketCode.twse, true));
    });
  });

  group('一邊失敗', () {
    test('上櫃抓不到：上市照寫，上櫃的公司不動，寫完才拋錯', () async {
      await bothMarketDays();
      await seed('3474', MarketCode.twse);
      await seed('7000', MarketCode.tpex, industry: '光電業');
      stub(tpexAnswer: () async => throw const NetworkException('boom 429'));

      await expectLater(
        repo.syncStockList(),
        throwsA(
          isA<NetworkException>().having(
            (e) => e.message,
            'message',
            allOf(contains('上櫃'), isNot(contains('上市'))),
          ),
        ),
      );

      expect(await active('1999'), isTrue, reason: '上市照寫');
      expect(await active('3474'), isFalse, reason: '上市照樣清理');
      expect(await active('7000'), isTrue, reason: '沒有名冊就不能判下市');
      expect(await db.getStock('5799'), isNull);
    });

    test('上市抓不到：上櫃照寫，上市的公司不動', () async {
      await bothMarketDays();
      await seed('3474', MarketCode.twse);
      stub(twseAnswer: () async => throw const ApiException('x', 500));

      await expectLater(
        repo.syncStockList(),
        throwsA(
          isA<ParseException>().having(
            (e) => e.message,
            'message',
            allOf(contains('上市'), isNot(contains('上櫃'))),
          ),
        ),
      );
      expect(await active('5799'), isTrue);
      expect(await active('3474'), isTrue);
    });

    test('兩邊都失敗、其中一邊是網路：拋 NetworkException，訊息兩邊都寫', () async {
      await bothMarketDays();
      await seed('3474', MarketCode.twse);
      stub(
        twseAnswer: () async => throw const NetworkException('x'),
        tpexAnswer: () async => throw const ApiException('x', 500),
      );
      await expectLater(
        repo.syncStockList(),
        throwsA(
          isA<NetworkException>().having(
            (e) => e.message,
            'message',
            allOf(contains('上市'), contains('上櫃')),
          ),
        ),
      );
      expect(await active('3474'), isTrue);
    });

    test('被限流改拋 NetworkException：不中止整輪更新，訊息也不會被當成限流', () async {
      stub(twseAnswer: () async => throw const RateLimitException('限流 429'));
      await expectLater(
        repo.syncStockList(),
        throwsA(
          isA<NetworkException>().having(
            (e) => isRateLimitError('$e'),
            '會被設定頁當成限流',
            isFalse,
          ),
        ),
      );
    });

    test('名冊家數低於下限：當作不完整，不寫、不停用、要拋錯', () async {
      await bothMarketDays();
      await seed('3474', MarketCode.twse);
      await seed('7000', MarketCode.tpex);
      stub(
        twseAnswer: () async =>
            filler(ApiConfig.twseCompanyRosterFloor - 1, from: 1000),
        tpexAnswer: () async =>
            filler(ApiConfig.tpexCompanyRosterFloor - 1, from: 5000),
      );
      await expectLater(
        repo.syncStockList(),
        throwsA(
          isA<ParseException>().having(
            (e) => e.message,
            'message',
            allOf(contains('上市'), contains('上櫃')),
          ),
        ),
      );
      expect(await active('3474'), isTrue);
      expect(await active('7000'), isTrue);
      expect(await db.getStock('1998'), isNull);
      expect(await db.getStock('5798'), isNull);
    });

    test('家數只算四碼公司：六碼存託憑證不能把不完整的名冊湊過下限', () async {
      stub(
        twseAnswer: () async => [
          ...filler(ApiConfig.twseCompanyRosterFloor - 1, from: 1000),
          (code: '910322', name: '康師傅-DR', industryCode: '91'),
        ],
      );
      await expectLater(repo.syncStockList(), throwsA(isA<ParseException>()));
    });

    test('家數夠、但產業代碼幾乎都認不得（來源改了欄位）：也當作不完整', () async {
      stub(
        twseAnswer: () async => [
          for (final c in twseRoster())
            (code: c.code, name: c.name, industryCode: ''),
        ],
      );
      await expectLater(
        repo.syncStockList(),
        throwsA(
          isA<ParseException>().having(
            (e) => e.message,
            'message',
            contains('上市'),
          ),
        ),
      );
      expect(await db.getStock('1000'), isNull);
    });

    test('資料庫中途失敗：包成 DatabaseException，已寫的一起收回', () async {
      // 上市先寫，寫到上櫃才失敗
      await db.customStatement(
        'CREATE TRIGGER fail_tpex BEFORE INSERT ON stock_master '
        "WHEN NEW.symbol = '5000' BEGIN SELECT RAISE(ABORT, 'x'); END",
      );
      await expectLater(
        repo.syncStockList(),
        throwsA(isA<DatabaseException>()),
      );
      expect(await db.getStock('1000'), isNull);
    });
  });

  group('ETF', () {
    test('名冊沒有 ETF，但近期有行情的不停用', () async {
      await bothMarketDays();
      await seed('0050', MarketCode.twse, industry: 'ETF');
      await seed('006201', MarketCode.tpex, industry: '上櫃ETF');
      await price('0050', latest);
      await price('006201', latest);
      await repo.syncStockList();
      expect(await active('0050'), isTrue);
      expect(await active('006201'), isTrue);
      expect((await db.getStock('0050'))!.industry, 'ETF');
      expect(await active('1999'), isTrue, reason: '名冊上的公司不看有沒有行情');
    });

    test('比同市場最新行情舊超過 30 天、或從來沒有行情的停用', () async {
      await bothMarketDays();
      for (final s in ['0050', '0051', '0052', '0053']) {
        await seed(s, MarketCode.twse);
      }
      await price('0050', DateTime(2026, 10, 1));
      await price('0050', DateTime(2026, 11, 24)); // 最後一筆剛好舊 30 天
      await price('0051', latest);
      await price('0052', DateTime(2026, 11, 23)); // 31 天
      await repo.syncStockList();
      expect(await active('0050'), isTrue);
      expect(await active('0051'), isTrue);
      expect(await active('0052'), isFalse);
      expect(await active('0053'), isFalse);
    });

    test('跟自己市場比：上櫃行情整個停在很久以前時，上櫃 ETF 不停用', () async {
      await marketDay(MarketCode.twse, latest);
      await marketDay(MarketCode.tpex, DateTime(2026, 6, 1));
      await seed('006201', MarketCode.tpex);
      await price('006201', DateTime(2026, 6, 1));
      await repo.syncStockList();
      expect(await active('006201'), isTrue);
    });

    test('名冊抓不到也照樣停用：判斷 ETF 只看行情', () async {
      await bothMarketDays();
      await seed('0053', MarketCode.twse);
      stub(twseAnswer: () async => throw const NetworkException('x'));
      await expectLater(repo.syncStockList(), throwsA(isA<NetworkException>()));
      expect(await active('0053'), isFalse);
    });

    test('整個市場都還沒有行情時不停用（剛建好的資料庫）', () async {
      await seed('0050', MarketCode.twse);
      await repo.syncStockList();
      expect(await active('0050'), isTrue);
    });
  });
}

/// 跑 [body] 並收集所有 log 行（AppLogger 直接 print，沒有注入點）
Future<List<String>> _capture(Future<Object?> Function() body) async {
  final lines = <String>[];
  await runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      print: (_, _, _, line) => lines.add(line),
    ),
  );
  return lines;
}
