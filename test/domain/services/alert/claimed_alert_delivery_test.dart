import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/rule_params_alert.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/alert/claimed_alert_delivery.dart';

class _WriteFails extends AppDatabase {
  _WriteFails() : super.forTesting();

  bool failConsume = false;
  bool failRelease = false;

  /// 第幾次認領開始失敗（從 1 算）
  int failClaimFrom = 99;
  var claims = 0;

  @override
  Future<bool> claimAlertTrigger(int id, {DateTime? now}) =>
      ++claims >= failClaimFrom
      ? Future.error(StateError('database is locked'))
      : super.claimAlertTrigger(id, now: now);

  @override
  Future<bool> consumeAlertClaim(int id, {required DateTime stamp}) =>
      failConsume
      ? Future.error(StateError('database is locked'))
      : super.consumeAlertClaim(id, stamp: stamp);

  @override
  Future<bool> releaseAlertClaim(int id, {required DateTime stamp}) =>
      failRelease
      ? Future.error(StateError('database is locked'))
      : super.releaseAlertClaim(id, stamp: stamp);
}

void main() {
  final stamp = DateTime(2026, 10, 21, 10, 5);

  late _WriteFails db;
  late PriceAlertEntry alert;

  setUp(() async {
    db = _WriteFails();
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '1101', name: '測試', market: 'TWSE'),
    ]);
    final id = await db.createPriceAlert(
      symbol: '1101',
      alertType: AlertParams.typeBelow,
      targetValue: 100,
    );
    alert = (await db.getAlertById(id))!;
    expect(await db.claimAlertTrigger(id, now: stamp), isTrue);
  });

  tearDown(() => db.close());

  Future<({bool sent, bool recorded})> deliver(
    Future<bool> Function() notify,
  ) => deliverClaimedAlert(
    database: db,
    alert: alert,
    claimStamp: stamp,
    notify: notify,
  );

  Future<PriceAlertEntry> stored() async => (await db.getAlertById(alert.id))!;

  test('通知出去 → 用掉', () async {
    expect(await deliver(() async => true), (sent: true, recorded: true));

    expect((await stored()).isActive, isFalse);
    expect((await stored()).triggeredAt, stamp);
  });

  test('通知沒被接受 → 放回去', () async {
    expect(await deliver(() async => false), (sent: false, recorded: true));

    expect((await stored()).isActive, isTrue);
    expect((await stored()).triggeredAt, isNull);
  });

  test('🚨 通知時拋例外 → 一樣放回去，不往外拋', () async {
    expect(await deliver(() async => throw const OSError('osascript')), (
      sent: false,
      recorded: true,
    ));

    expect((await stored()).isActive, isTrue);
    expect((await stored()).triggeredAt, isNull);
  });

  test('🚨 通知出去但寫不進資料庫 → 算通知過、不放回去，回報沒寫進去', () async {
    db.failConsume = true;

    expect(await deliver(() async => true), (sent: true, recorded: false));

    expect((await stored()).triggeredAt, stamp, reason: '放回去下一輪就會再響');
  });

  test('沒通知出去也放不回去 → 不往外拋，回報沒寫進去', () async {
    db.failRelease = true;

    expect(await deliver(() async => false), (sent: false, recorded: false));
  });

  group('claimAlerts', () {
    final later = stamp.add(const Duration(minutes: 1));

    Future<List<PriceAlertEntry>> threeAlerts() async => [
      for (var i = 0; i < 3; i++)
        (await db.getAlertById(
          await db.createPriceAlert(
            symbol: '1101',
            alertType: AlertParams.typeRsiOversold,
            targetValue: 30,
          ),
        ))!,
    ];

    test('🚨 別人已經認領的不回傳，其餘的帶著這次的時間', () async {
      final free = await threeAlerts();

      final result = await claimAlerts(db, [
        free[0],
        alert,
        free[1],
      ], now: later);

      expect(result.claimed.map((c) => c.alert.id), [free[0].id, free[1].id]);
      expect(result.claimed.map((c) => c.claimStamp).toSet(), {later});
      expect(result.interrupted, isFalse);
      expect((await stored()).triggeredAt, stamp, reason: '別人的認領不能蓋掉');
    });

    test('🚨 中途寫不進去 → 前面認領到的照樣回傳，後面的不再試', () async {
      final alerts = await threeAlerts();
      db
        ..claims = 0
        ..failClaimFrom = 2;

      final result = await claimAlerts(db, alerts, now: later);

      expect(result.claimed.map((c) => c.alert.id), [alerts.first.id]);
      expect(result.interrupted, isTrue);
      expect(db.claims, 2, reason: '資料庫鎖住時每一筆都要等到逾時');
    });

    test('一筆都沒認領到就失敗 → 往外拋', () async {
      final alerts = await threeAlerts();
      db
        ..claims = 0
        ..failClaimFrom = 1;

      await expectLater(claimAlerts(db, alerts, now: later), throwsStateError);
    });
  });

  test('🚨 認領的結案只經過 deliverClaimedAlert', () {
    // 三個發通知的地方原本各寫一份，漏了同一個情況
    final settles = RegExp(r'\.(consume|release)AlertClaim\(');
    final files = [
      for (final root in ['lib', 'tool', 'bin'])
        for (final f in Directory(root).listSync(recursive: true))
          if (f is File && f.path.endsWith('.dart'))
            if (settles.hasMatch(f.readAsStringSync())) f.path,
    ];

    expect(files, ['lib/domain/services/alert/claimed_alert_delivery.dart']);
  });
}
