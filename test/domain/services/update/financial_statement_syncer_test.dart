// 財報改抓官方來源：單季五項（財務比較 e 點通）＋過去各季的權益總計（觀測站）
//
// 用真的 in-memory DB：要補哪些公司、寫了什麼，都是資料庫查出來的。
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/financial_compare_client.dart';
import 'package:daredevil/data/remote/mops_client.dart';
import 'package:daredevil/domain/services/update/financial_statement_syncer.dart';
import 'package:daredevil/presentation/widgets/api_rate_limit_dialog.dart';

typedef _Series = Map<String, Map<DateTime, double?>>;

class _FakeCompareClient extends Fake implements FinancialCompareClient {
  final calls = <(FinancialCompareItem, List<String>)>[];

  /// 網站上有的資料；查不到的代號會被略過，跟真的網站一樣
  Map<FinancialCompareItem, _Series> site = {};

  /// 回傳非 null 時，那一次請求改拋這個例外
  Object? Function(FinancialCompareItem item, List<String> symbols)? failWhen;

  @override
  Future<_Series> getQuarterly(
    FinancialCompareItem item,
    List<String> symbols,
  ) async {
    calls.add((item, symbols));
    final error = failWhen?.call(item, symbols);
    if (error != null) throw error;
    final series = site[item] ?? const {};
    return {for (final s in symbols) s: ?series[s]};
  }

  List<String> get epsRequested => [
    for (final (item, symbols) in calls)
      if (item == FinancialCompareItem.eps) ...symbols,
  ];
}

class _FakeMopsClient extends Fake implements MopsClient {
  final calls = <(int, int, MopsMarket)>[];
  Map<String, double> Function(int year, int quarter, MopsMarket market)
  respond = (_, _, _) => const {};

  @override
  Future<Map<String, double>> getTotalEquity({
    required int year,
    required int quarter,
    required MopsMarket market,
  }) async {
    calls.add((year, quarter, market));
    return respond(year, quarter, market);
  }
}

void main() {
  // 第三季的公布期：第二季的期限早就過了、第三季的還沒到
  final tradeDate = DateTime(2026, 11, 10);
  final q3 = DateContext.quarterEnd(2026, 3);
  final q2 = DateContext.quarterEnd(2026, 2);
  final q1 = DateContext.quarterEnd(2026, 1);

  late AppDatabase db;
  late _FakeCompareClient compare;
  late _FakeMopsClient mops;
  late FinancialStatementSyncer syncer;

  setUp(() {
    db = AppDatabase.forTesting();
    compare = _FakeCompareClient();
    mops = _FakeMopsClient();
    syncer = FinancialStatementSyncer(
      database: db,
      compareClient: compare,
      mopsClient: mops,
      requestDelay: Duration.zero,
    );
  });
  tearDown(() => db.close());

  Future<void> addStocks(List<String> symbols, {bool traded = true}) async {
    await db.upsertStocks([
      for (final s in symbols)
        StockMasterCompanion.insert(symbol: s, name: s, market: 'TWSE'),
    ]);
    if (!traded) return;
    await db.insertPrices([
      for (final s in symbols)
        DailyPriceCompanion.insert(symbol: s, date: tradeDate),
    ]);
  }

  Future<void> addReports(
    Map<String, double?> netIncome, {
    int year = 2026,
    int quarter = 3,
  }) => db.insertQuarterlyReports([
    for (final MapEntry(key: symbol, value: value) in netIncome.entries)
      QuarterlyReportCompanion.insert(
        symbol: symbol,
        year: year,
        quarter: quarter,
        netIncome: Value(value),
      ),
  ]);

  Future<void> addFinancial(
    List<String> symbols,
    DateTime date, {
    required String type,
    required String dataType,
    required String origin,
    double value = 1,
  }) => db.insertFinancialData([
    for (final s in symbols)
      FinancialDataCompanion.insert(
        symbol: s,
        date: date,
        statementType: type,
        dataType: dataType,
        value: Value(value),
        originName: Value(origin),
      ),
  ]);

  Future<void> addEps(List<String> symbols, DateTime date, String origin) =>
      addFinancial(
        symbols,
        date,
        type: 'INCOME',
        dataType: 'EPS',
        origin: origin,
      );

  Future<List<FinancialDataEntry>> stored(
    String symbol, [
    String? dataType,
  ]) async {
    final rows = await (db.select(
      db.financialData,
    )..where((t) => t.symbol.equals(symbol))).get();
    return [
      for (final row in rows)
        if (dataType == null || row.dataType == dataType) row,
    ];
  }

  /// 網站上每家公司在 [quarters] 各季都有五項
  void siteHas(
    List<String> symbols,
    List<DateTime> quarters, {
    double netIncome = 1000000,
  }) {
    _Series all(double value) => {
      for (final s in symbols) s: {for (final q in quarters) q: value},
    };
    compare.site = {
      FinancialCompareItem.eps: all(1.5),
      FinancialCompareItem.netIncome: all(netIncome),
      FinancialCompareItem.revenue: all(9000000),
      FinancialCompareItem.grossProfit: all(3000000),
      FinancialCompareItem.operatingIncome: all(2000000),
    };
  }

  group('單季五項', () {
    Future<int> sync({Set<String> priority = const {}}) =>
        syncer.syncMissingIncome(date: tradeDate, priority: priority);

    test('沒有單季財報的公司：五項都寫進去，ETF 和特別股不查', () async {
      await addStocks(['2330', '0050', '00878', '2881A']);
      await addReports({'2330': 3000});
      siteHas(['2330'], [q1, q2, q3]);

      expect(await sync(), 1);
      expect(compare.calls, hasLength(5));
      expect(compare.epsRequested, ['2330']);
      final latest = {
        for (final e in await stored('2330'))
          if (e.date == q3) e.dataType: e.value,
      };
      expect(latest, {
        'EPS': 1.5,
        'IncomeAfterTaxes': 1000000,
        'Revenue': 9000000,
        'GrossProfit': 3000000,
        'OperatingIncome': 2000000,
      });
      expect((await stored('2330')).map((e) => e.statementType).toSet(), {
        'INCOME',
      });
    });

    test('寫過的下一輪不再查', () async {
      await addStocks(['2330']);
      await addReports({'2330': 3000});
      siteHas(['2330'], [q1, q2, q3]);
      await sync();
      compare.calls.clear();

      expect(await sync(), 0);
      expect(compare.calls, isEmpty);
    });

    test('別的來源寫的舊值會被換掉', () async {
      await addStocks(['2330']);
      await addReports({'2330': 3000});
      await addEps(['2330'], q3, '基本每股盈餘');
      siteHas(['2330'], [q1, q2, q3]);

      expect(await sync(), 1);
      final eps = (await stored(
        '2330',
        'EPS',
      )).singleWhere((e) => e.date == q3);
      expect(eps.value, 1.5);
      expect(eps.originName, FinancialStatementSyncer.incomeOrigin);
    });

    test('網站沒有單季值的季：寫成空值，蓋掉別的來源留下的數字', () async {
      await addStocks(['2330']);
      await addReports({'2330': 3000});
      final q4 = DateContext.quarterEnd(2025, 4);
      await addEps(['2330'], q4, '基本每股盈餘');
      siteHas(['2330'], [q1, q2, q3]);
      compare.site[FinancialCompareItem.eps]!['2330'] = {
        q4: null,
        q1: 1.5,
        q2: 1.5,
        q3: 1.5,
      };

      await sync();
      final rows = [
        for (final e in await stored('2330'))
          if (e.date == q4) e,
      ];
      expect(rows, hasLength(5));
      expect(rows.map((e) => e.value), everyElement(isNull));
      expect(
        rows.map((e) => e.originName),
        everyElement(FinancialStatementSyncer.incomeOrigin),
      );
    });

    test('最新一季不能當單季的公司，寫過就不再查', () async {
      await addStocks(['2330']);
      await addReports({'2330': 3000});
      siteHas(['2330'], [q3]);
      compare.site[FinancialCompareItem.eps]!['2330'] = {q3: null};
      await sync();
      compare.calls.clear();
      expect(await sync(), 0);
      expect(compare.calls, isEmpty);
    });

    test('公布期：申報新一季的公司才查，還沒申報的有前一季就夠', () async {
      await addStocks(['1101', '2330']);
      await addReports({'1101': 2000, '2330': 2000}, quarter: 2);
      await addReports({'2330': 3000});
      await addEps(['1101', '2330'], q2, FinancialStatementSyncer.incomeOrigin);
      siteHas(['1101', '2330'], [q1, q2, q3]);

      expect(await sync(), 1);
      expect(compare.epsRequested, ['2330']);
    });

    test('公布期全新安裝：還沒申報新一季的公司也補到前一季', () async {
      await addStocks(['1101', '2330']);
      await addReports({'2330': 3000});
      siteHas(['1101'], [q1, q2]);

      await sync();
      expect(compare.epsRequested, ['1101', '2330']);
      expect(
        (await stored('1101', 'EPS')).map((e) => e.date),
        unorderedEquals([q1, q2]),
      );
    });

    test('當天沒成交但已申報的公司也查', () async {
      await addStocks(['2330'], traded: false);
      await addReports({'2330': 3000});
      siteHas(['2330'], [q1, q2, q3]);
      expect(await sync(), 1);
    });

    test('網站還沒有新一季：只查 EPS、不寫，下一輪再查', () async {
      await addStocks(['2330']);
      await addReports({'2330': 3000});
      await addEps(['2330'], q2, FinancialStatementSyncer.incomeOrigin);
      siteHas(['2330'], [q1, q2]);

      expect(await sync(), 0);
      expect(compare.calls, hasLength(1));
      expect(await sync(), 0);
      expect(compare.calls, hasLength(2));
    });

    test('同一批裡網站還沒更新的公司，不查其餘四項', () async {
      await addStocks(['1101', '2330']);
      await addReports({'1101': 3000, '2330': 3000});
      await addEps(['1101', '2330'], q2, FinancialStatementSyncer.incomeOrigin);
      siteHas(['1101', '2330'], [q1, q2, q3]);
      compare.site[FinancialCompareItem.eps]!['1101']!.remove(q3);

      expect(await sync(), 1);
      expect(compare.calls.first.$2, ['1101', '2330']);
      expect(
        compare.calls.skip(1).map((c) => c.$2),
        everyElement(equals(['2330'])),
      );
    });

    test('有淨利、沒有 EPS 的季還要再查', () async {
      await addStocks(['2330']);
      await addReports({'2330': 3000});
      await addEps(['2330'], q2, FinancialStatementSyncer.incomeOrigin);
      await addFinancial(
        ['2330'],
        q3,
        type: 'INCOME',
        dataType: 'IncomeAfterTaxes',
        origin: FinancialStatementSyncer.incomeOrigin,
      );
      siteHas(['2330'], [q1, q2, q3]);
      expect(await sync(), 1);
    });

    test('只寫最近兩年加上最新一季', () async {
      await addStocks(['2330']);
      await addReports({'2330': 3000});
      final oldest = DateContext.quarterEnd(2024, 3);
      siteHas(['2330'], [DateContext.quarterEnd(2024, 2), oldest, q1, q2, q3]);

      await sync();
      expect(
        (await stored('2330', 'EPS')).map((e) => e.date),
        unorderedEquals([oldest, q1, q2, q3]),
      );
    });

    test('網站只有起始季之前的資料：只查 EPS、不寫，並回報', () async {
      await addStocks(['2330']);
      await addReports({'2330': 3000});
      siteHas(['2330'], [DateContext.quarterEnd(2024, 2)]);
      await expectLater(sync(), throwsA(isA<ParseException>()));
      expect(compare.calls, hasLength(1));
      expect(await stored('2330'), isEmpty);
    });

    test('還沒有季報清單：不查', () async {
      await addStocks(['2330']);
      expect(await sync(), 0);
      expect(compare.calls, isEmpty);
    });

    test('一輪有上限，自選與熱門排最前面', () async {
      final symbols = [for (var i = 1001; i <= 1501; i++) '$i'];
      await addStocks(symbols);
      await addReports({for (final s in symbols) s: null});
      siteHas(symbols, [q3]);

      // 優先清單裡的 ETF 不查
      await sync(priority: {'0050', '1501'});
      final batches = [
        for (final (item, symbols) in compare.calls)
          if (item == FinancialCompareItem.eps) symbols.length,
      ];
      expect(batches, hasLength(ApiConfig.financialMaxBatchesPerRun));
      expect(batches, everyElement(ApiConfig.financialBatchSize));
      expect(compare.epsRequested.take(2), ['1501', '1001']);
      expect(compare.epsRequested.toSet(), hasLength(500));
    });

    test('喊停後不再查下一批，已寫的留著', () async {
      final symbols = [
        for (var i = 0; i <= ApiConfig.financialBatchSize; i++) '${1001 + i}',
      ];
      await addStocks(symbols);
      siteHas(symbols, [q1, q2]);
      await addReports({for (final s in symbols) s: 2000}, quarter: 2);

      final companies = await syncer.syncMissingIncome(
        date: tradeDate,
        shouldStop: () => compare.calls.isNotEmpty,
      );

      expect(companies, ApiConfig.financialBatchSize);
      expect(await stored(symbols.first), isNotEmpty);
      expect(await stored(symbols.last), isEmpty);
    });

    test('指定批數上限：網站還查不到的公司不會佔住後面的，進度一批一批回報', () async {
      const perRun =
          ApiConfig.financialBatchSize * ApiConfig.financialMaxBatchesPerRun;
      const total = perRun + 30;
      final symbols = [for (var i = 0; i < total; i++) '${2000 + i}'];
      await addStocks(symbols);
      await addReports({symbols.last: 2000}, quarter: 2);
      // 前面的都還查不到
      siteHas(symbols.skip(perRun).toList(), [q1, q2]);
      final progress = <(int, int)>[];

      final companies = await syncer.syncMissingIncome(
        date: tradeDate,
        maxBatches: 1 << 30,
        onProgress: (done, total) => progress.add((done, total)),
      );

      expect(companies, 30);
      expect(await stored(symbols.last), isNotEmpty);
      expect(progress, [
        for (var i = 1; i <= ApiConfig.financialMaxBatchesPerRun; i++)
          (i * ApiConfig.financialBatchSize, total),
        (total, total),
      ]);
    });

    group('跟官方累計淨利核對', () {
      final five = ['1101', '1102', '1103', '1104', '1108'];

      test('過半對不上（單位或口徑變了）：整批不寫', () async {
        await addStocks(five);
        // 官方累計 3,000 仟元；網站三季合計只有 3,000 元
        await addReports({for (final s in five) s: 3000});
        siteHas(five, [q1, q2, q3], netIncome: 1000);

        await expectLater(sync(), throwsA(isA<ParseException>()));
        expect(await stored('1101'), isEmpty);
      });

      test('少數對不上：照寫', () async {
        await addStocks(five);
        await addReports({for (final s in five) s: 3000, '1101': 9999});
        siteHas(five, [q1, q2, q3]);
        expect(await sync(), 5);
      });

      test('剛好一半對不上：照寫', () async {
        final six = [...five, '1109'];
        await addStocks(six);
        await addReports({
          for (final s in six) s: 3000,
          for (final s in six.take(3)) s: 9999,
        });
        siteHas(six, [q1, q2, q3]);
        expect(await sync(), 6);
      });

      test('捨入最多差 2 仟元：差 2 算對得上，差 3 不算', () async {
        await addStocks(five);
        siteHas(five, [q1, q2, q3]);
        await addReports({for (final s in five) s: 3003});
        await expectLater(sync(), throwsA(isA<ParseException>()));
        await addReports({for (final s in five) s: 3002});
        expect(await sync(), 5);
      });

      test('少於五家、缺季、沒有累計數字的都不拿來判斷', () async {
        await addStocks([...five, '1109']);
        await addReports({
          for (final s in five.take(4)) s: 9999,
          '1108': null,
          '1109': 9999,
        });
        siteHas([...five, '1109'], [q1, q2, q3]);
        compare.site[FinancialCompareItem.netIncome]!['1109'] = {q3: 1};
        expect(await sync(), 6);
      });
    });

    group('來源停止更新', () {
      // 十家有成交的公司；2026Q3 的期限是 11/14，緩衝七天
      final ten = [for (var i = 1101; i <= 1110; i++) '$i'];
      final beforeDue = DateTime(2026, 11, 20);
      final due = DateTime(2026, 11, 21);

      Future<int> syncOn(DateTime date) async {
        await db.insertPrices([
          for (final s in ten)
            DailyPriceCompanion.insert(symbol: s, date: date),
        ]);
        return syncer.syncMissingIncome(date: date);
      }

      setUp(() => addStocks(ten, traded: false));

      test('網站停在舊的一季、缺的超過一成：期限過了七天就回報', () async {
        await addReports({for (final s in ten) s: 3000});
        const origin = FinancialStatementSyncer.incomeOrigin;
        await addEps(ten.take(8).toList(), q3, origin);
        await addEps(ten.skip(8).toList(), q2, origin);
        siteHas(ten, [q1, q2]);

        expect(await syncOn(beforeDue), 0);
        await expectLater(syncOn(due), throwsA(isA<ParseException>()));
      });

      test('季報清單停在舊的一季：期限過了七天就回報', () async {
        await addReports({for (final s in ten) s: 2000}, quarter: 2);
        await addEps(ten, q2, FinancialStatementSyncer.incomeOrigin);

        expect(await syncOn(beforeDue), 0);
        await expectLater(syncOn(due), throwsA(isA<ParseException>()));
        expect(compare.calls, isEmpty);
      });

      test('缺的不到一成：不回報；這一輪還有寫入：不回報', () async {
        await addReports({for (final s in ten) s: 3000});
        await addEps(
          ten.take(9).toList(),
          q3,
          FinancialStatementSyncer.incomeOrigin,
        );
        siteHas(ten, [q2]);
        await syncOn(due);
        expect(await syncOn(due), 0);

        await db.delete(db.financialData).go();
        siteHas(['1101'], [q3]);
        expect(await syncOn(due), 1);
      });

      test('沒有任何成交：不判斷', () async {
        await addReports({'1101': 3000});
        expect(await syncer.syncMissingIncome(date: due), 0);
      });

      test('已申報的公司網站一家都查不到：回報；不到五家時不判斷', () async {
        // 1110 沒有財報也沒有申報：一次查五家，其中已申報的只有四家
        await addEps(
          ten.take(9).toList(),
          q2,
          FinancialStatementSyncer.incomeOrigin,
        );
        await addReports({for (final s in ten.take(4)) s: 3000});
        expect(await syncOn(beforeDue), 0);
        expect(compare.epsRequested, hasLength(5));
        await addReports({for (final s in ten.take(5)) s: 3000});
        await expectLater(syncOn(beforeDue), throwsA(isA<ParseException>()));
      });
    });

    group('失敗', () {
      final many = [for (var i = 1001; i <= 1150; i++) '$i'];

      Future<void> twoBatches() async {
        await addStocks(many);
        await addReports({for (final s in many) s: null});
        siteHas(many, [q1, q2, q3]);
      }

      test('五項沒到齊就不寫；網路錯誤不再查下一批', () async {
        await twoBatches();
        compare.failWhen = (item, _) => item == FinancialCompareItem.revenue
            ? const NetworkException('斷線')
            : null;

        await expectLater(sync(), throwsA(isA<NetworkException>()));
        expect(await stored('1001'), isEmpty);
        expect(compare.epsRequested, isNot(contains('1101')));
      });

      test('一批的內容不對：下一批照寫，最後仍回報', () async {
        await twoBatches();
        compare.failWhen = (_, symbols) =>
            symbols.contains('1001') ? const ParseException('格式不對') : null;

        await expectLater(sync(), throwsA(isA<ParseException>()));
        expect(await stored('1001'), isEmpty);
        expect(await stored('1150'), isNotEmpty);
      });

      test('被限流：改拋網路錯誤，不中止整輪更新，訊息也不像限流', () async {
        await twoBatches();
        for (final error in const [
          RateLimitException(),
          NetworkException('請求失敗', '狀態碼 429'),
        ]) {
          compare.failWhen = (_, _) => error;
          await expectLater(
            sync(),
            throwsA(
              isA<NetworkException>().having(
                // 設定頁用訊息文字判斷是不是每日行情的來源被限流
                (e) => isRateLimitError('$e'),
                '訊息像限流',
                isFalse,
              ),
            ),
          );
        }
      });
    });
  });

  group('指定公司與起始日（校準資料回補）', () {
    test('不管手上有沒有都重抓，只寫起始日之後', () async {
      await addStocks(['1101', '2330']);
      await addEps(['2330'], q3, FinancialStatementSyncer.incomeOrigin);
      siteHas(['1101', '2330'], [q1, q2, q3]);

      expect(await syncer.syncIncome(['1101', '2330'], since: q2), (
        companies: 2,
        rows: 20,
        error: null,
      ));
      expect(
        (await stored('2330', 'EPS')).map((e) => e.date),
        unorderedEquals([q2, q3]),
      );
    });

    test('一批的內容不對：其餘照寫，寫了多少和錯誤一起回傳', () async {
      final symbols = [for (var i = 1001; i <= 1150; i++) '$i'];
      await addStocks(symbols);
      siteHas(symbols, [q3]);
      const error = ParseException('格式不對');
      compare.failWhen = (_, batch) => batch.contains('1001') ? error : null;
      expect(await syncer.syncIncome(symbols, since: q3), (
        companies: 50,
        rows: 250,
        error: error,
      ));
    });

    test('網站只有起始日之前的資料：不算查到', () async {
      await addStocks(['2330']);
      siteHas(['2330'], [q1]);
      expect((await syncer.syncIncome(['2330'], since: q3)).companies, 0);
      expect(compare.calls, hasLength(1));
    });

    test('沒有一次的批數上限', () async {
      final symbols = [for (var i = 1001; i <= 1601; i++) '$i'];
      await addStocks(symbols);
      siteHas(symbols, [q3]);
      expect((await syncer.syncIncome(symbols, since: q1)).companies, 601);
    });
  });

  group('過去各季的權益總計', () {
    // 十家有成交的公司：一季要有九家才算齊
    final symbols = [for (var i = 1101; i <= 1110; i++) '$i'];

    Future<int> sync() => syncer.syncEquityHistory(date: tradeDate);

    Future<void> addEquity(DateTime date, int count, String origin) =>
        addFinancial(
          symbols.take(count).toList(),
          date,
          type: 'BALANCE',
          dataType: 'Equity',
          origin: origin,
        );

    setUp(() async {
      await addStocks(symbols);
      await addReports({for (final s in symbols) s: null});
      mops.respond = (_, _, market) => switch (market) {
        MopsMarket.sii => {for (final s in symbols.take(6)) s: 500, '9999': 1},
        MopsMarket.otc => {for (final s in symbols.skip(6)) s: 700},
      };
    });

    test('缺的季兩個市場一起抓，由近到遠、一輪兩季', () async {
      expect(await sync(), 2);
      expect(mops.calls, [
        (2026, 2, MopsMarket.sii),
        (2026, 2, MopsMarket.otc),
        (2026, 1, MopsMarket.sii),
        (2026, 1, MopsMarket.otc),
      ]);
      final equity = (await stored('1101')).singleWhere((e) => e.date == q2);
      expect(equity.value, 500);
      expect(equity.statementType, 'BALANCE');
      expect(equity.dataType, 'Equity');
      expect((await stored('1110')).first.value, 700);
    });

    test('已經有九成的季不抓，不到九成的才抓', () async {
      await addEquity(q2, 9, '官方季報(t187ap07)');
      await addEquity(q1, 8, '權益總額');
      await sync();
      expect(mops.calls.first, (2026, 1, MopsMarket.sii));
      expect(mops.calls, isNot(contains((2026, 2, MopsMarket.sii))));
    });

    test('抓過的季不再抓，就算檔數還是不到九成', () async {
      mops.respond = (_, _, market) => {
        market == MopsMarket.sii ? '1101' : '1110': 500,
      };
      for (var i = 0; i < 5; i++) {
        await sync();
      }
      expect(mops.calls, hasLength(16));
      expect(mops.calls.toSet(), hasLength(16));
    });

    test('總資產的列不算進權益的檔數', () async {
      for (final dataType in ['Equity', 'TotalAssets']) {
        await addFinancial(
          symbols.take(5).toList(),
          q2,
          type: 'BALANCE',
          dataType: dataType,
          origin: '官方季報(t187ap07)',
        );
      }
      await sync();
      expect(mops.calls.first, (2026, 2, MopsMarket.sii));
    });

    test('往回補到最新一季的兩年前為止', () async {
      for (var i = 0; i < 6; i++) {
        await sync();
      }
      expect(mops.calls.map((c) => (c.$1, c.$2)).toSet(), {
        (2026, 2),
        (2026, 1),
        (2025, 4),
        (2025, 3),
        (2025, 2),
        (2025, 1),
        (2024, 4),
        (2024, 3),
      });
      expect(mops.calls, hasLength(16));
    });

    test('一個市場失敗或沒有資料：這一季都不寫', () async {
      final ok = mops.respond;
      mops.respond = (y, q, market) => market == MopsMarket.otc
          ? throw const RateLimitException()
          : ok(y, q, market);
      await expectLater(sync(), throwsA(isA<NetworkException>()));
      expect(await stored('1101'), isEmpty);

      mops.respond = (y, q, market) =>
          market == MopsMarket.otc ? const {} : ok(y, q, market);
      await expectLater(sync(), throwsA(isA<ParseException>()));
      expect(await stored('1101'), isEmpty);
    });

    test('還沒有季報清單：不抓', () async {
      await db.delete(db.quarterlyReport).go();
      expect(await sync(), 0);
      expect(mops.calls, isEmpty);
    });
  });
}
