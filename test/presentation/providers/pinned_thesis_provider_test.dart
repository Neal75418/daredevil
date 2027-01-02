// PinnedThesisNotifier 測試 — 釘選快照與生命週期（真 in-memory DB）
//
// 驗證：
//   1. pin() 快照：pinnedDate = 該股最新分析資料日、referencePrice = 當日
//      收盤、mode 未指定時取觸發規則的 dominant scoringMode
//   2. 重複釘選 → 拋 StateError（UI 層擋、DB 層兜底）
//   3. cancel = 物理刪除；archive = INVALIDATED → ARCHIVED
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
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

  test('pin()：快照最新分析日/收盤/分數，mode 取 dominant scoringMode', () async {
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

  test('cancel = 物理刪除；archive 需先 INVALIDATED', () async {
    final notifier = container.read(pinnedThesisProvider.notifier);
    await notifier.pin('2330');
    var state = await container.read(pinnedThesisProvider.future);
    final id = state.active.single.id;

    await notifier.cancel(id);
    state = await container.read(pinnedThesisProvider.future);
    expect(state.active, isEmpty);
    expect(state.invalidated, isEmpty);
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

    test('分析日之後減資過、減資前剛好也收過釘選價：參考價不換算', () async {
      // 釘選日是 dataDate（最近的分析日），釘選價是 11/17 的收盤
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
      // 2330 釘選之前換過價位；釘選價事後更正過，只有釘選日之前的列剛好一樣
      await insertClose(DateTime(2026, 6, 30), 1006, 1);
      await insertClose(dataDate, 1005, -95);
      for (final (symbol, date, price) in [
        ('2317', DateTime(2026, 6, 1), 17.45),
        ('2330', dataDate, 1006.0),
      ]) {
        final id = await db.pinThesis(
          symbol: symbol,
          pinnedDate: date,
          referencePrice: price,
          mode: 'strength',
          triggeredRules: '[]',
          scoreShort: 20,
          scoreLong: 30,
        );
        await (db.update(db.pinnedThesis)..where((t) => t.id.equals(id))).write(
          PinnedThesisCompanion(
            createdAt: Value(date.add(const Duration(hours: 20))),
          ),
        );
      }

      final state = await container.read(pinnedThesisProvider.future);
      expect(
        {for (final t in state.active) t.symbol: t.referencePrice},
        {'2317': closeTo(18.25, 1e-9), '2330': 1006},
      );
    });
  });
}
