import 'dart:math';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/device_time.dart';

/// 資料之前就設好的提醒：成交量、穿越與新高新低只看設定之後的收盤
Future<int> _createEarlierAlert(
  AppDatabase db, {
  required String symbol,
  required String alertType,
  required double targetValue,
}) async {
  final id = await db.createPriceAlert(
    symbol: symbol,
    alertType: alertType,
    targetValue: targetValue,
  );
  await db.updatePriceAlert(
    id,
    PriceAlertCompanion(
      createdAt: Value(DeviceTime.now().subtract(const Duration(days: 60))),
    ),
  );
  return id;
}

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting();
  });

  tearDown(() async {
    await db.close();
  });

  group('Volume Alerts', () {
    setUp(() async {
      // 插入股票主檔
      await db.upsertStocks([
        StockMasterCompanion.insert(
          symbol: '2330',
          name: '台積電',
          market: 'TWSE',
        ),
      ]);

      // 插入 20 天歷史價格（平均成交量 = 10000）
      final now = DeviceTime.now();
      final prices = <DailyPriceCompanion>[];
      for (int i = 0; i < 20; i++) {
        prices.add(
          DailyPriceCompanion.insert(
            symbol: '2330',
            date: now.subtract(Duration(days: 20 - i)),
            open: const Value(500.0),
            high: const Value(510.0),
            low: const Value(490.0),
            close: const Value(500.0),
            volume: const Value(10000.0),
          ),
        );
      }
      await db.insertPrices(prices);
    });

    test(
      'VOLUME_SPIKE triggers when volume >= 4x average and price change >= 1.5%',
      () async {
        // 新增最新一天成交量 40000 (4x)
        await db.insertPrices([
          DailyPriceCompanion.insert(
            symbol: '2330',
            date: DeviceTime.now(),
            close: const Value(510.0),
            volume: const Value(40000.0),
          ),
        ]);

        // 建立 VOLUME_SPIKE 警示
        final alertId = await _createEarlierAlert(
          db,
          symbol: '2330',
          alertType: 'VOLUME_SPIKE',
          targetValue: 2.0, // 這個值對 VOLUME_SPIKE 不重要
        );

        // 檢查警示 - 成交量 40000 (4x)、價格變動 2%
        final triggered = await db.checkAlerts(
          {'2330': 510.0},
          {'2330': 2.0}, // 2% 價格變動
        );

        expect(triggered.length, 1);
        expect(triggered.first.id, alertId);
      },
    );

    test('VOLUME_SPIKE doesn\'t trigger when volume < 4x average', () async {
      // 成交量 30000 (3x) - 不足 4x
      await db.insertPrices([
        DailyPriceCompanion.insert(
          symbol: '2330',
          date: DeviceTime.now(),
          close: const Value(510.0),
          volume: const Value(30000.0),
        ),
      ]);

      await _createEarlierAlert(
        db,
        symbol: '2330',
        alertType: 'VOLUME_SPIKE',
        targetValue: 2.0,
      );

      final triggered = await db.checkAlerts({'2330': 510.0}, {'2330': 2.0});

      expect(triggered, isEmpty);
    });

    test('VOLUME_SPIKE doesn\'t trigger when price change < 1.5%', () async {
      // 成交量 40000 (4x) 但價格變動只有 1%
      await db.insertPrices([
        DailyPriceCompanion.insert(
          symbol: '2330',
          date: DeviceTime.now(),
          close: const Value(505.0),
          volume: const Value(40000.0),
        ),
      ]);

      await _createEarlierAlert(
        db,
        symbol: '2330',
        alertType: 'VOLUME_SPIKE',
        targetValue: 2.0,
      );

      final triggered = await db.checkAlerts(
        {'2330': 505.0},
        {'2330': 1.0}, // 只有 1% 價格變動
      );

      expect(triggered, isEmpty);
    });

    // targetValue 單位是張（UI：「成交量高於 {value} 張」），DB volume 是股
    test('VOLUME_ABOVE triggers when current volume >= target', () async {
      // 最新一天成交量 2 萬張（2000 萬股）>= 1.5 萬張
      await db.insertPrices([
        DailyPriceCompanion.insert(
          symbol: '2330',
          date: DeviceTime.now(),
          close: const Value(510.0),
          volume: const Value(20000000.0),
        ),
      ]);

      // 建立 VOLUME_ABOVE 警示（目標 15000 張）
      final alertId = await _createEarlierAlert(
        db,
        symbol: '2330',
        alertType: 'VOLUME_ABOVE',
        targetValue: 15000.0,
      );

      final triggered = await db.checkAlerts({'2330': 510.0}, {'2330': 2.0});

      expect(triggered.length, 1);
      expect(triggered.first.id, alertId);
    });

    test(
      'VOLUME_ABOVE doesn\'t trigger when current volume < target',
      () async {
        // 最新一天 2 萬張（2000 萬股）< 2.5 萬張。
        // 🚨 股數本身大於 25000：若誤把股數直接比張數會觸發
        await db.insertPrices([
          DailyPriceCompanion.insert(
            symbol: '2330',
            date: DeviceTime.now(),
            close: const Value(510.0),
            volume: const Value(20000000.0),
          ),
        ]);

        await _createEarlierAlert(
          db,
          symbol: '2330',
          alertType: 'VOLUME_ABOVE',
          targetValue: 25000.0, // 目標 25000 張
        );

        final triggered = await db.checkAlerts({'2330': 510.0}, {'2330': 2.0});

        expect(triggered, isEmpty);
      },
    );

    test('VOLUME_ABOVE doesn\'t trigger with insufficient data', () async {
      // 建立新股票但沒有價格資料
      await db.upsertStocks([
        StockMasterCompanion.insert(
          symbol: '2331',
          name: '測試股票',
          market: 'TWSE',
        ),
      ]);

      await _createEarlierAlert(
        db,
        symbol: '2331',
        alertType: 'VOLUME_ABOVE',
        targetValue: 10000.0,
      );

      final triggered = await db.checkAlerts({'2331': 100.0}, {'2331': 2.0});

      expect(triggered, isEmpty);
    });
  });

  test('skipTypes 的種類達標也不回傳，不認得的舊種類照樣停用', () async {
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '2330', name: '台積電', market: 'TWSE'),
    ]);
    await db.createPriceAlert(
      symbol: '2330',
      alertType: 'ABOVE',
      targetValue: 500,
    );
    final below = await db.createPriceAlert(
      symbol: '2330',
      alertType: 'BELOW',
      targetValue: 600,
    );
    final legacy = await db.createPriceAlert(
      symbol: '2330',
      alertType: 'LEGACY',
      targetValue: 1,
    );

    final triggered = await db.checkAlerts(
      {'2330': 550},
      {'2330': 1},
      skipTypes: {'ABOVE'},
    );

    expect(triggered.map((a) => a.id), [below]);
    expect((await db.getAlertById(legacy))!.isActive, isFalse);
  });

  group('52-Week Alerts', () {
    setUp(() async {
      // 插入股票主檔
      await db.upsertStocks([
        StockMasterCompanion.insert(
          symbol: '2330',
          name: '台積電',
          market: 'TWSE',
        ),
      ]);

      // 插入 52 週歷史價格（最高 580，最低 380）
      final now = DeviceTime.now();
      final prices = <DailyPriceCompanion>[];
      for (var ago = 260; ago > 0; ago--) {
        // 模擬波動：380-580 之間
        final high = 400.0 + (ago % 10) * 20.0; // 最高 580
        final low = 380.0 + (ago % 10) * 20.0; // 最低 380
        prices.add(
          DailyPriceCompanion.insert(
            symbol: '2330',
            date: now.subtract(Duration(days: ago)),
            open: const Value(500.0),
            high: Value(high),
            low: Value(low),
            close: const Value(500.0),
          ),
        );
      }
      await db.insertPrices(prices);
    });

    test('換過價位的先換算再比：一拆十之後漲停是新高，連續幾天沒成交的照原價比', () async {
      await db.upsertStocks([
        StockMasterCompanion.insert(symbol: '5904', name: '寶雅', market: 'TPEx'),
        StockMasterCompanion.insert(symbol: '6236', name: '中湛', market: 'TPEx'),
      ]);
      final now = DeviceTime.now();
      await db.insertPrices([
        for (final (symbol, daysAgo, close, change) in [
          for (var d = 240; d > 31; d--) ('5904', d, 668.0, 0.0),
          // 停牌後 720 換成平盤價 72
          ('5904', 31, 679.0, 11.0),
          ('5904', 30, 720.0, 41.0),
          ('5904', 1, 79.2, 7.2),
          for (var d = 240; d > 30; d--) ('6236', d, 13.8, 0.0),
          // 平盤價 15 是買賣報價，沒有換價位
          ('6236', 30, 13.55, -0.25),
          for (var d = 29; d > 1; d--) ('6236', d, null, null),
          ('6236', 1, 14.9, -0.1),
        ])
          DailyPriceCompanion.insert(
            symbol: symbol,
            date: now.subtract(Duration(days: daysAgo)),
            high: Value(close),
            low: Value(close),
            close: Value(close),
            priceChange: Value(change),
          ),
      ]);
      for (final symbol in ['5904', '6236']) {
        for (final type in ['WEEK_52_HIGH', 'WEEK_52_LOW']) {
          await _createEarlierAlert(
            db,
            symbol: symbol,
            alertType: type,
            targetValue: 0,
          );
        }
      }

      final triggered = await db.checkAlerts(
        {'5904': 79.2, '6236': 14.9},
        {'5904': 10, '6236': -0.7},
      );

      expect(
        {for (final a in triggered) '${a.symbol} ${a.alertType}'},
        {'5904 WEEK_52_HIGH', '6236 WEEK_52_HIGH'},
      );
    });

    test('WEEK_52_HIGH triggers when current price > 52-week high', () async {
      final alertId = await _createEarlierAlert(
        db,
        symbol: '2330',
        alertType: 'WEEK_52_HIGH',
        targetValue: 0.0, // 這個值對 WEEK_52_HIGH 不重要
      );

      // 當前價格 590 > 52 週最高 580
      final triggered = await db.checkAlerts({'2330': 590.0}, {'2330': 2.0});

      expect(triggered.length, 1);
      expect(triggered.first.id, alertId);
    });

    test(
      'WEEK_52_HIGH doesn\'t trigger when current price < 52-week high',
      () async {
        await _createEarlierAlert(
          db,
          symbol: '2330',
          alertType: 'WEEK_52_HIGH',
          targetValue: 0.0,
        );

        // 當前價格 570 < 52 週最高 580
        final triggered = await db.checkAlerts({'2330': 570.0}, {'2330': 2.0});

        expect(triggered, isEmpty);
      },
    );

    test('WEEK_52_HIGH doesn\'t trigger with insufficient data', () async {
      // 建立新股票但沒有價格資料
      await db.upsertStocks([
        StockMasterCompanion.insert(
          symbol: '2331',
          name: '測試股票',
          market: 'TWSE',
        ),
      ]);

      await _createEarlierAlert(
        db,
        symbol: '2331',
        alertType: 'WEEK_52_HIGH',
        targetValue: 0.0,
      );

      final triggered = await db.checkAlerts({'2331': 100.0}, {'2331': 2.0});

      expect(triggered, isEmpty);
    });

    test('WEEK_52_LOW triggers when current price < 52-week low', () async {
      final alertId = await _createEarlierAlert(
        db,
        symbol: '2330',
        alertType: 'WEEK_52_LOW',
        targetValue: 0.0, // 這個值對 WEEK_52_LOW 不重要
      );

      // 當前價格 375 < 52 週最低 380
      final triggered = await db.checkAlerts({'2330': 375.0}, {'2330': -2.0});

      expect(triggered.length, 1);
      expect(triggered.first.id, alertId);
    });

    test(
      'WEEK_52_LOW doesn\'t trigger when current price > 52-week low',
      () async {
        await _createEarlierAlert(
          db,
          symbol: '2330',
          alertType: 'WEEK_52_LOW',
          targetValue: 0.0,
        );

        // 當前價格 385 > 52 週最低 380
        final triggered = await db.checkAlerts({'2330': 385.0}, {'2330': -1.0});

        expect(triggered, isEmpty);
      },
    );

    test('WEEK_52_LOW doesn\'t trigger with insufficient data', () async {
      // 建立新股票但沒有價格資料
      await db.upsertStocks([
        StockMasterCompanion.insert(
          symbol: '2332',
          name: '測試股票2',
          market: 'TWSE',
        ),
      ]);

      await _createEarlierAlert(
        db,
        symbol: '2332',
        alertType: 'WEEK_52_LOW',
        targetValue: 0.0,
      );

      final triggered = await db.checkAlerts({'2332': 100.0}, {'2332': -2.0});

      expect(triggered, isEmpty);
    });
  });

  group('支撐壓力', () {
    // 平常收 102、低點 102，只有 387～383 天前低到 100；最後一列是 [last] 天前
    Future<void> insertDipped({required int last}) => db.insertPrices([
      for (var ago = 430; ago >= last; ago--)
        DailyPriceCompanion.insert(
          symbol: '2330',
          date: DateContext.normalize(
            DeviceTime.now(),
          ).subtract(Duration(days: ago)),
          high: const Value(104),
          low: Value((ago - last - 385).abs() < 3 ? 100 : 102),
          close: Value(ago == last ? 99 : 102),
        ),
    ]);

    for (final last in [1, 12]) {
      test('跌破 385 天前的支撐會響，最後一列是 $last 天前也讀得到', () async {
        await db.upsertStocks([
          StockMasterCompanion.insert(
            symbol: '2330',
            name: '台積電',
            market: 'TWSE',
          ),
        ]);
        await insertDipped(last: last);
        await _createEarlierAlert(
          db,
          symbol: '2330',
          alertType: 'BREAK_SUPPORT',
          targetValue: 0,
        );

        expect(await db.checkAlerts({'2330': 99}, {'2330': -3}), hasLength(1));
      });
    }

    for (final (last, expected) in [
      (29, {'BREAK_SUPPORT', 'WEEK_52_LOW'}),
      (31, <String>{}),
    ]) {
      test('停牌 30 天內照判；更久、前面的價格讀不滿就不判：停 $last 天', () async {
        await db.upsertStocks([
          StockMasterCompanion.insert(
            symbol: '2330',
            name: '台積電',
            market: 'TWSE',
          ),
        ]);
        await insertDipped(last: last);
        for (final type
            in expected.isEmpty ? ['BREAK_SUPPORT', 'WEEK_52_LOW'] : expected) {
          await _createEarlierAlert(
            db,
            symbol: '2330',
            alertType: type,
            targetValue: 0,
          );
        }

        final triggered = await db.checkAlerts({'2330': 99}, {'2330': -3});
        expect({for (final a in triggered) a.alertType}, expected);
      });
    }
  });

  test('RSI 看最後一列往回 40 天，多讀、少讀一天都不行', () async {
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '2330', name: '台積電', market: 'TWSE'),
    ]);
    final last = DateContext.normalize(
      DeviceTime.now(),
    ).subtract(const Duration(days: 1));
    await db.insertPrices([
      for (var back = 60; back >= 0; back--)
        DailyPriceCompanion.insert(
          symbol: '2330',
          date: last.subtract(Duration(days: back)),
          high: const Value(200),
          low: const Value(50),
          // 範圍內最早一天之後大漲，RSI 約 67；少讀約 49，多讀進前一天的大跌約 33
          close: Value(switch (back) {
            >= 40 => 200,
            == 39 => 50,
            _ => back.isEven ? 100 : 101,
          }),
        ),
    ]);
    await _createEarlierAlert(
      db,
      symbol: '2330',
      alertType: 'RSI_OVERBOUGHT',
      targetValue: 60,
    );

    expect(await db.checkAlerts({'2330': 100}, {'2330': 0}), hasLength(1));
  });

  test('連假、停牌期間沒有新成交：該響的照響，不會冒出新的', () async {
    const stocks = 20;
    const daysSinceLast = [1, 8, 15, 25];
    await db.upsertStocks([
      for (final ago in daysSinceLast)
        for (var i = 0; i < stocks; i++)
          StockMasterCompanion.insert(
            symbol: '$ago-$i',
            name: '測試',
            market: 'TWSE',
          ),
    ]);
    final today = DateContext.normalize(DeviceTime.now());
    for (final ago in daysSinceLast) {
      await db.insertPrices([
        for (var i = 0; i < stocks; i++)
          ...() {
            // 同一檔在每個天數都是同一串價格，只差最後一列離今天幾天
            final random = Random(i);
            var close = 100.0;
            return [
              for (var back = 60; back >= 0; back--)
                DailyPriceCompanion.insert(
                  symbol: '$ago-$i',
                  date: today.subtract(Duration(days: ago + back)),
                  high: Value(close + 2),
                  low: Value(close - 2),
                  close: Value(close += random.nextDouble() * 4 - 2),
                  // 前面量大、最近量小：均量少算前面幾天就會變小
                  volume: Value(back == 0 ? 5000 : (back > 4 ? 10000 : 1000)),
                ),
            ];
          }(),
      ]);
    }
    const types = {
      'KD_GOLDEN_CROSS': 0.0,
      'KD_DEATH_CROSS': 0.0,
      'RSI_OVERBOUGHT': 55.0,
      'RSI_OVERSOLD': 45.0,
      'VOLUME_SPIKE': 0.0,
    };
    final symbols = [
      for (final ago in daysSinceLast)
        for (var i = 0; i < stocks; i++) '$ago-$i',
    ];
    for (final symbol in symbols) {
      for (final MapEntry(key: type, value: target) in types.entries) {
        await _createEarlierAlert(
          db,
          symbol: symbol,
          alertType: type,
          targetValue: target,
        );
      }
    }

    final triggered = await db.checkAlerts(
      {for (final s in symbols) s: 100},
      {for (final s in symbols) s: 2},
    );
    Set<String> rang(int ago) => {
      for (final a in triggered)
        if (a.symbol.split('-') case [
          final days,
          final stock,
        ] when days == '$ago')
          '$stock ${a.alertType}',
    };
    final nextDay = rang(daysSinceLast.first);
    expect(
      {for (final r in nextDay) r.split(' ').last},
      {'KD_GOLDEN_CROSS', 'KD_DEATH_CROSS', 'RSI_OVERBOUGHT', 'RSI_OVERSOLD'},
    );
    for (final ago in daysSinceLast.skip(1)) {
      expect(rang(ago), nextDay, reason: '最後一列是 $ago 天前');
    }
  });
}
