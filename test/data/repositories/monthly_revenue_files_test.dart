// 觀測站每月營收檔案的同步（FundamentalRepository.syncRevenueFiles）
//
// 官方會一直更新舊月份的檔案（補申報、更正、新掛牌公司掛牌前的月份），所以
// 沒抓過的要補、抓過的也要輪流重抓。抓取時間記在 market_day_fetch。
import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/market_dataset.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/mops_client.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/data/repositories/fundamental_repository.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockTwse extends Mock implements TwseClient {}

class _MockTpex extends Mock implements TpexClient {}

class _Clock implements AppClock {
  _Clock(this.value);
  DateTime value;
  @override
  DateTime now() => value;
}

typedef _File = (int year, int month, MopsMarket market);

/// 記下每一次請求；預設每個檔案回那個市場的一家公司
class _FakeMops extends Fake implements MopsClient {
  final requests = <_File>[];
  final Map<_File, Object> failures = {};
  final Map<_File, List<MopsMonthlyRevenue>> files = {};
  Object? alwaysFail;

  @override
  Future<List<MopsMonthlyRevenue>> getMonthlyRevenue({
    required int year,
    required int month,
    required MopsMarket market,
  }) async {
    final file = (year, month, market);
    requests.add(file);
    final failure = alwaysFail ?? failures[file];
    if (failure != null) throw failure;
    return files[file] ??
        [_row(market == MopsMarket.sii ? '2330' : '5483', year, month)];
  }
}

MopsMonthlyRevenue _row(
  String code,
  int year,
  int month, {
  double revenue = 1000,
  double momGrowth = 1,
  double yoyGrowth = 2,
}) => MopsMonthlyRevenue(
  code: code,
  year: year,
  month: month,
  revenue: revenue,
  momGrowth: momGrowth,
  yoyGrowth: yoyGrowth,
  ytdYoyGrowth: 3,
);

void main() {
  late AppDatabase db;
  late _FakeMops mops;
  late _Clock clock;
  late FundamentalRepository repo;

  // 12 月 25 日：最新月是 11 月
  final now = DateTime(2026, 12, 25, 15, 30);

  setUp(() async {
    db = AppDatabase.forTesting();
    mops = _FakeMops();
    clock = _Clock(now);
    repo = FundamentalRepository(
      db: db,
      twse: _MockTwse(),
      tpex: _MockTpex(),
      mops: mops,
      clock: clock,
      mopsRequestDelay: Duration.zero,
    );
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '2330', name: '甲', market: 'TWSE'),
      StockMasterCompanion.insert(symbol: '5483', name: '乙', market: 'TPEx'),
      StockMasterCompanion.insert(
        symbol: '9999',
        name: '停用',
        market: 'TWSE',
        isActive: const Value(false),
      ),
    ]);
  });

  tearDown(() => db.close());

  Future<void> markFetched(DateTime month, String market, DateTime at) =>
      db.upsertMarketDayFetch(
        dataset: monthlyRevenueDataset,
        market: market,
        date: month,
        fetchedAt: at,
        rowCount: 1,
      );

  /// 2013 年 1 月到 [until] 的檔案都抓過；越舊的月份抓得越早
  Future<void> markAllFetched(DateTime until) async {
    var at = DateTime(2026, 11, 1);
    for (
      var m = DateTime(ApiConfig.mopsRevenueFirstYear);
      !m.isAfter(until);
      m = DateTime(m.year, m.month + 1)
    ) {
      for (final market in [MarketCode.twse, MarketCode.tpex]) {
        await markFetched(m, market, at);
        at = at.add(const Duration(minutes: 1));
      }
    }
  }

  group('抓哪些檔案', () {
    test('第一次：最新月兩個市場，再由近到遠補沒抓過的，不超過一輪上限', () async {
      await repo.syncRevenueFiles();

      expect(mops.requests.take(6), [
        (2026, 11, MopsMarket.sii),
        (2026, 11, MopsMarket.otc),
        (2026, 10, MopsMarket.sii),
        (2026, 10, MopsMarket.otc),
        (2026, 9, MopsMarket.sii),
        (2026, 9, MopsMarket.otc),
      ]);
      expect(mops.requests, hasLength(2 + ApiConfig.mopsRevenueMissingPerRun));
    });

    test('catchUp：沒抓過的一次抓完，一路到最早那個月', () async {
      await repo.syncRevenueFiles(catchUp: true);

      // 2013/1～2026/11 共 167 個月，兩個市場
      expect(mops.requests.toSet(), hasLength(167 * 2));
      expect(mops.requests, hasLength(167 * 2));
      expect(mops.requests.last, (
        ApiConfig.mopsRevenueFirstYear,
        1,
        MopsMarket.otc,
      ));
    });

    test('一次抓完時逐檔回報；喊停就停在那裡，已經寫的留著', () async {
      final reports = <(int, int)>[];
      await repo.syncRevenueFiles(
        catchUp: true,
        onProgress: (done, total) => reports.add((done, total)),
        shouldStop: () => mops.requests.length == 10,
      );

      expect(mops.requests, hasLength(10));
      expect(reports, [for (var i = 1; i <= 10; i++) (i, 167 * 2)]);
      expect(await repo.revenueFileCoverage(), (
        missing: 167 * 2 - 10,
        total: 167 * 2,
      ));
    });

    test('缺幾個檔案：只算沒抓過的', () async {
      expect(await repo.revenueFileCoverage(), (
        missing: 167 * 2,
        total: 167 * 2,
      ));

      await markAllFetched(DateTime(2026, 11));

      expect((await repo.revenueFileCoverage()).missing, 0);
    });

    test('下一輪接著補更早的；最新月每輪都抓', () async {
      await repo.syncRevenueFiles();
      final first = mops.requests.toSet();
      mops.requests.clear();

      await repo.syncRevenueFiles();

      expect(mops.requests.take(2), [
        (2026, 11, MopsMarket.sii),
        (2026, 11, MopsMarket.otc),
      ]);
      final missing = mops.requests
          .skip(2)
          .take(ApiConfig.mopsRevenueMissingPerRun);
      expect(missing.first, (2025, 10, MopsMarket.sii));
      expect(missing.toSet().intersection(first), isEmpty);
    });

    test('只缺一個市場的月份，只補那個市場', () async {
      await markAllFetched(DateTime(2026, 10));
      await db.customStatement(
        "DELETE FROM market_day_fetch WHERE market = 'TPEx' "
        "AND date LIKE '2020-03-01%'",
      );

      await repo.syncRevenueFiles();

      expect(mops.requests[2], (2020, 3, MopsMarket.otc));
      expect(mops.requests, isNot(contains((2020, 3, MopsMarket.sii))));
    });

    test('還有沒抓過的時候，抓過的也照常輪流重抓：一個檔案一直抓不到，不會讓更新停住', () async {
      await markAllFetched(DateTime(2026, 10));
      await db.customStatement(
        "DELETE FROM market_day_fetch WHERE market = 'TWSE' "
        "AND date LIKE '2020-03-01%'",
      );
      mops.files[(2020, 3, MopsMarket.sii)] = const [];

      for (final oldest in [1, 3]) {
        mops.requests.clear();
        await expectLater(
          repo.syncRevenueFiles(),
          throwsA(isA<ParseException>()),
        );
        expect(mops.requests.skip(2), [
          (2020, 3, MopsMarket.sii),
          (2013, oldest, MopsMarket.sii),
          (2013, oldest, MopsMarket.otc),
          (2013, oldest + 1, MopsMarket.sii),
          (2013, oldest + 1, MopsMarket.otc),
        ]);
      }
    });

    test('都抓過之後：每輪重抓最久沒抓的幾個，輪流更新', () async {
      await markAllFetched(DateTime(2026, 10));

      await repo.syncRevenueFiles();
      expect(mops.requests.skip(2), [
        (2013, 1, MopsMarket.sii),
        (2013, 1, MopsMarket.otc),
        (2013, 2, MopsMarket.sii),
        (2013, 2, MopsMarket.otc),
      ]);

      mops.requests.clear();
      await repo.syncRevenueFiles();
      expect(mops.requests[2], (2013, 3, MopsMarket.sii));
    });

    test('同一天別的資料的抓取紀錄，不當成抓過月營收', () async {
      await markAllFetched(DateTime(2026, 9));
      await markFetched(DateTime(2026, 10), MarketCode.tpex, now);
      await db.upsertMarketDayFetch(
        dataset: 'other',
        market: MarketCode.twse,
        date: DateTime(2026, 10),
        fetchedAt: now,
        rowCount: 1,
      );

      await repo.syncRevenueFiles();

      expect(mops.requests[2], (2026, 10, MopsMarket.sii));
    });

    test('1 月的最新月是去年 12 月', () async {
      clock.value = DateTime(2027, 1, 2);
      await repo.syncRevenueFiles();
      expect(mops.requests.first, (2026, 12, MopsMarket.sii));
    });
  });

  group('寫入', () {
    test('在市的公司都寫，不在市的不寫；增減率與累計年增一起寫', () async {
      mops.files[(2026, 11, MopsMarket.sii)] = [
        _row('2330', 2026, 11, revenue: 500),
        _row('9999', 2026, 11),
        _row('1234', 2026, 11),
      ];

      await repo.syncRevenueFiles();

      final rows = await (db.select(
        db.monthlyRevenue,
      )..where((t) => t.date.equals(DateTime(2026, 11)))).get();
      expect(rows.map((r) => r.symbol), unorderedEquals(['2330', '5483']));
      final row = rows.firstWhere((r) => r.symbol == '2330');
      expect(row.date, DateTime(2026, 11));
      expect(row.revenueYear, 2026);
      expect(row.revenue, 500);
      expect(row.momGrowth, 1);
      expect(row.yoyGrowth, 2);
      expect(row.ytdYoyGrowth, 3);
    });

    test('營收是零或負的：正的增減率只代表虧得比較少，存成空的；負的照存', () async {
      await db.upsertStocks([
        for (final code in ['6001', '6002', '6003'])
          StockMasterCompanion.insert(symbol: code, name: code, market: 'TPEx'),
      ]);
      mops.files[(2026, 11, MopsMarket.otc)] = [
        _row('6001', 2026, 11, revenue: -100, momGrowth: 90, yoyGrowth: -50),
        _row('6002', 2026, 11, revenue: 0, momGrowth: -100, yoyGrowth: 100),
        _row('6003', 2026, 11, revenue: 10, momGrowth: 110, yoyGrowth: 110),
      ];

      await repo.syncRevenueFiles();

      final rows = await (db.select(
        db.monthlyRevenue,
      )..where((t) => t.date.equals(DateTime(2026, 11)))).get();
      expect(
        {
          for (final r in rows)
            if (r.symbol.startsWith('600'))
              r.symbol: (r.momGrowth, r.yoyGrowth),
        },
        {'6001': (null, -50.0), '6002': (-100.0, null), '6003': (110.0, 110.0)},
      );
    });

    test('回傳寫入筆數，記下抓取時間與筆數', () async {
      await markAllFetched(DateTime(2026, 10));
      final count = await repo.syncRevenueFiles();

      expect(count, 2 + ApiConfig.mopsRevenueRefreshPerRun);
      final fetch = await db.getMarketDayFetch(
        monthlyRevenueDataset,
        MarketCode.tpex,
        DateTime(2026, 11),
      );
      expect(fetch!.fetchedAt, now);
      expect(fetch.rowCount, 1);
    });

    test('重抓會更新成檔案裡的新值', () async {
      await markAllFetched(DateTime(2026, 10));
      await repo.syncRevenueFiles();
      mops.files[(2026, 11, MopsMarket.sii)] = [
        _row('2330', 2026, 11, revenue: 777),
      ];

      await repo.syncRevenueFiles();

      final row =
          await (db.select(db.monthlyRevenue)
                ..where((t) => t.symbol.equals('2330'))
                ..where((t) => t.date.equals(DateTime(2026, 11))))
              .getSingle();
      expect(row.revenue, 777);
    });
  });

  group('失敗', () {
    // 申報期限是每月 10 日：之前最新月可能還沒有人申報，檔案只有標題列
    group('最新月，申報期限以前', () {
      setUp(() => clock.value = DateTime(2026, 12, 10, 23));

      test('舊月份空的仍算失敗', () async {
        mops.files[(2026, 10, MopsMarket.sii)] = const [];
        await expectLater(
          repo.syncRevenueFiles(),
          throwsA(isA<ParseException>()),
        );
      });

      test('空的：不記抓取時間，不算失敗', () async {
        mops.files[(2026, 11, MopsMarket.sii)] = const [];

        final count = await repo.syncRevenueFiles();

        expect(count, 1 + ApiConfig.mopsRevenueMissingPerRun);
        expect(
          await db.getMarketDayFetch(
            monthlyRevenueDataset,
            MarketCode.twse,
            DateTime(2026, 11),
          ),
          isNull,
        );
      });
    });

    test('最新月，申報期限過後空的：算失敗', () async {
      clock.value = DateTime(2026, 12, 11);
      mops.files[(2026, 11, MopsMarket.sii)] = const [];
      await expectLater(
        repo.syncRevenueFiles(),
        throwsA(isA<ParseException>()),
      );
    });

    test('最新月連不上：不分日期都停下來、算失敗', () async {
      for (final day in [1, 11]) {
        clock.value = DateTime(2026, 12, day);
        mops
          ..requests.clear()
          ..alwaysFail = const NetworkException('x');
        await expectLater(
          repo.syncRevenueFiles(),
          throwsA(isA<NetworkException>()),
        );
        expect(mops.requests, hasLength(1));
      }
    });

    test('舊月份連不上：停下來、拋錯並寫明哪個檔案，先前抓到的留著', () async {
      mops.failures[(2026, 9, MopsMarket.sii)] = const NetworkException('斷線');

      await expectLater(
        repo.syncRevenueFiles(),
        throwsA(
          isA<NetworkException>().having(
            (e) => e.message,
            'message',
            startsWith('上市 2026/9 月營收檔案'),
          ),
        ),
      );

      expect(mops.requests.last, (2026, 9, MopsMarket.sii));
      final months = await db.select(db.monthlyRevenue).get();
      expect(months.map((r) => r.revenueMonth).toSet(), {10, 11});
    });

    test('限流與 WAF 頁也改拋不帶原因的 NetworkException，不中止整輪更新', () async {
      for (final failure in const [
        RateLimitException('429'),
        ApiException('MOPS 回應非 CSV', null),
      ]) {
        mops
          ..requests.clear()
          ..alwaysFail = failure;
        await expectLater(
          repo.syncRevenueFiles(),
          throwsA(
            isA<NetworkException>().having((e) => e.cause, 'cause', isNull),
          ),
        );
        expect(mops.requests, hasLength(1));
      }
    });

    test('檔案內容不對：跳過它、其餘照抓，最後拋第一個錯', () async {
      mops.failures[(2026, 9, MopsMarket.sii)] = const FormatException('欄位漂移');
      mops.failures[(2026, 8, MopsMarket.sii)] = const FormatException('欄位漂移');

      await expectLater(
        repo.syncRevenueFiles(),
        throwsA(
          isA<ParseException>().having(
            (e) => e.message,
            'message',
            startsWith('上市 2026/9 月營收檔案'),
          ),
        ),
      );

      expect(mops.requests, hasLength(2 + ApiConfig.mopsRevenueMissingPerRun));
      expect(
        await db.getMarketDayFetch(
          monthlyRevenueDataset,
          MarketCode.twse,
          DateTime(2026, 9),
        ),
        isNull,
        reason: '沒寫入的檔案下一輪要再抓',
      );
    });

    test('最新月的檔案內容不對也要拋錯', () async {
      mops.failures[(2026, 11, MopsMarket.otc)] = const FormatException('欄位漂移');
      await expectLater(
        repo.syncRevenueFiles(),
        throwsA(isA<ParseException>()),
      );
    });

    test('舊月份沒有任何公司：算失敗，不當成抓過', () async {
      mops.files[(2026, 10, MopsMarket.sii)] = const [];

      await expectLater(
        repo.syncRevenueFiles(),
        throwsA(isA<ParseException>()),
      );
      expect(
        await db.getMarketDayFetch(
          monthlyRevenueDataset,
          MarketCode.twse,
          DateTime(2026, 10),
        ),
        isNull,
      );
    });

    test('檔案裡沒有一家在市：算失敗，不當成抓過', () async {
      mops.files[(2026, 10, MopsMarket.otc)] = [_row('1234', 2026, 10)];

      await expectLater(
        repo.syncRevenueFiles(),
        throwsA(isA<ParseException>()),
      );
      expect(
        await db.getMarketDayFetch(
          monthlyRevenueDataset,
          MarketCode.tpex,
          DateTime(2026, 10),
        ),
        isNull,
      );
    });

    test('讀抓取紀錄失敗包成 DatabaseException', () async {
      await db.customStatement('DROP TABLE market_day_fetch');
      await expectLater(
        repo.syncRevenueFiles(),
        throwsA(isA<DatabaseException>()),
      );
      expect(mops.requests, isEmpty);
    });

    test('寫入失敗包成 DatabaseException，抓取時間不留下', () async {
      await db.customStatement(
        'CREATE TRIGGER boom BEFORE INSERT ON monthly_revenue '
        "BEGIN SELECT RAISE(ABORT, 'boom'); END",
      );
      await expectLater(
        repo.syncRevenueFiles(),
        throwsA(isA<DatabaseException>()),
      );
      expect(await db.select(db.marketDayFetch).get(), isEmpty);
    });
  });
}
