import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/core/constants/calibrated_scores/horizon.dart';

/// AppDatabase 單元測試
///
/// 測試 Drift SQLite 資料庫的 CRUD 操作，
/// 涵蓋 StockMaster、DailyPrice、Watchlist、Analysis、Reason、Settings、Update Run。

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting();
  });

  tearDown(() async {
    await db.close();
  });

  /// Helper to insert test stock master entries required by foreign keys
  Future<void> insertTestStocks() async {
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '2330', name: '台積電', market: 'TWSE'),
      StockMasterCompanion.insert(symbol: '2317', name: '鴻海', market: 'TWSE'),
      StockMasterCompanion.insert(symbol: '2454', name: '聯發科', market: 'TWSE'),
    ]);
  }

  group('AppDatabase', () {
    group('StockMaster Operations', () {
      test('upsert and retrieve stock', () async {
        await db.upsertStock(
          StockMasterCompanion.insert(
            symbol: '2330',
            name: '台積電',
            market: 'TWSE',
          ),
        );

        final stock = await db.getStock('2330');

        expect(stock, isNotNull);
        expect(stock!.symbol, '2330');
        expect(stock.name, '台積電');
        expect(stock.market, 'TWSE');
      });

      test('return null for non-existent stock', () async {
        final stock = await db.getStock('9999');

        expect(stock, isNull);
      });

      test('batch upsert stocks', () async {
        await db.upsertStocks([
          StockMasterCompanion.insert(
            symbol: '2330',
            name: '台積電',
            market: 'TWSE',
          ),
          StockMasterCompanion.insert(
            symbol: '2317',
            name: '鴻海',
            market: 'TWSE',
          ),
        ]);

        final stocks = await db.getAllActiveStocks();

        expect(stocks.length, 2);
      });

      test('get stocks batch', () async {
        await db.upsertStocks([
          StockMasterCompanion.insert(
            symbol: '2330',
            name: '台積電',
            market: 'TWSE',
          ),
          StockMasterCompanion.insert(
            symbol: '2317',
            name: '鴻海',
            market: 'TWSE',
          ),
        ]);

        final result = await db.getStocksBatch(['2330', '2317', '9999']);

        expect(result.length, 2);
        expect(result['2330']?.name, '台積電');
        expect(result['2317']?.name, '鴻海');
        expect(result['9999'], isNull);
      });

      test('search stocks by symbol or name', () async {
        await db.upsertStocks([
          StockMasterCompanion.insert(
            symbol: '2330',
            name: '台積電',
            market: 'TWSE',
          ),
          StockMasterCompanion.insert(
            symbol: '2317',
            name: '鴻海',
            market: 'TWSE',
          ),
        ]);

        final bySymbol = await db.searchStocks('2330');
        expect(bySymbol.length, 1);
        expect(bySymbol.first.symbol, '2330');

        final byName = await db.searchStocks('積電');
        expect(byName.length, 1);
        expect(byName.first.symbol, '2330');
      });

      group('搜尋股票：輸入法打出來的字', () {
        setUp(
          () => db.upsertStocks([
            for (final (symbol, name) in [
              ('2330', '台積電'),
              ('00981A', '主動統一台股增長'),
              ('4966', '譜瑞-KY'),
            ])
              StockMasterCompanion.insert(
                symbol: symbol,
                name: name,
                market: 'TWSE',
              ),
          ]),
        );

        for (final (typed, found) in [
          ('２３３０', ['2330']),
          ('２３', ['2330']),
          ('９８１ａ', ['00981A']),
          ('ＫＹ', ['4966']),
          ('　2330 ', ['2330']),
          // % 與 _ 當一般文字比，不是萬用字元
          ('％', <String>[]),
          ('2_30', <String>[]),
          // 只打空白不算搜尋
          ('　', <String>[]),
        ]) {
          test('「$typed」找到 $found', () async {
            final result = await db.searchStocks(typed);
            expect(result.map((s) => s.symbol), found);
          });
        }
      });

      group('搜尋股票：越像打的字排越前面', () {
        // 照這個順序寫進去：沒有排序時就是這個順序
        setUp(
          () => db.upsertStocks([
            for (final (symbol, name) in [
              ('00692', '富邦公司治理'),
              ('006208', '富邦台50'),
              ('0052', '富邦科技'),
              ('2607', '榮運'),
              ('1608', '華榮電纜'),
              ('2618', '長榮航'),
              ('2609', '新長榮'),
              ('2603', '長榮'),
              ('1234', '黑松'),
              ('2344', '華邦電'),
              ('2347', '聯強'),
              ('23', '測試短碼'),
              ('2881', '富邦金'),
              ('8454', '富邦媒'),
            ])
              StockMasterCompanion.insert(
                symbol: symbol,
                name: name,
                market: 'TWSE',
              ),
          ]),
        );

        for (final (typed, found, why) in [
          ('23', ['23', '2344', '2347', '1234'], '代號相同 → 代號開頭 → 代號中間'),
          ('長榮', ['2603', '2618', '2609'], '名稱相同 → 名稱開頭 → 名稱中間'),
          (
            '富邦',
            ['2881', '8454', '0052', '006208', '00692'],
            '名稱開頭：短的在前，一樣長照代號',
          ),
          ('榮', ['2607', '1608', '2603', '2609', '2618'], '名稱中間：照代號，不看名稱長短'),
        ]) {
          test('「$typed」：$why', () async {
            final result = await db.searchStocks(typed);
            expect(result.map((s) => s.symbol), found);
          });
        }

        test('代號開頭排在名稱開頭前面', () async {
          await db.upsertStocks([
            StockMasterCompanion.insert(
              symbol: '9999',
              name: '88測試',
              market: 'TWSE',
            ),
            StockMasterCompanion.insert(
              symbol: '8899',
              name: '某股份公司',
              market: 'TWSE',
            ),
          ]);
          final result = await db.searchStocks('88');
          expect(result.map((s) => s.symbol), ['8899', '9999', '2881']);
        });

        test('英文不分大小寫：代號與名稱開頭都認得', () async {
          await db.upsertStocks([
            for (final (symbol, name) in [
              ('1001', '測試TPK'),
              ('1002', 'TPK-KY'),
              ('TPK9', '測試代號'),
            ])
              StockMasterCompanion.insert(
                symbol: symbol,
                name: name,
                market: 'TWSE',
              ),
          ]);
          final result = await db.searchStocks('tpk');
          expect(result.map((s) => s.symbol), ['TPK9', '1002', '1001']);
        });
      });
    });

    group('DailyPrice Operations', () {
      setUp(() async {
        await insertTestStocks();
      });

      test('insert and retrieve price history', () async {
        final now = DateTime.now();
        final today = DateTime.utc(now.year, now.month, now.day);

        await db.insertPrices([
          DailyPriceCompanion.insert(
            symbol: '2330',
            date: today.subtract(const Duration(days: 1)),
            close: const Value(100.0),
            volume: const Value(1000.0),
          ),
          DailyPriceCompanion.insert(
            symbol: '2330',
            date: today,
            close: const Value(105.0),
            volume: const Value(1500.0),
          ),
        ]);

        final history = await db.getPriceHistory(
          '2330',
          startDate: today.subtract(const Duration(days: 5)),
        );

        expect(history.length, 2);
        expect(history.first.close, 100.0);
        expect(history.last.close, 105.0);
      });

      test('get latest price', () async {
        final now = DateTime.now();
        final today = DateTime.utc(now.year, now.month, now.day);

        await db.insertPrices([
          DailyPriceCompanion.insert(
            symbol: '2330',
            date: today.subtract(const Duration(days: 1)),
            close: const Value(100.0),
          ),
          DailyPriceCompanion.insert(
            symbol: '2330',
            date: today,
            close: const Value(105.0),
          ),
        ]);

        final latest = await db.getLatestPrice('2330');

        expect(latest, isNotNull);
        expect(latest!.close, 105.0);
      });

      test('get latest prices batch', () async {
        final now = DateTime.now();
        final today = DateTime.utc(now.year, now.month, now.day);

        await db.insertPrices([
          DailyPriceCompanion.insert(
            symbol: '2330',
            date: today,
            close: const Value(105.0),
          ),
          DailyPriceCompanion.insert(
            symbol: '2317',
            date: today,
            close: const Value(50.0),
          ),
        ]);

        final result = await db.getLatestPricesBatch(['2330', '2317']);

        expect(result.length, 2);
        expect(result['2330']?.close, 105.0);
        expect(result['2317']?.close, 50.0);
      });

      test('get price history batch', () async {
        final now = DateTime.now();
        final today = DateTime.utc(now.year, now.month, now.day);

        await db.insertPrices([
          DailyPriceCompanion.insert(
            symbol: '2330',
            date: today.subtract(const Duration(days: 1)),
            close: const Value(100.0),
          ),
          DailyPriceCompanion.insert(
            symbol: '2330',
            date: today,
            close: const Value(105.0),
          ),
          DailyPriceCompanion.insert(
            symbol: '2317',
            date: today,
            close: const Value(50.0),
          ),
        ]);

        final result = await db.getPriceHistoryBatch([
          '2330',
          '2317',
        ], startDate: today.subtract(const Duration(days: 5)));

        expect(result['2330']?.length, 2);
        expect(result['2317']?.length, 1);
      });

      test('handle price with null close and volume', () async {
        final now = DateTime.now();
        final today = DateTime.utc(now.year, now.month, now.day);

        // Insert price without close and volume (both optional)
        await db.insertPrices([
          DailyPriceCompanion.insert(
            symbol: '2330',
            date: today,
            // close and volume are optional, using Value.absent()
          ),
        ]);

        final latest = await db.getLatestPrice('2330');

        expect(latest, isNotNull);
        expect(latest!.close, isNull);
        expect(latest.volume, isNull);
      });

      test('handle empty batch queries', () async {
        final now = DateTime.now();
        final today = DateTime.utc(now.year, now.month, now.day);

        // Query with empty symbol list
        final result = await db.getLatestPricesBatch([]);

        expect(result, isEmpty);

        // Query history for non-existent symbols
        final historyResult = await db.getPriceHistoryBatch([
          '9999',
        ], startDate: today.subtract(const Duration(days: 5)));

        expect(historyResult['9999'], isNull);
      });
    });

    group('Watchlist Operations', () {
      setUp(() async {
        await insertTestStocks();
      });

      test('add to watchlist', () async {
        await db.addToWatchlist('2330');

        final watchlist = await db.getWatchlist();

        expect(watchlist.length, 1);
        expect(watchlist.first.symbol, '2330');
      });

      test('remove from watchlist', () async {
        await db.addToWatchlist('2330');
        await db.removeFromWatchlist('2330');

        final watchlist = await db.getWatchlist();

        expect(watchlist, isEmpty);
      });

      test('check if in watchlist', () async {
        await db.addToWatchlist('2330');

        expect(await db.isInWatchlist('2330'), isTrue);
        expect(await db.isInWatchlist('2317'), isFalse);
      });

      test('ignore duplicate watchlist entries', () async {
        await db.addToWatchlist('2330');
        await db.addToWatchlist('2330'); // Duplicate

        final watchlist = await db.getWatchlist();

        expect(watchlist.length, 1);
      });
    });

    group('Analysis Operations', () {
      setUp(() async {
        await insertTestStocks();
      });

      test('insert and retrieve analysis', () async {
        final now = DateTime.now();
        final today = DateTime.utc(now.year, now.month, now.day);

        await db.insertAnalysis(
          DailyAnalysisCompanion.insert(
            symbol: '2330',
            date: today,
            trendState: 'UP',
            scoreShort: const Value(50.0),
            scoreLong: const Value(50.0),
          ),
        );

        final analysis = await db.getAnalysis('2330', today);

        expect(analysis, isNotNull);
        expect(analysis!.trendState, 'UP');
        expect(analysis.scoreShort, 50.0);
      });

      test('get analyses batch', () async {
        final now = DateTime.now();
        final today = DateTime.utc(now.year, now.month, now.day);

        await db.insertAnalysis(
          DailyAnalysisCompanion.insert(
            symbol: '2330',
            date: today,
            trendState: 'UP',
            scoreShort: const Value(50.0),
            scoreLong: const Value(50.0),
          ),
        );
        await db.insertAnalysis(
          DailyAnalysisCompanion.insert(
            symbol: '2317',
            date: today,
            trendState: 'DOWN',
            scoreShort: const Value(30.0),
            scoreLong: const Value(30.0),
          ),
        );

        final result = await db.getAnalysesBatch(['2330', '2317'], today);

        expect(result.length, 2);
        expect(result['2330']?.trendState, 'UP');
        expect(result['2317']?.trendState, 'DOWN');
      });

      test('get analysis for date', () async {
        final now = DateTime.now();
        final today = DateTime.utc(now.year, now.month, now.day);

        await db.insertAnalysis(
          DailyAnalysisCompanion.insert(
            symbol: '2330',
            date: today,
            trendState: 'UP',
            scoreShort: const Value(50.0),
            scoreLong: const Value(50.0),
          ),
        );
        await db.insertAnalysis(
          DailyAnalysisCompanion.insert(
            symbol: '2317',
            date: today,
            trendState: 'DOWN',
            scoreShort: const Value(30.0),
            scoreLong: const Value(30.0),
          ),
        );

        final analyses = await db.getAnalysisForDate(
          today,
          horizon: Horizon.short,
        );

        expect(analyses.length, 2);
        // Sorted by score descending
        expect(analyses.first.symbol, '2330');
        expect(analyses.last.symbol, '2317');
      });
    });

    group('Reason Operations', () {
      setUp(() async {
        await insertTestStocks();
      });

      test('insert and retrieve reasons', () async {
        final now = DateTime.now();
        final today = DateTime.utc(now.year, now.month, now.day);

        await db.insertReasons([
          DailyReasonCompanion.insert(
            symbol: '2330',
            date: today,
            reasonType: 'VOLUME_SPIKE',
            evidenceJson: '{}',
            ruleScoreShort: const Value(18.0),
            ruleScoreLong: const Value(18.0),
            rank: 1,
          ),
        ]);

        final reasons = await db.getReasons('2330', today);

        expect(reasons.length, 1);
        expect(reasons.first.reasonType, 'VOLUME_SPIKE');
        expect(reasons.first.ruleScoreShort, 18.0);
      });

      test('get reasons batch', () async {
        final now = DateTime.now();
        final today = DateTime.utc(now.year, now.month, now.day);

        await db.insertReasons([
          DailyReasonCompanion.insert(
            symbol: '2330',
            date: today,
            reasonType: 'VOLUME_SPIKE',
            evidenceJson: '{}',
            ruleScoreShort: const Value(18.0),
            ruleScoreLong: const Value(18.0),
            rank: 1,
          ),
          DailyReasonCompanion.insert(
            symbol: '2317',
            date: today,
            reasonType: 'PRICE_SPIKE',
            evidenceJson: '{}',
            ruleScoreShort: const Value(15.0),
            ruleScoreLong: const Value(15.0),
            rank: 1,
          ),
        ]);

        final result = await db.getReasonsBatch(['2330', '2317'], today);

        expect(result['2330']?.length, 1);
        expect(result['2317']?.length, 1);
        expect(result['2330']?.first.reasonType, 'VOLUME_SPIKE');
        expect(result['2317']?.first.reasonType, 'PRICE_SPIKE');
      });

      test('replace reasons atomically', () async {
        final now = DateTime.now();
        final today = DateTime.utc(now.year, now.month, now.day);

        // Insert initial reasons
        await db.insertReasons([
          DailyReasonCompanion.insert(
            symbol: '2330',
            date: today,
            reasonType: 'OLD_REASON',
            evidenceJson: '{}',
            ruleScoreShort: const Value(10.0),
            ruleScoreLong: const Value(10.0),
            rank: 1,
          ),
        ]);

        // Replace with new reasons
        await db.replaceReasons('2330', today, [
          DailyReasonCompanion.insert(
            symbol: '2330',
            date: today,
            reasonType: 'NEW_REASON',
            evidenceJson: '{}',
            ruleScoreShort: const Value(20.0),
            ruleScoreLong: const Value(20.0),
            rank: 1,
          ),
        ]);

        final reasons = await db.getReasons('2330', today);

        expect(reasons.length, 1);
        expect(reasons.first.reasonType, 'NEW_REASON');
      });
    });

    group('Settings Operations', () {
      test('set and get setting', () async {
        await db.setSetting('test_key', 'test_value');

        final value = await db.getSetting('test_key');

        expect(value, 'test_value');
      });

      test('return null for non-existent setting', () async {
        final value = await db.getSetting('non_existent');

        expect(value, isNull);
      });

      test('update existing setting', () async {
        await db.setSetting('test_key', 'old_value');
        await db.setSetting('test_key', 'new_value');

        final value = await db.getSetting('test_key');

        expect(value, 'new_value');
      });
    });

    group('Update Run Operations', () {
      test('create and finish update run', () async {
        final now = DateTime.now();
        final today = DateTime.utc(now.year, now.month, now.day);

        final id = await db.createUpdateRun(today, 'RUNNING');
        await db.finishUpdateRun(id, 'COMPLETED', message: 'Success');

        final latest = await db.getLatestUpdateRun();

        expect(latest, isNotNull);
        expect(latest!.status, 'COMPLETED');
        expect(latest.message, 'Success');
        expect(latest.finishedAt, isNotNull);
      });
    });
  });
}
