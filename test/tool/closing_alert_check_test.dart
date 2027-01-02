import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/rule_params_alert.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/update_service.dart';

import '../../tool/closing_alert_check.dart';

class _FlakyDb extends AppDatabase {
  _FlakyDb() : super.forTesting();

  bool failRead = false;
  bool failConsume = false;

  /// 第幾次認領開始失敗（從 1 算）
  int failClaimFrom = 99;
  var _claims = 0;

  @override
  Future<List<PriceAlertEntry>> getActiveAlerts() => failRead
      ? Future.error(StateError('database is locked'))
      : super.getActiveAlerts();

  @override
  Future<bool> claimAlertTrigger(int id, {DateTime? now}) =>
      ++_claims >= failClaimFrom
      ? Future.error(StateError('database is locked'))
      : super.claimAlertTrigger(id, now: now);

  @override
  Future<bool> consumeAlertClaim(int id, {required DateTime stamp}) =>
      failConsume
      ? Future.error(StateError('database is locked'))
      : super.consumeAlertClaim(id, stamp: stamp);
}

/// 每日更新跑完後的那一輪：判收盤後才檢查的提醒、發通知、回報結果。
void main() {
  final today = DateContext.normalize(DeviceTime.now());

  late _FlakyDb db;
  late List<(String, String)> sent;
  late int asked;

  setUp(() async {
    db = _FlakyDb();
    sent = [];
    asked = 0;
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '2330', name: '台積電', market: 'TWSE'),
      StockMasterCompanion.insert(symbol: '2317', name: '鴻海', market: 'TWSE'),
    ]);
    await db.insertPrices([
      for (final symbol in ['2330', '2317'])
        for (var i = 0; i < 2; i++)
          DailyPriceCompanion.insert(
            symbol: symbol,
            date: today.subtract(Duration(days: i)),
            close: const Value(106),
            volume: const Value(20000000),
          ),
    ]);
  });

  tearDown(() => db.close());

  /// 資料之前就設好的提醒。
  Future<int> alert(
    String type,
    double target, {
    String symbol = '2330',
  }) async {
    final id = await db.createPriceAlert(
      symbol: symbol,
      alertType: type,
      targetValue: target,
    );
    await db.updatePriceAlert(
      id,
      PriceAlertCompanion(
        createdAt: Value(today.subtract(const Duration(days: 30))),
      ),
    );
    return id;
  }

  Future<ClosingAlertRound> round({
    bool updated = true,
    Map<String, double> prices = const {'2330': 106, '2317': 106},
    Set<String> muted = const {},
    bool settingsReadable = true,
    bool canNotify = true,
    Future<bool> Function(String title)? notify,
    Duration limit = const Duration(minutes: 1),
  }) => checkClosingAlerts(
    database: db,
    limit: limit,
    result: UpdateResult(date: today)
      ..success = updated
      ..currentPrices = prices
      ..priceChanges = {for (final symbol in prices.keys) symbol: 6.0},
    readMuted: () async => (types: muted, readable: settingsReadable),
    canNotify: () async {
      asked++;
      return canNotify;
    },
    notify: ({required title, required body}) async {
      sent.add((title, body));
      return notify == null || await notify(title);
    },
  );

  Future<PriceAlertEntry> stored(int id) async => (await db.getAlertById(id))!;

  test('🚨 達標 → 通知、用掉，下一輪不再響；沒達標的留著', () async {
    final hit = await alert(AlertParams.typeChangePct, 5);
    final miss = await alert(AlertParams.typeChangePct, 9, symbol: '2317');

    expect(await round(), (
      ok: true,
      line: 'ok(檢查 2 筆,達標 1 筆,osascript 接受 1 筆(未確認送達))',
    ));
    expect(sent, [('2330 台積電 漲跌幅達標', '漲跌幅已達 5.0%，目前價格 106.00 元')]);
    expect((await stored(hit)).isActive, isFalse);
    expect((await stored(miss)).isActive, isTrue);
    expect((await stored(miss)).triggeredAt, isNull);

    expect(await round(), (ok: true, line: 'ok(檢查 1 筆,沒有達標的)'));
    expect(sent, hasLength(1));
  });

  test('🚨 到價的兩種留給盤中排程：達標也不通知、不認領', () async {
    final above = await alert(AlertParams.typeAbove, 100);
    await alert(AlertParams.typeChangePct, 5);

    expect((await round()).line, startsWith('ok(檢查 1 筆,達標 1 筆,'));
    expect(sent.single.$1, contains('漲跌幅'));
    expect((await stored(above)).triggeredAt, isNull);
  });

  test('只有到價的 → 不問通知管道，一行 ok', () async {
    await alert(AlertParams.typeBelow, 200);

    expect(await round(canNotify: false), (ok: true, line: 'ok(沒有要檢查的)'));
    expect(asked, 0);
  });

  test('設定裡關掉的種類不通知，提醒留著；其他的照常', () async {
    final muted = await alert(AlertParams.typeVolumeAbove, 1);
    await alert(AlertParams.typeChangePct, 5);

    expect(
      (await round(muted: {AlertParams.typeVolumeAbove})).line,
      startsWith('ok(檢查 1 筆,達標 1 筆'),
    );
    expect(sent.single.$1, contains('漲跌幅'));
    expect((await stored(muted)).isActive, isTrue);

    expect(await round(muted: {AlertParams.typeVolumeAbove}), (
      ok: true,
      line: 'ok(1 筆的通知都在設定裡關掉了)',
    ));
  });

  test('讀不到設定 → 照樣通知，這輪算失敗', () async {
    await alert(AlertParams.typeChangePct, 5);

    final result = await round(settingsReadable: false);

    expect(sent, hasLength(1));
    expect(result.ok, isFalse);
    expect(result.line, contains('讀不到 App 的通知設定'));
  });

  test('🚨 通知管道不可用 → 不判也不認領，這輪算失敗', () async {
    final id = await alert(AlertParams.typeChangePct, 5);

    expect(await round(canNotify: false), (
      ok: false,
      line: 'FAIL(通知管道不可用,1 筆沒檢查)',
    ));
    expect(sent, isEmpty);
    expect((await stored(id)).triggeredAt, isNull);
  });

  test('更新沒跑完 → 沒檢查，這輪算失敗', () async {
    await alert(AlertParams.typeChangePct, 5);

    expect(await round(updated: false), (
      ok: false,
      line: 'FAIL(更新沒跑完,1 筆沒檢查)',
    ));
    expect(sent, isEmpty);
  });

  test('沒有價格的不算檢查過，也不算失敗（當天沒成交的本來就沒有）', () async {
    await alert(AlertParams.typeChangePct, 9);
    await alert(AlertParams.typeChangePct, 5, symbol: '2317');

    expect(await round(prices: const {'2330': 106}), (
      ok: true,
      line: 'ok(檢查 1 筆,沒有達標的,1 筆沒有價格、沒檢查)',
    ));
    expect(await round(prices: const {}), (
      ok: true,
      line: 'SKIP(檢查 0 筆,沒有達標的,2 筆沒有價格、沒檢查)',
    ));
  });

  test('🚨 不認得的種類（排程還沒重編）→ 提醒留著，這輪算失敗', () async {
    final newer = await alert('NEWER_TYPE', 5, symbol: '2317');
    await alert(AlertParams.typeChangePct, 5);

    expect(await round(prices: const {'2330': 106}), (
      ok: false,
      line:
          'PARTIAL(檢查 1 筆,達標 1 筆,osascript 接受 1 筆(未確認送達)'
          ',1 筆是這版程式不認得的種類、沒檢查)',
    ));
    expect((await stored(newer)).isActive, isTrue);

    // 別人正在通知的不列入筆數，也不能停用
    await db.claimAlertTrigger(newer);
    await alert(AlertParams.typeChangePct, 9);
    expect((await round()).line, 'ok(檢查 1 筆,沒有達標的)');
    expect((await stored(newer)).isActive, isTrue);
  });

  test('🚨 整輪卡住 → 時限到就放棄，這輪算失敗；提醒沒有用掉', () async {
    final id = await alert(AlertParams.typeChangePct, 5);

    final result = await round(
      notify: (_) => Completer<bool>().future,
      limit: const Duration(milliseconds: 300),
    );

    expect(result.ok, isFalse);
    expect(result.line, startsWith('FAIL(檢查失敗: TimeoutException'));
    expect(sent, hasLength(1));
    expect((await stored(id)).isActive, isTrue);
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('🚨 通知沒被接受 → 放回去、其他的照送，這輪算失敗，下一輪再送', () async {
    final failed = await alert(AlertParams.typeChangePct, 5);
    await alert(AlertParams.typeChangePct, 5, symbol: '2317');

    final result = await round(
      notify: (title) async => !title.startsWith('2330'),
    );

    expect(sent, hasLength(2));
    expect(result, (
      ok: false,
      line: 'PARTIAL(檢查 2 筆,達標 2 筆,osascript 接受 1 筆(未確認送達))',
    ));
    expect((await stored(failed)).isActive, isTrue);

    expect((await round()).ok, isTrue);
    expect(sent.last.$1, startsWith('2330'));
  });

  test('通知出去但寫不進資料庫 → 這輪算失敗，寫出筆數', () async {
    await alert(AlertParams.typeChangePct, 5);
    db.failConsume = true;

    final result = await round();

    expect(result.ok, isFalse);
    expect(result.line, contains('1 筆的結果沒寫進資料庫'));
  });

  test('認領到一半失敗 → 認領到的照樣通知，這輪算失敗', () async {
    await alert(AlertParams.typeChangePct, 5);
    await alert(AlertParams.typeChangePct, 5, symbol: '2317');
    db.failClaimFrom = 2;

    final result = await round();

    expect(sent, hasLength(1));
    expect(result.ok, isFalse);
    expect(result.line, contains('其餘達標的認領失敗'));
  });

  test('🚨 別人正在通知的不重複通知', () async {
    final id = await alert(AlertParams.typeChangePct, 5);
    await alert(AlertParams.typeChangePct, 9, symbol: '2317');
    await db.claimAlertTrigger(id);

    expect(await round(), (ok: true, line: 'ok(檢查 1 筆,沒有達標的)'));
    expect(sent, isEmpty);
  });

  test('整輪出錯 → 不往外拋，這輪算失敗', () async {
    db.failRead = true;

    final result = await round();

    expect(result.ok, isFalse);
    expect(result.line, startsWith('FAIL(檢查失敗'));
  });
}
