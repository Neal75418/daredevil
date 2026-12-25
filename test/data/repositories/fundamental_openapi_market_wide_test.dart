// openapi 的整市場估值與月營收（FundamentalRepository）
//
// 上櫃以前只存自選與當天候選，其餘抓回來就丟掉，個股頁因此大多沒有資料。
// 月營收以觀測站的檔案為主，openapi 只補那個月還沒有資料的公司。
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/finmind_client.dart';
import 'package:daredevil/data/remote/mops_client.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/data/repositories/fundamental_repository.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockFinMind extends Mock implements FinMindClient {}

class _MockTwse extends Mock implements TwseClient {}

class _MockTpex extends Mock implements TpexClient {}

class _MockMops extends Mock implements MopsClient {}

void main() {
  late AppDatabase db;
  late _MockTwse twse;
  late _MockTpex tpex;
  late FundamentalRepository repo;

  final day = DateTime(2026, 12, 24);

  setUp(() async {
    db = AppDatabase.forTesting();
    twse = _MockTwse();
    tpex = _MockTpex();
    repo = FundamentalRepository(
      db: db,
      finMind: _MockFinMind(),
      twse: twse,
      tpex: tpex,
      mops: _MockMops(),
    );
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '1101', name: '甲', market: 'TWSE'),
      StockMasterCompanion.insert(symbol: '2330', name: '乙', market: 'TWSE'),
      StockMasterCompanion.insert(symbol: '5483', name: '丙', market: 'TPEx'),
      StockMasterCompanion.insert(symbol: '6547', name: '丁', market: 'TPEx'),
      StockMasterCompanion.insert(
        symbol: '8888',
        name: '停用',
        market: 'TPEx',
        isActive: const Value(false),
      ),
    ]);
  });

  tearDown(() => db.close());

  group('上櫃估值', () {
    TpexValuation valuation(String code, {double per = 10, DateTime? date}) =>
        TpexValuation(
          date: date ?? day,
          code: code,
          name: code,
          per: per,
          pbr: 1.5,
          dividendYield: 4,
        );

    test('整個市場都寫，不限自選或候選；不在市的不寫', () async {
      when(() => tpex.getAllValuation(date: any(named: 'date'))).thenAnswer(
        (_) async => [
          valuation('5483'),
          valuation('6547', per: 20),
          valuation('8888'),
          valuation('7777'),
        ],
      );

      expect(await repo.syncOtcValuation(day), 2);

      final rows = await db.select(db.stockValuation).get();
      expect(rows.map((r) => r.symbol), unorderedEquals(['5483', '6547']));
      final row = rows.firstWhere((r) => r.symbol == '6547');
      expect(row.date, day);
      expect(row.per, 20);
      expect(row.pbr, 1.5);
      expect(row.dividendYield, 4);
    });

    test('前一天才更新過也照寫：評分要用當天的估值', () async {
      await db.insertValuationData([
        StockValuationCompanion.insert(
          symbol: '5483',
          date: DateTime(2026, 12, 23),
          per: const Value(9),
        ),
      ]);
      when(
        () => tpex.getAllValuation(date: any(named: 'date')),
      ).thenAnswer((_) async => [valuation('5483')]);

      expect(await repo.syncOtcValuation(day), 1);
      expect((await db.getLatestValuationsBatch(['5483']))['5483']!.date, day);
    });

    test('來源還是前一天的：記在來源的日期，不當成今天的', () async {
      final previous = DateTime(2026, 12, 23);
      when(
        () => tpex.getAllValuation(date: any(named: 'date')),
      ).thenAnswer((_) async => [valuation('5483', date: previous)]);

      await repo.syncOtcValuation(day);

      final row = await db.select(db.stockValuation).getSingle();
      expect(row.date, previous);
    });

    test('來源沒有資料，或沒有一家在市：算失敗', () async {
      for (final rows in [
        <TpexValuation>[],
        [valuation('7777')],
      ]) {
        when(
          () => tpex.getAllValuation(date: any(named: 'date')),
        ).thenAnswer((_) async => rows);
        await expectLater(
          repo.syncOtcValuation(day),
          throwsA(isA<ParseException>()),
        );
      }
    });

    test('網路錯誤與限流原樣拋，其餘包成 DatabaseException', () async {
      for (final (thrown, matcher) in [
        (const NetworkException('斷線'), isA<NetworkException>()),
        (const RateLimitException(), isA<RateLimitException>()),
        (Exception('格式變了'), isA<DatabaseException>()),
      ]) {
        when(
          () => tpex.getAllValuation(date: any(named: 'date')),
        ).thenThrow(thrown);
        await expectLater(repo.syncOtcValuation(day), throwsA(matcher));
      }
    });
  });

  group('月營收補缺', () {
    TwseMonthlyRevenue twseRow(
      String code, {
      double revenue = 100,
      int month = 11,
    }) => TwseMonthlyRevenue(
      year: 2026,
      month: month,
      code: code,
      name: code,
      revenue: revenue,
      momGrowth: 1,
      yoyGrowth: 2,
      ytdYoyGrowth: 3,
    );
    TpexMonthlyRevenue tpexRow(String code, {double revenue = 100}) =>
        TpexMonthlyRevenue(
          date: DateTime(2026, 11),
          code: code,
          name: code,
          revenue: revenue,
          revenueYear: 2026,
          revenueMonth: 11,
          momGrowth: 1,
          yoyGrowth: 2,
          ytdYoyGrowth: 3,
        );

    Future<void> have(String symbol, {int year = 2026, int month = 11}) =>
        db.insertMonthlyRevenue([
          MonthlyRevenueCompanion.insert(
            symbol: symbol,
            date: DateTime(year, month),
            revenueYear: year,
            revenueMonth: month,
            revenue: 999,
          ),
        ]);

    Future<Map<String, MonthlyRevenueEntry>> november() async => {
      for (final r in await (db.select(
        db.monthlyRevenue,
      )..where((t) => t.revenueMonth.equals(11))).get())
        r.symbol: r,
    };

    test('上市：只補那個月還沒有的公司，已有的不覆蓋', () async {
      await have('1101');
      await have('2330', month: 10);
      when(() => twse.getAllMonthlyRevenue()).thenAnswer(
        (_) async => [twseRow('1101'), twseRow('2330'), twseRow('7777')],
      );

      expect(await repo.syncAllMarketRevenue(), 1);

      final rows = await november();
      expect(rows['1101']!.revenue, 999, reason: '觀測站的值比 openapi 新');
      expect(rows['2330']!.revenue, 100);
      expect(rows['2330']!.date, DateTime(2026, 11));
      expect(rows['2330']!.momGrowth, 1);
      expect(rows['2330']!.yoyGrowth, 2);
      expect(rows['2330']!.ytdYoyGrowth, 3);
      expect(rows.keys, unorderedEquals(['1101', '2330']));
    });

    test('來源沒有資料：算失敗', () async {
      when(() => twse.getAllMonthlyRevenue()).thenAnswer((_) async => []);
      when(() => tpex.getAllMonthlyRevenue()).thenAnswer((_) async => []);
      await expectLater(
        repo.syncAllMarketRevenue(),
        throwsA(isA<ParseException>()),
      );
      await expectLater(repo.syncOtcRevenue(), throwsA(isA<ParseException>()));
    });

    test('去年同月有資料，不當成今年已經有', () async {
      await have('2330', year: 2025);
      when(
        () => twse.getAllMonthlyRevenue(),
      ).thenAnswer((_) async => [twseRow('2330')]);
      expect(await repo.syncAllMarketRevenue(), 1);
    });

    test('來源混著不同月份：每一列看它自己那個月有沒有', () async {
      await have('2330');
      when(
        () => twse.getAllMonthlyRevenue(),
      ).thenAnswer((_) async => [twseRow('1101'), twseRow('2330', month: 10)]);
      expect(await repo.syncAllMarketRevenue(), 2);
    });

    test('上櫃：整個市場都補，不限自選或候選；不在市的不寫', () async {
      await have('5483');
      when(() => tpex.getAllMonthlyRevenue()).thenAnswer(
        (_) async => [tpexRow('5483'), tpexRow('6547'), tpexRow('8888')],
      );

      expect(await repo.syncOtcRevenue(), 1);

      final rows = await november();
      expect(rows['5483']!.revenue, 999);
      expect(rows['6547']!.revenue, 100);
      expect(rows.keys, unorderedEquals(['5483', '6547']));
    });

    test('都有了就不寫', () async {
      await have('1101');
      when(
        () => twse.getAllMonthlyRevenue(),
      ).thenAnswer((_) async => [twseRow('1101')]);
      expect(await repo.syncAllMarketRevenue(), 0);
    });

    test('網路錯誤與限流原樣拋，其餘包成 DatabaseException', () async {
      for (final (thrown, matcher) in [
        (const NetworkException('斷線'), isA<NetworkException>()),
        (const RateLimitException(), isA<RateLimitException>()),
        (Exception('格式變了'), isA<DatabaseException>()),
      ]) {
        when(() => twse.getAllMonthlyRevenue()).thenThrow(thrown);
        when(() => tpex.getAllMonthlyRevenue()).thenThrow(thrown);
        await expectLater(repo.syncAllMarketRevenue(), throwsA(matcher));
        await expectLater(repo.syncOtcRevenue(), throwsA(matcher));
      }
    });
  });
}
