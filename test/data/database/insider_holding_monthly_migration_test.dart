// 董監持股改成每個資料月一筆的遷移（AppDatabase.ensureInsiderHoldingMonthly）
//
// 遷移在 beforeOpen 裡就地重建表，整段包在手動開的 BEGIN IMMEDIATE
// transaction。DB 用暫存檔：beforeOpen 的情境（失敗後重開、另一個連線先遷移）
// 要關掉再開，in-memory 關掉就沒了。
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

import 'package:daredevil/data/database/app_database.dart';

/// 舊表的一列：`date` 直接給文字（跟 Drift 存的格式一樣）
typedef _LegacyRow = ({
  String symbol,
  String date,
  double? insiderRatio,
  double? pledgeRatio,
  double? sharesIssued,
});

_LegacyRow _row(
  String date, {
  String symbol = '2330',
  double? insiderRatio = 10.0,
  double? pledgeRatio = 1.0,
  double? sharesIssued = 1000000,
}) => (
  symbol: symbol,
  date: date,
  insiderRatio: insiderRatio,
  pledgeRatio: pledgeRatio,
  sharesIssued: sharesIssued,
);

/// Linux 上的 flutter_tester 開著 Dart VM 的 profiler，SIGPROF 約每 1ms 打斷
/// SQLite busy handler 的 usleep；busy handler 照預定的睡眠時間累計，所以
/// busy_timeout 5 秒實際約 80ms 就放棄（`dart --profiler` 量到一樣的結果，
/// 不開 profiler 時正常等）。正式環境的 GUI 與 CLI 都在 macOS，那裡的
/// profiler 不用訊號，等鎖的測試只在 macOS 跑。
final _skipLockWaitOnLinux = Platform.isLinux
    ? 'Linux 的 flutter_tester 裡 busy_timeout 實際只等約 80ms（VM profiler '
          '的 SIGPROF 打斷 SQLite busy handler 的 usleep）'
    : null;

/// 握鎖 isolate：拿到寫鎖、回 ack、握 300ms 後 commit、回 committed
void _holdWriteLock((SendPort, String) args) {
  final (reply, path) = args;
  final conn = raw.sqlite3.open(path);
  conn.execute('BEGIN IMMEDIATE');
  conn.execute('CREATE TABLE probe(x)');
  reply.send('ack');
  sleep(const Duration(milliseconds: 300));
  conn.execute('COMMIT');
  conn.close();
  reply.send('committed');
}

void main() {
  late Directory tempDir;
  late File dbFile;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('insider_monthly_test');
    dbFile = File('${tempDir.path}/insider.sqlite');
  });

  tearDown(() {
    AppDatabase.debugInsiderHoldingMigrationHook = null;
    tempDir.deleteSync(recursive: true);
  });

  /// 建一個「遷移前」的 DB：其他表照現在的 schema，`insider_holding` 換回
  /// 主鍵 `{symbol, date}` 的舊表並寫入 [rows]
  Future<void> buildLegacyDb(List<_LegacyRow> rows) async {
    final db = AppDatabase(NativeDatabase(dbFile));
    await db.customSelect('SELECT 1').get();
    for (final symbol in const ['2330', '2331']) {
      await db.customStatement(
        "INSERT INTO stock_master (symbol, name, market) VALUES (?, ?, 'TWSE')",
        [symbol, 'S$symbol'],
      );
    }
    await db.customStatement('DROP TABLE insider_holding');
    await db.customStatement(
      'CREATE TABLE "insider_holding" ("symbol" TEXT NOT NULL REFERENCES '
      'stock_master (symbol) ON DELETE CASCADE, "date" TEXT NOT NULL, '
      '"insider_ratio" REAL NULL, "pledge_ratio" REAL NULL, '
      '"shares_change" REAL NULL, "shares_issued" REAL NULL, '
      'PRIMARY KEY ("symbol", "date"))',
    );
    await db.customStatement(
      'CREATE INDEX idx_insider_holding_date ON insider_holding (date)',
    );
    for (final r in rows) {
      await db.customStatement(
        'INSERT INTO insider_holding (symbol, date, insider_ratio, '
        'pledge_ratio, shares_issued) VALUES (?, ?, ?, ?, ?)',
        [r.symbol, r.date, r.insiderRatio, r.pledgeRatio, r.sharesIssued],
      );
    }
    await db.close();
  }

  /// 開 DB（跑 beforeOpen，也就是遷移）、讀出全部列後關掉
  Future<List<Map<String, Object?>>> openAndRead() async {
    final db = AppDatabase(NativeDatabase(dbFile));
    try {
      final rows = await db
          .customSelect(
            'SELECT symbol, data_year, data_month, date, insider_ratio, '
            'pledge_ratio, shares_change, shares_issued FROM insider_holding '
            'ORDER BY symbol, data_year, data_month',
          )
          .get();
      return [for (final r in rows) r.data];
    } finally {
      await db.close();
    }
  }

  /// 不經 AppDatabase（不跑 beforeOpen）直接看檔案裡的狀態
  ({Set<String> pk, int rows, bool hasTempTable}) inspectRaw() {
    final conn = raw.sqlite3.open(dbFile.path);
    try {
      final pk = conn
          .select("PRAGMA table_info('insider_holding')")
          .where((r) => (r['pk'] as int) > 0)
          .map((r) => r['name'] as String)
          .toSet();
      final rows =
          conn.select('SELECT COUNT(*) AS n FROM insider_holding').first['n']
              as int;
      final hasTempTable = conn
          .select(
            "SELECT name FROM sqlite_master WHERE name = 'insider_holding_new'",
          )
          .isNotEmpty;
      return (pk: pk, rows: rows, hasTempTable: hasTempTable);
    } finally {
      conn.close();
    }
  }

  List<InsiderHoldingMigrationStage> recordStages() {
    final stages = <InsiderHoldingMigrationStage>[];
    AppDatabase.debugInsiderHoldingMigrationHook = (stage) async {
      stages.add(stage);
    };
    return stages;
  }

  test('同一資料月兩次出表 → 留出表日期較晚那筆、資料月份＝出表月份減一', () async {
    await buildLegacyDb([
      _row('2026-10-15T00:00:00.000 +08:00', sharesIssued: 1000000),
      _row('2026-10-20T00:00:00.000 +08:00', sharesIssued: 1010000),
    ]);

    final rows = await openAndRead();

    expect(rows, hasLength(1));
    expect(rows.single['data_year'], 2026);
    expect(rows.single['data_month'], 9);
    expect(rows.single['date'], '2026-10-20T00:00:00.000 +08:00');
    expect(rows.single['shares_issued'], 1010000);
  });

  test('增減＝這月合計股數−上月合計股數；第一個月是空值', () async {
    await buildLegacyDb([
      _row('2026-07-15T00:00:00.000 +08:00', insiderRatio: 10.0),
      _row('2026-08-17T00:00:00.000 +08:00', insiderRatio: 9.8),
      _row(
        '2026-09-15T00:00:00.000 +08:00',
        insiderRatio: 9.8,
        sharesIssued: 1020000,
      ),
    ]);

    final rows = await openAndRead();

    expect([for (final r in rows) r['data_month']], [6, 7, 8]);
    // 100,000 → 98,000 → 99,960
    expect([for (final r in rows) r['shares_change']], [null, -2000, 1960]);
  });

  test('中間缺一個月 → 空值', () async {
    await buildLegacyDb([
      _row('2026-07-15T00:00:00.000 +08:00'),
      _row('2026-09-15T00:00:00.000 +08:00', insiderRatio: 9.0),
    ]);

    final rows = await openAndRead();

    expect([for (final r in rows) r['data_month']], [6, 8]);
    expect([for (final r in rows) r['shares_change']], [null, null]);
  });

  test('1 月資料跟前一年 12 月比', () async {
    await buildLegacyDb([
      _row('2026-01-15T00:00:00.000 +08:00', insiderRatio: 10.0),
      _row('2026-02-16T00:00:00.000 +08:00', insiderRatio: 10.5),
    ]);

    final rows = await openAndRead();

    expect(rows[0]['data_year'], 2025);
    expect(rows[0]['data_month'], 12);
    expect(rows[1]['data_year'], 2026);
    expect(rows[1]['data_month'], 1);
    expect(rows[1]['shares_change'], 5000);
  });

  test('任一月合計股數 ≤ 0 或比例、發行股數空值 → 空值', () async {
    await buildLegacyDb([
      // 2330：6 月合計 0 → 7 月空值；8 月跟 7 月照算
      _row('2026-07-15T00:00:00.000 +08:00', insiderRatio: 0),
      _row('2026-08-17T00:00:00.000 +08:00', insiderRatio: 10.0),
      _row('2026-09-15T00:00:00.000 +08:00', insiderRatio: 11.0),
      // 2331：7 月發行股數空值 → 7 月空值；8 月的上月合計算不出來 → 空值
      _row('2026-07-15T00:00:00.000 +08:00', symbol: '2331'),
      _row(
        '2026-08-17T00:00:00.000 +08:00',
        symbol: '2331',
        sharesIssued: null,
      ),
      _row('2026-09-15T00:00:00.000 +08:00', symbol: '2331'),
    ]);

    final rows = await openAndRead();

    expect(
      [for (final r in rows) (r['symbol'], r['shares_change'])],
      [
        ('2330', null),
        ('2330', null),
        ('2330', 10000),
        ('2331', null),
        ('2331', null),
        ('2331', null),
      ],
    );
  });

  test('date 的時區寫法不影響月份', () async {
    // 7/1 +08:00 在 UTC 是 6/30：用 strftime 取月份會差一個月
    const dates = [
      '2026-07-01T00:00:00.000 +08:00',
      '2026-08-17T00:00:00.000 +00:00',
      '2026-09-01T00:00:00.000Z',
    ];
    await buildLegacyDb([for (final d in dates) _row(d)]);

    final rows = await openAndRead();

    expect([for (final r in rows) r['data_month']], [6, 7, 8]);
    expect([for (final r in rows) r['date']], dates);
  });

  test('遷移後的表結構跟全新安裝一樣', () async {
    await buildLegacyDb([_row('2026-10-20T00:00:00.000 +08:00')]);

    Future<Map<String, Object>> schemaOf(AppDatabase db) async {
      Future<List<Map<String, Object?>>> q(String sql) async => [
        for (final r in await db.customSelect(sql).get()) r.data,
      ];
      final indexes = [
        for (final r in await q("PRAGMA index_list('insider_holding')"))
          {...r}..remove('seq'),
      ]..sort((a, b) => (a['name'] as String).compareTo(b['name'] as String));
      return {
        'columns': await q("PRAGMA table_info('insider_holding')"),
        'foreignKeys': await q("PRAGMA foreign_key_list('insider_holding')"),
        'indexes': indexes,
        'indexColumns': [
          for (final i in indexes) await q("PRAGMA index_info('${i['name']}')"),
        ],
      };
    }

    final migrated = AppDatabase(NativeDatabase(dbFile));
    final fresh = AppDatabase.forTesting();
    try {
      final migratedSchema = await schemaOf(migrated);
      final freshSchema = await schemaOf(fresh);
      expect(migratedSchema, freshSchema);
      expect(freshSchema['indexes'], isNotEmpty);
    } finally {
      await migrated.close();
      await fresh.close();
    }
  });

  test('舊表是空的 → 換成新表、0 列', () async {
    await buildLegacyDb([]);

    final rows = await openAndRead();

    expect(rows, isEmpty);
    expect(inspectRaw().pk, {'symbol', 'data_year', 'data_month'});
  });

  test('主鍵已含 data_month → 不動', () async {
    final db = AppDatabase.forTesting();
    addTearDown(db.close);
    await db
        .into(db.stockMaster)
        .insert(
          StockMasterCompanion.insert(
            symbol: '2330',
            name: 'S2330',
            market: 'TWSE',
          ),
        );
    await db
        .into(db.insiderHolding)
        .insert(
          InsiderHoldingCompanion.insert(
            symbol: '2330',
            dataYear: 2026,
            dataMonth: 9,
            date: DateTime(2026, 10, 20),
            insiderRatio: const Value(10.0),
            sharesChange: const Value(-1000),
          ),
        );
    final stages = recordStages();

    await db.ensureInsiderHoldingMonthly();

    expect(stages, isEmpty);
    final rows = await db.select(db.insiderHolding).get();
    expect(rows, hasLength(1));
    expect(rows.single.dataMonth, 9);
    expect(rows.single.sharesChange, -1000);
  });

  test('刪舊表之後失敗 → 整段 rollback', () async {
    await buildLegacyDb([
      _row('2026-10-15T00:00:00.000 +08:00'),
      _row('2026-10-20T00:00:00.000 +08:00', sharesIssued: 1010000),
    ]);

    AppDatabase.debugInsiderHoldingMigrationHook = (stage) async {
      if (stage == InsiderHoldingMigrationStage.afterOldTableDropped) {
        throw StateError('boom');
      }
    };
    final failing = AppDatabase(NativeDatabase(dbFile));
    await expectLater(
      failing.customSelect('SELECT 1').get(),
      throwsA(anything),
    );
    // Drift 在 beforeOpen 失敗後不關連線：遷移沒送 ROLLBACK 的話，這個連線
    // 會一直握著寫鎖，別的連線（launchd CLI）拿不到。關掉之前先試一次。
    final other = raw.sqlite3.open(dbFile.path);
    try {
      other.execute('PRAGMA busy_timeout = 200');
      other.execute('BEGIN IMMEDIATE');
      other.execute('ROLLBACK');
    } finally {
      other.close();
    }
    await failing.close();

    final state = inspectRaw();
    expect(state.pk, {'symbol', 'date'});
    expect(state.rows, 2);
    expect(state.hasTempTable, isFalse);

    AppDatabase.debugInsiderHoldingMigrationHook = null;
    final rows = await openAndRead();
    expect(rows, hasLength(1));
    expect(inspectRaw().pk, {'symbol', 'data_year', 'data_month'});
  });

  test('另一個連線先遷移完 → transaction 內再查一次、不重做', () async {
    final legacy = [
      _row('2026-09-15T00:00:00.000 +08:00', insiderRatio: 10.0),
      _row('2026-10-15T00:00:00.000 +08:00', insiderRatio: 9.0),
      _row('2026-10-20T00:00:00.000 +08:00', insiderRatio: 9.5),
    ];
    // 對照組：只遷移一次的結果
    await buildLegacyDb(legacy);
    final expected = await openAndRead();
    tempDir.deleteSync(recursive: true);
    tempDir.createSync();
    await buildLegacyDb(legacy);

    final stages = <InsiderHoldingMigrationStage>[];
    AppDatabase.debugInsiderHoldingMigrationHook = (stage) async {
      AppDatabase.debugInsiderHoldingMigrationHook = null;
      final other = AppDatabase(NativeDatabase(dbFile));
      await other.customSelect('SELECT 1').get();
      await other.close();
      AppDatabase.debugInsiderHoldingMigrationHook = (s) async => stages.add(s);
    };

    final rows = await openAndRead();

    expect(
      stages,
      isNot(contains(InsiderHoldingMigrationStage.afterOldTableDropped)),
    );
    expect(rows, expected);
    expect(rows, hasLength(2));
  });

  test('表不存在 → 不動、不拋', () async {
    final db = AppDatabase.forTesting();
    addTearDown(db.close);
    await db.customSelect('SELECT 1').get();
    await db.customStatement('DROP TABLE insider_holding');
    final stages = recordStages();

    await db.ensureInsiderHoldingMonthly();

    expect(stages, isEmpty);
    final tables = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE name LIKE 'insider_holding%'",
        )
        .get();
    expect(tables, isEmpty);
  });

  test('成功後再開一次 → 不動', () async {
    await buildLegacyDb([_row('2026-10-20T00:00:00.000 +08:00')]);
    final first = await openAndRead();

    final stages = recordStages();
    final second = await openAndRead();

    expect(stages, isEmpty);
    expect(second, first);
  });

  test('ROLLBACK 自己失敗時往上拋原本的錯', () async {
    await buildLegacyDb([
      _row('2026-10-15T00:00:00.000 +08:00'),
      _row('2026-10-20T00:00:00.000 +08:00'),
    ]);

    late AppDatabase db;
    AppDatabase.debugInsiderHoldingMigrationHook = (stage) async {
      if (stage == InsiderHoldingMigrationStage.afterOldTableDropped) {
        await db.customStatement('ROLLBACK');
        throw StateError('original');
      }
    };
    db = AppDatabase(NativeDatabase(dbFile));

    await expectLater(
      db.customSelect('SELECT 1').get(),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', 'original'),
      ),
    );
    await db.close();

    final state = inspectRaw();
    expect(state.pk, {'symbol', 'date'});
    expect(state.rows, 2);
  });

  test('另一個連線握著寫鎖時等鎖、不失敗', () async {
    await buildLegacyDb([_row('2026-10-20T00:00:00.000 +08:00')]);

    final port = ReceivePort();
    addTearDown(port.close);
    final ack = Completer<void>();
    final committed = Completer<void>();
    port.listen((message) {
      if (message == 'ack') {
        ack.complete();
      } else if (message == 'committed') {
        committed.complete();
      } else if (!committed.isCompleted) {
        // onError 送 [error, stack]；onExit 送 null（沒送 committed 就結束）
        final error = StateError('握鎖 isolate 異常結束：$message');
        if (!ack.isCompleted) ack.completeError(error);
        committed.completeError(error);
      }
    });

    final stages = <InsiderHoldingMigrationStage>[];
    AppDatabase.debugInsiderHoldingMigrationHook = (stage) async {
      stages.add(stage);
      if (stage == InsiderHoldingMigrationStage.beforeTransaction) {
        await Isolate.spawn(
          _holdWriteLock,
          (port.sendPort, dbFile.path),
          onError: port.sendPort,
          onExit: port.sendPort,
        );
        await ack.future;
      }
    };

    final db = AppDatabase.forToolFile(dbFile.path);
    try {
      await db.customSelect('SELECT 1').get();
      await committed.future;

      final probe = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' "
            "AND name = 'probe'",
          )
          .get();
      expect(probe, hasLength(1));
      final pk = [
        for (final r
            in await db
                .customSelect("PRAGMA table_info('insider_holding')")
                .get())
          if (r.read<int>('pk') > 0) r.read<String>('name'),
      ];
      expect(pk, contains('data_month'));
      expect(
        stages,
        contains(InsiderHoldingMigrationStage.afterOldTableDropped),
      );
    } finally {
      await db.close();
    }
  }, skip: _skipLockWaitOnLinux);
}
