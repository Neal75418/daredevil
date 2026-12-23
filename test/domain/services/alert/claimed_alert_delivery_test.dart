import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/rule_params_alert.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/alert/claimed_alert_delivery.dart';

class _WriteFails extends AppDatabase {
  _WriteFails() : super.forTesting();

  bool failConsume = false;
  bool failRelease = false;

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
