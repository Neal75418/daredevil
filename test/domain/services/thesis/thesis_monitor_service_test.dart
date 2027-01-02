// ThesisMonitorService 測試 — 每日更新後的失效檢查（真 in-memory DB）
//
// 驗證 spec §5：全量重算冪等、INVALIDATED 凍結（只掃 ACTIVE）、
// lastCheckedDate 必更新、觸發日 = 首個滿足日的資料日。
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/thesis/thesis_monitor_service.dart';

/// 對指定 symbol 拋錯的 DB，用來驗證單筆失敗不得污染其餘論點的
/// `lastCheckedDate`（否則未評估者會謊報「最後檢查：今天」）。
class _ThrowingDb extends AppDatabase {
  _ThrowingDb(this.failSymbol) : super.forTesting();

  final String failSymbol;

  @override
  Future<List<DailyPriceEntry>> getPriceHistory(
    String symbol, {
    required DateTime startDate,
    DateTime? endDate,
  }) {
    if (symbol == failSymbol) {
      throw StateError('模擬讀取失敗');
    }
    return super.getPriceHistory(
      symbol,
      startDate: startDate,
      endDate: endDate,
    );
  }
}

void main() {
  late AppDatabase db;
  late ThesisMonitorService service;

  final pinnedDate = DateTime(2026, 1, 5);

  setUp(() async {
    db = AppDatabase.forTesting();
    service = ThesisMonitorService(database: db);
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '2330', name: '台積電', market: 'TWSE'),
    ]);
  });

  tearDown(() async {
    await db.close();
  });

  /// 從釘選日起 seed [days] 天收盤（日曆日連續、含週末；值由 [closeAt] 決定）
  Future<void> seedCloses(int days, double Function(int i) closeAt) async {
    await db.insertPrices([
      for (var i = 0; i < days; i++)
        DailyPriceCompanion.insert(
          symbol: '2330',
          date: pinnedDate.add(Duration(days: i)),
          close: Value(closeAt(i)),
          volume: const Value(1000000),
        ),
    ]);
  }

  Future<int> pin() => db.pinThesis(
    symbol: '2330',
    pinnedDate: pinnedDate,
    referencePrice: 100.0,
    mode: 'pullback',
    triggeredRules: '[]',
    scoreShort: 20,
    scoreLong: 30,
  );

  test('40 列未實現 → INVALIDATED(timeStop)、觸發日 = 第 40 列資料日', () async {
    await seedCloses(45, (_) => 100.0); // 從未 > ref
    await pin();

    final invalidated = await service.checkActiveTheses(
      asOf: pinnedDate.add(const Duration(days: 44)),
    );
    expect(invalidated, 1);

    final row = (await db.getThesesByStatus('INVALIDATED')).single;
    expect(row.invalidatedReason, 'timeStop');
    expect(row.invalidatedDate, pinnedDate.add(const Duration(days: 40)));
    expect(row.lastCheckedDate, isNotNull);
  });

  test('論點實現（曾收高於 ref）→ 維持 ACTIVE、lastChecked 仍更新', () async {
    await seedCloses(45, (i) => i == 10 ? 101.0 : 100.0);
    await pin();

    final invalidated = await service.checkActiveTheses(
      asOf: pinnedDate.add(const Duration(days: 44)),
    );
    expect(invalidated, 0);

    final row = (await db.getActiveTheses()).single;
    expect(row.status, 'ACTIVE');
    expect(row.lastCheckedDate, isNotNull);
  });

  test('🚨 單筆讀取失敗：該筆不得蓋「已檢查」章，其餘照常', () async {
    final failDb = _ThrowingDb('2317');
    final failService = ThesisMonitorService(database: failDb);
    await failDb.upsertStocks([
      StockMasterCompanion.insert(symbol: '2330', name: '台積電', market: 'TWSE'),
      StockMasterCompanion.insert(symbol: '2317', name: '鴻海', market: 'TWSE'),
    ]);
    await failDb.insertPrices([
      for (var i = 0; i < 45; i++)
        DailyPriceCompanion.insert(
          symbol: '2330',
          date: pinnedDate.add(Duration(days: i)),
          close: const Value(101.0),
          volume: const Value(1000000),
        ),
    ]);
    for (final sym in ['2330', '2317']) {
      await failDb.pinThesis(
        symbol: sym,
        pinnedDate: pinnedDate,
        referencePrice: 100.0,
        mode: 'pullback',
        triggeredRules: '[]',
        scoreShort: 20,
        scoreLong: 30,
      );
    }

    // 一筆炸掉不得中斷整輪，但整輪必須以例外收尾——否則 UpdateService 的
    // fail-safe 收不到，update_run 會標成 SUCCESS（靜默失敗）。
    await expectLater(
      failService.checkActiveTheses(
        asOf: pinnedDate.add(const Duration(days: 44)),
      ),
      throwsA(isA<StateError>()),
      reason: '有失敗卻正常回傳＝呼叫端無從得知，等同靜默失敗',
    );

    final rows = await failDb.getActiveTheses();
    final ok = rows.firstWhere((r) => r.symbol == '2330');
    final bad = rows.firstWhere((r) => r.symbol == '2317');
    expect(ok.lastCheckedDate, isNotNull, reason: '成功評估的應蓋章');
    expect(
      bad.lastCheckedDate,
      isNull,
      reason: '讀取失敗＝根本沒評估，蓋章會讓 UI 謊報「最後檢查：今天」',
    );
    await failDb.close();
  });

  test('冪等：重跑不改變 INVALIDATED 的凍結欄位', () async {
    await seedCloses(45, (_) => 100.0);
    await pin();
    await service.checkActiveTheses(
      asOf: pinnedDate.add(const Duration(days: 44)),
    );
    final first = (await db.getThesesByStatus('INVALIDATED')).single;

    // 第二次跑（模擬隔日更新）：只掃 ACTIVE → 已失效者不動
    final second = await service.checkActiveTheses(
      asOf: pinnedDate.add(const Duration(days: 45)),
    );
    expect(second, 0);
    final after = (await db.getThesesByStatus('INVALIDATED')).single;
    expect(after.invalidatedDate, first.invalidatedDate);
    expect(after.updatedAt, first.updatedAt);
  });

  test('🚨 完全沒有價格列 → 仍須蓋章（否則 staleness 永遠凍結）', () async {
    await pin();

    await service.checkActiveTheses(
      asOf: pinnedDate.add(const Duration(days: 44)),
    );

    final row = (await db.getActiveTheses()).single;
    expect(
      row.lastCheckedDate,
      isNotNull,
      reason: '「查了但沒資料」也是查過；不蓋章會讓該筆的最後檢查日永久凍結',
    );
  });

  test('資料不足（< 40 列）→ 倒數中、維持 ACTIVE', () async {
    await seedCloses(20, (_) => 100.0);
    await pin();
    final invalidated = await service.checkActiveTheses(
      asOf: pinnedDate.add(const Duration(days: 19)),
    );
    expect(invalidated, 0);
    expect((await db.getActiveTheses()).single.status, 'ACTIVE');
  });

  // 標了代號的前幾列是 daily_price 裡真的行情，恢復買賣之後的是造的
  group('追蹤期間換過價位：釘選價先換算成後來的價位', () {
    /// [rows] 是換價位前後的列（日期、收盤、漲跌價差），之後每天都收 [flat]，
    /// 湊滿 45 列。[pinnedAt] 是按下釘選的時刻，不給就是現在
    Future<PinnedThesisEntry> check({
      required List<(DateTime, double, double)> rows,
      required double flat,
      required double referencePrice,
      DateTime? pinnedAt,
    }) async {
      final all = [
        ...rows,
        for (var i = 1; i <= 45 - rows.length; i++)
          (rows.last.$1.add(Duration(days: i)), flat, 0.0),
      ];
      await db.insertPrices([
        for (final (date, close, change) in all)
          DailyPriceCompanion.insert(
            symbol: '2330',
            date: date,
            close: Value(close),
            priceChange: Value(change),
          ),
      ]);
      final id = await db.pinThesis(
        symbol: '2330',
        pinnedDate: rows.first.$1,
        referencePrice: referencePrice,
        mode: 'strength',
        triggeredRules: '[]',
        scoreShort: 20,
        scoreLong: 30,
      );
      if (pinnedAt != null) {
        await (db.update(db.pinnedThesis)..where((t) => t.id.equals(id))).write(
          PinnedThesisCompanion(createdAt: Value(pinnedAt)),
        );
      }

      await service.checkActiveTheses(asOf: all.last.$1);

      final saved = await (db.select(
        db.pinnedThesis,
      )..where((t) => t.id.equals(id))).getSingle();
      expect(saved.referencePrice, referencePrice, reason: '存下的釘選價不改');
      return saved;
    }

    test('5904 一拆十後收高於換算後的 72 → 不失效', () async {
      final saved = await check(
        rows: [
          (DateTime(2026, 7, 29), 720, 41),
          (DateTime(2026, 8, 10), 79.2, 7.2),
        ],
        flat: 79.2,
        referencePrice: 720,
      );

      expect(saved.status, 'ACTIVE');
    });

    test('3714 減資後一直低於換算後的 96.2 → 滿 40 列失效', () async {
      final saved = await check(
        rows: [
          (DateTime(2026, 11, 4), 56.7, -0.6),
          (DateTime(2026, 11, 16), 87.4, -8.8),
        ],
        flat: 87.4,
        referencePrice: 56.7,
      );

      expect(saved.status, 'INVALIDATED');
      // 第 1 列是 11/16，第 40 列是 39 天後
      expect(saved.invalidatedDate, DateTime(2026, 12, 25));
    });

    test('分割前後都沒收高 → 失效（分割前的收盤也要換算）', () async {
      final saved = await check(
        rows: [
          (DateTime(2026, 7, 28), 720, 41),
          (DateTime(2026, 7, 29), 700, -20),
          (DateTime(2026, 8, 10), 71, 1),
        ],
        flat: 71,
        referencePrice: 720,
      );

      expect(saved.status, 'INVALIDATED');
    });

    test('分割後收在平盤不算收高（換算有浮點誤差）', () async {
      expect(151 * (151 * (15.1 / 151) / 151), lessThan(15.1));

      final saved = await check(
        rows: [
          (DateTime(2026, 7, 29), 151, 1),
          (DateTime(2026, 8, 10), 15.1, 0),
        ],
        flat: 15.1,
        referencePrice: 151,
      );

      expect(saved.status, 'INVALIDATED');
    });

    test('釘選價是恢復買賣那天的收盤（釘選日是更早的分析日）→ 不再換算', () async {
      final saved = await check(
        rows: [
          (DateTime(2026, 7, 29), 720, 41),
          (DateTime(2026, 8, 10), 79.2, 7.2),
        ],
        flat: 75,
        referencePrice: 79.2,
      );

      expect(saved.status, 'INVALIDATED');
    });

    test('釘選日是更早的分析日，減資前剛好也收過釘選價 → 不換算', () async {
      final saved = await check(
        rows: [
          (DateTime(2026, 11, 3), 29.3, 0.35),
          (DateTime(2026, 11, 4), 25.45, -3.85),
          (DateTime(2026, 11, 16), 28.9, -3.2),
          (DateTime(2026, 11, 17), 29.3, 0.4),
        ],
        flat: 32.2,
        referencePrice: 29.3,
        pinnedAt: DateTime(2026, 11, 17, 20),
      );

      expect(saved.status, 'ACTIVE');
    });

    test('釘選之後減資，後來又收到釘選價 → 照釘選那天的價位換算', () async {
      final saved = await check(
        rows: [
          (DateTime(2025, 12, 30), 17.45, -0.1),
          (DateTime(2026, 1, 12), 18.2, -0.05),
          (DateTime(2026, 1, 13), 17.45, -0.75),
        ],
        flat: 18,
        referencePrice: 17.45,
        pinnedAt: DateTime(2025, 12, 30, 20),
      );

      expect(saved.status, 'INVALIDATED');
    });
  });
}
