import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/app/headless_update_runner.dart';
import 'package:daredevil/core/constants/calibrated_scores/calibrated_scores_registry.dart';
import 'package:daredevil/core/constants/rule_params_alert.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/update_service.dart';

import '../../tool/daily_update.dart';

class _MockUpdateService extends Mock implements UpdateService {}

class _FixedClock implements AppClock {
  const _FixedClock(this.fixed);
  final DateTime fixed;
  @override
  DateTime now() => fixed;
}

/// 排程的一次執行：更新跑完接著檢查收盤後的提醒，兩邊的問題都要反映在結束碼。
void main() {
  final tradingDay = DateTime(2026, 8, 28, 15, 30);
  final sunday = DateTime(2026, 8, 30, 15, 30);
  // 提醒讀最近的價格，從真的今天往回算，跟上面判交易日的時鐘無關
  final today = DateContext.normalize(DeviceTime.now());

  late AppDatabase db;
  late List<String> sent;

  setUp(() async {
    db = AppDatabase.forTesting();
    sent = [];
    CalibratedScoresRegistry.instance.resetForTesting();
    CalibratedScoresRegistry.instance.bindForTesting();
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '2330', name: '台積電', market: 'TWSE'),
    ]);
    await db.insertPrices([
      DailyPriceCompanion.insert(
        symbol: '2330',
        date: today,
        close: const Value(106),
        volume: const Value(20000000),
      ),
    ]);
    final id = await db.createPriceAlert(
      symbol: '2330',
      alertType: AlertParams.typeVolumeAbove,
      targetValue: 15000,
    );
    await db.updatePriceAlert(
      id,
      PriceAlertCompanion(
        createdAt: Value(today.subtract(const Duration(days: 30))),
      ),
    );
  });

  tearDown(() => CalibratedScoresRegistry.instance.resetForTesting());

  Future<int> run({
    DateTime? at,
    List<String> errors = const [],
    bool canNotify = true,
  }) {
    final service = _MockUpdateService();
    when(() => service.runDailyUpdate()).thenAnswer(
      (_) async => UpdateResult(date: today)
        ..success = true
        ..errors = [...errors]
        ..currentPrices = {'2330': 106}
        ..priceChanges = {'2330': 6},
    );
    return runOnce(
      database: db,
      update: (afterUpdate) => runHeadlessUpdate(
        database: db,
        clock: _FixedClock(at ?? tradingDay),
        afterUpdate: afterUpdate,
        buildService:
            ({
              required database,
              required twseClient,
              required tpexClient,
              required tdccClient,
              required rssParser,
              required clock,
            }) => service,
      ),
      readMuted: () async => (types: const <String>{}, readable: true),
      canNotify: () async => canNotify,
      notify: ({required title, required body}) async {
        sent.add(title);
        return true;
      },
    );
  }

  test('🚨 更新跑完 → 達標的發通知，結束碼 0', () async {
    expect(await run(), 0);
    expect(sent, ['2330 台積電 成交量警報']);
  });

  test('更新沒問題、通知送不出去 → 結束碼 1', () async {
    expect(await run(canNotify: false), 1);
    expect(sent, isEmpty);
  });

  test('更新有問題、提醒沒問題 → 提醒照送，結束碼 1', () async {
    expect(await run(errors: ['上櫃當日價格為零筆']), 1);
    expect(sent, hasLength(1));
  });

  test('非交易日 → 不檢查，結束碼 0', () async {
    expect(await run(at: sunday, canNotify: false), 0);
    expect(sent, isEmpty);
  });
}
