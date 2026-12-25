import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/app_database_flutter.dart';
import 'package:daredevil/data/database/database_exit_shutdown.dart';

/// 用 App 真正的連線設定（`openDriftFlutterConnection`：資料庫在另一個 isolate）
/// 驗結束前的關閉。「關好」看得到的證據是 WAL 檔不見了：最後一條連線關閉時
/// SQLite 才會把它併回主檔並刪除。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('dd_exit_db');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => tmp.path);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    tmp.deleteSync(recursive: true);
  });

  String dbPath() => '${tmp.path}/afterclose.sqlite';
  bool walExists() => File('${dbPath()}-wal').existsSync();

  StockMasterCompanion stock(String symbol) =>
      StockMasterCompanion.insert(symbol: symbol, name: '測試', market: 'TWSE');

  /// 在資料庫 isolate 裡佔住 [steps] 步的查詢（不碰資料表）；回傳有沒有跑完
  Future<bool> busyQuery(AppDatabase db, int steps) => db
      .customSelect(
        'WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c '
        'WHERE x < $steps) SELECT count(*) AS n FROM c',
      )
      .get()
      .then((_) => true, onError: (_) => false);

  Future<List<String>> symbolsOnDisk() async {
    final db = AppDatabase.forToolFile(dbPath());
    final rows = await db.select(db.stockMaster).get();
    await db.close();
    return [for (final r in rows) r.symbol];
  }

  test('🚨 查詢還在跑時結束 → 等資料庫真的關好才回來，已寫入的都在', () async {
    final db = AppDatabase(openDriftFlutterConnection());
    await db.upsertStocks([stock('2330')]);
    expect(walExists(), isTrue, reason: '前提：寫入還留在 WAL');

    final running = busyQuery(db, 1000000);
    await shutDownDatabaseForExit(db);

    expect(walExists(), isFalse, reason: '回來時背景 isolate 還沒關好');
    await running;
    expect(await symbolsOnDisk(), ['2330']);
  });

  test('🚨 結束時還排著好幾秒的查詢 → 等整排跑完、真的關好才回來', () async {
    final db = AppDatabase(openDriftFlutterConnection());
    await db.upsertStocks([stock('2330')]);

    // 剛開 App 時一次排進一百多個查詢，關閉要等排在前面的全部跑完；
    // 照這台機器的速度排滿約 3 秒
    const steps = 1000000;
    final one = Stopwatch()..start();
    await busyQuery(db, steps);
    final count = (3000 / one.elapsedMilliseconds).ceil();
    final running = [for (var i = 0; i < count; i++) busyQuery(db, steps)];
    await shutDownDatabaseForExit(db);

    expect(walExists(), isFalse, reason: '回來時背景 isolate 還沒關好');
    expect(await Future.wait(running), everyElement(isTrue));
    expect(await symbolsOnDisk(), ['2330']);
  });

  test('交易做到一半時結束 → 照樣關好，那筆交易不留下半套', () async {
    final db = AppDatabase(openDriftFlutterConnection());
    await db.upsertStocks([stock('2330')]);

    final wrote = Completer<void>();
    final hold = Completer<void>();
    final transaction = db
        .transaction<void>(() async {
          await db.into(db.stockMaster).insert(stock('2317'));
          wrote.complete();
          await hold.future;
        })
        .then((_) {}, onError: (_) {});
    await wrote.future;

    await shutDownDatabaseForExit(db);

    expect(walExists(), isFalse);
    hold.complete();
    await transaction;
    expect(await symbolsOnDisk(), ['2330']);
  });

  test('🚨 資料庫一直忙 → 到時限就回來，不擋著 App 結束', () async {
    final db = AppDatabase(openDriftFlutterConnection());
    await db.upsertStocks([stock('2330')]);

    var finished = false;
    final running = busyQuery(db, 3000000).then((_) => finished = true);
    await shutDownDatabaseForExit(
      db,
      timeout: const Duration(milliseconds: 50),
    );

    expect(finished, isFalse, reason: '查詢還沒跑完就該回來');
    await running;
    // 時限到了之後，資料庫還會在背景關完；等它關完再刪暫存目錄
    for (var i = 0; i < 100 && walExists(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(walExists(), isFalse);
  });

  test('關閉途中出錯 → 不拋錯，App 照樣能結束', () async {
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        connectionData: Future<Object?>(() => throw StateError('連線壞了')),
      ),
    );
    addTearDown(db.close);

    await expectLater(shutDownDatabaseForExit(db), completes);
  });
}
