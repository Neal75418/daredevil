// PinnedThesisNotifier 測試 — 釘選快照與生命週期（真 in-memory DB）
//
// 驗證：
//   1. pin() 快照：referencePrice = 該股最新收盤、pinnedDate = 那筆收盤的
//      日期、mode 未指定時取最近一次分析觸發規則的 dominant scoringMode
//   2. 重複釘選 → 拋 StateError（UI 層擋、DB 層兜底）
//   3. cancel = 物理刪除
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/thesis/thesis_monitor_service.dart';
import 'package:daredevil/presentation/providers/pinned_thesis_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  final dataDate = DateTime(2026, 7, 10);

  setUp(() async {
    db = AppDatabase.forTesting();
    container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '2330', name: '台積電', market: 'TWSE'),
    ]);
    await db.insertPrices([
      DailyPriceCompanion.insert(
        symbol: '2330',
        date: dataDate,
        close: const Value(1005.0),
        volume: const Value(30000000),
      ),
    ]);
    await db.insertAnalysis(
      DailyAnalysisCompanion.insert(
        symbol: '2330',
        date: dataDate,
        trendState: 'UP',
        reversalState: const Value('NONE'),
        scoreShort: const Value(20.0),
        scoreLong: const Value(35.0),
        computedAt: Value(dataDate),
      ),
    );
    // 觸發規則：pullback 主訊號（weaknessObserve）分數最高 → dominant mode
    await db.insertReasons([
      DailyReasonCompanion.insert(
        symbol: '2330',
        date: dataDate,
        rank: 1,
        reasonType: 'PULLBACK_TO_MA20',
        evidenceJson: '{}',
        ruleScoreShort: const Value(15.0),
        ruleScoreLong: const Value(15.0),
      ),
      DailyReasonCompanion.insert(
        symbol: '2330',
        date: dataDate,
        rank: 2,
        reasonType: 'REVENUE_YOY_SURGE',
        evidenceJson: '{}',
        ruleScoreShort: const Value(10.0),
        ruleScoreLong: const Value(10.0),
      ),
    ]);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('pin()：快照收盤、分數與規則，mode 取 dominant scoringMode', () async {
    final notifier = container.read(pinnedThesisProvider.notifier);
    await notifier.pin('2330');

    final state = await container.read(pinnedThesisProvider.future);
    final thesis = state.active.single;
    expect(thesis.symbol, '2330');
    expect(thesis.pinnedDate, dataDate);
    expect(thesis.referencePrice, 1005.0);
    expect(thesis.scoreShort, 20.0);
    expect(thesis.scoreLong, 35.0);
    expect(thesis.mode, 'pullback'); // PULLBACK_TO_MA20 = weaknessObserve 主導
    expect(thesis.triggeredRules, contains('PULLBACK_TO_MA20'));
    // 追蹤卡的現價 join
    expect(state.currentCloses['2330'], 1005.0);
  });

  test('pin() 指定 mode 覆寫 dominant 推斷', () async {
    final notifier = container.read(pinnedThesisProvider.notifier);
    await notifier.pin('2330', mode: 'strength');
    final state = await container.read(pinnedThesisProvider.future);
    expect(state.active.single.mode, 'strength');
  });

  test('重複釘選 → StateError', () async {
    final notifier = container.read(pinnedThesisProvider.notifier);
    await notifier.pin('2330');
    expect(() => notifier.pin('2330'), throwsStateError);
  });

  test('沒分析過、或最新那天沒有收盤價 → StateError，不寫入', () async {
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '2317', name: '鴻海', market: 'TWSE'),
    ]);
    await db.insertPrices([
      DailyPriceCompanion.insert(
        symbol: '2317',
        date: dataDate,
        close: const Value(200),
      ),
      DailyPriceCompanion.insert(
        symbol: '2330',
        date: DateTime(2026, 7, 13),
        close: const Value(null),
      ),
    ]);
    final notifier = container.read(pinnedThesisProvider.notifier);

    await expectLater(notifier.pin('2317'), throwsStateError);
    await expectLater(notifier.pin('2330'), throwsStateError);
    expect(await db.getActiveTheses(), isEmpty);
  });

  test('cancel = 物理刪除', () async {
    final notifier = container.read(pinnedThesisProvider.notifier);
    await notifier.pin('2330');
    var state = await container.read(pinnedThesisProvider.future);
    final id = state.active.single.id;

    await notifier.cancel(id);
    state = await container.read(pinnedThesisProvider.future);
    expect(state.active, isEmpty);
    expect(state.invalidated, isEmpty);
  });

  // 分析只寫給當天有訊號的股票與自選股，最近的分析日常常比最新的收盤早
  group('最近的分析日比最新的收盤早', () {
    /// [after] 之後每天一列收盤，回傳最後那天
    Future<DateTime> insertCloses(DateTime after, List<double> closes) async {
      DateTime day(int i) => DateTime(after.year, after.month, after.day + i);
      await db.insertPrices([
        for (final (i, close) in closes.indexed)
          DailyPriceCompanion.insert(
            symbol: '2330',
            date: day(i + 1),
            close: Value(close),
          ),
      ]);
      return day(closes.length);
    }

    /// 分析日之後收 [before]，這時釘選，之後收 [after]，再檢查一次
    Future<(DateTime pinnedOn, PinnedThesisEntry saved)> pinAndCheck({
      required List<double> before,
      required List<double> after,
    }) async {
      final pinnedOn = await insertCloses(dataDate, before);
      await container.read(pinnedThesisProvider.notifier).pin('2330');
      final asOf = await insertCloses(pinnedOn, after);
      await ThesisMonitorService(database: db).checkActiveTheses(asOf: asOf);
      return (pinnedOn, await db.select(db.pinnedThesis).getSingle());
    }

    test('釘選日是釘選價那天，分數與規則照最近一次分析', () async {
      final latest = await insertCloses(dataDate, [1100, 950]);
      await container.read(pinnedThesisProvider.notifier).pin('2330');

      final thesis = (await db.getActiveTheses()).single;
      expect(thesis.pinnedDate, latest);
      expect(thesis.referencePrice, 950);
      expect((thesis.scoreShort, thesis.scoreLong), (20, 35));
      expect(thesis.triggeredRules, contains('PULLBACK_TO_MA20'));
      expect(thesis.mode, 'pullback');
    });

    test('釘選之前收得比釘選價高，不算收高過：之後 40 個交易日沒收高就失效', () async {
      final (pinnedOn, saved) = await pinAndCheck(
        before: [1100, 950],
        after: List.filled(40, 940),
      );

      expect(saved.status, 'INVALIDATED');
      expect(
        saved.invalidatedDate,
        DateTime(pinnedOn.year, pinnedOn.month, pinnedOn.day + 40),
      );
    });

    test('釘選之前的交易日不計入 40 天：剛釘選不會失效', () async {
      final (_, saved) = await pinAndCheck(
        before: [for (var i = 0; i < 45; i++) 1006.0 + i],
        after: [1000],
      );

      expect(saved.status, 'ACTIVE');
    });
  });

  group('追蹤期間換過價位', () {
    Future<void> insertClose(DateTime date, double close, double change) =>
        db.insertPrices([
          DailyPriceCompanion.insert(
            symbol: '2330',
            date: date,
            close: Value(close),
            priceChange: Value(change),
          ),
        ]);

    test('追蹤中與已失效的參考價都換算成現價的價位，資料庫存的不改', () async {
      // 釘選 1005，之後一拆十：平盤價 100.5
      final notifier = container.read(pinnedThesisProvider.notifier);
      await notifier.pin('2330');
      await insertClose(dataDate, 1005, 5);
      await insertClose(DateTime(2026, 7, 21), 102.5, 2);
      await notifier.refresh();

      var state = await container.read(pinnedThesisProvider.future);
      expect(state.active.single.referencePrice, closeTo(100.5, 1e-9));
      expect(state.currentCloses['2330'], 102.5);

      final id = state.active.single.id;
      await db.invalidateThesis(
        id,
        invalidatedDate: DateTime(2026, 7, 21),
        reason: 'timeStop',
      );
      await notifier.refresh();

      state = await container.read(pinnedThesisProvider.future);
      expect(state.invalidated.single.referencePrice, closeTo(100.5, 1e-9));
      final saved = (await db.getThesesByStatus('INVALIDATED')).single;
      expect(saved.referencePrice, 1005);
    });

    test('分析日之後、釘選之前減資過：參考價不換算', () async {
      await insertClose(DateTime(2026, 11, 3), 29.3, 0.35);
      await insertClose(DateTime(2026, 11, 4), 25.45, -3.85);
      await insertClose(DateTime(2026, 11, 16), 28.9, -3.2);
      await insertClose(DateTime(2026, 11, 17), 29.3, 0.4);
      await container.read(pinnedThesisProvider.notifier).pin('2330');

      final state = await container.read(pinnedThesisProvider.future);
      expect(state.active.single.referencePrice, 29.3);
      expect(state.currentCloses['2330'], 29.3);
    });

    test('兩檔釘選日不同：各自從自己的釘選日算起', () async {
      await db.upsertStocks([
        StockMasterCompanion.insert(symbol: '2317', name: '鴻海', market: 'TWSE'),
      ]);
      // 2317 在 2330 的釘選日之前就釘選；之後減資，後來又收到釘選價
      await db.insertPrices([
        for (final (date, close, change) in [
          (DateTime(2026, 6, 1), 17.45, -0.1),
          (DateTime(2026, 6, 15), 18.2, -0.05),
          (DateTime(2026, 6, 16), 17.45, -0.75),
        ])
          DailyPriceCompanion.insert(
            symbol: '2317',
            date: date,
            close: Value(close),
            priceChange: Value(change),
          ),
      ]);
      // 2330 釘選之前換過價位
      await insertClose(DateTime(2026, 6, 30), 1006, 1);
      await insertClose(dataDate, 1005, -95);
      for (final (symbol, date, price) in [
        ('2317', DateTime(2026, 6, 1), 17.45),
        ('2330', dataDate, 1005.0),
      ]) {
        await db.pinThesis(
          symbol: symbol,
          pinnedDate: date,
          referencePrice: price,
          mode: 'strength',
          triggeredRules: '[]',
          scoreShort: 20,
          scoreLong: 30,
        );
      }

      final state = await container.read(pinnedThesisProvider.future);
      expect(
        {for (final t in state.active) t.symbol: t.referencePrice},
        {'2317': closeTo(18.25, 1e-9), '2330': 1005},
      );
    });
  });
}
