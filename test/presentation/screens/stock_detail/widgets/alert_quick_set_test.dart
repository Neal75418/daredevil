import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/rule_params_alert.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/alert/alert_target_calculator.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/alert_quick_set.dart';

import '../../../../helpers/widget_test_helpers.dart';

/// 快捷提醒鈕(2026-08-07)。
///
/// 存在理由:使用者要「觸價後開始觀察」而非每次手打價位。app **只算不
/// 決定**——把 5MA/10MA/月線/20 日高/守門價算好放著,點哪個由使用者。
void main() {
  setUpAll(() async => setupTestLocalization());

  List<Ohlc> bars(int n) => [
    for (var i = 0; i < n; i++)
      Ohlc(high: 100 + i + 2, low: 100 + i - 2, close: 100 + i.toDouble()),
  ];

  void widen(WidgetTester tester) {
    tester.view.physicalSize = const Size(5000, 4000);
    addTearDown(tester.view.resetPhysicalSize);
  }

  testWidgets('資料足夠時列出全部五種快捷鈕,各自帶算好的價位', (tester) async {
    widen(tester);
    await tester.pumpWidget(
      buildTestApp(AlertQuickSet(bars: bars(30), onSelected: (_, _) {})),
    );
    // 五種:跌破5MA/跌破10MA/跌破月線/突破月線/突破20日高 + 守門價 = 6
    expect(find.byType(ActionChip), findsNWidgets(6));
    // 價位有顯示(5MA=127.0)
    // 精度須與提醒清單一致(2 位小數):同一個數字在按鈕與清單長得不一樣
    // 會侵蝕信任(2026-08-07 實機:chip 顯示 179.9、清單顯示 179.95)
    expect(find.textContaining('127.00'), findsOneWidget);
  });

  testWidgets('🚨 點擊回傳種類與價位——app 不自己建立,由呼叫端決定', (tester) async {
    widen(tester);
    AlertKind? kind;
    double? price;
    await tester.pumpWidget(
      buildTestApp(
        AlertQuickSet(
          bars: bars(30),
          onSelected: (k, t) {
            kind = k;
            price = t.price;
          },
        ),
      ),
    );
    await tester.tap(find.byType(ActionChip).first);
    await tester.pump();
    expect(kind, isNotNull);
    expect(price, isNotNull);
  });

  testWidgets('資料不足 → 只顯示算得出來的,不硬湊', (tester) async {
    widen(tester);
    await tester.pumpWidget(
      buildTestApp(AlertQuickSet(bars: bars(8), onSelected: (_, _) {})),
    );
    expect(find.byType(ActionChip), findsOneWidget); // 只有 5MA
  });

  testWidgets('完全無資料 → 整個區塊收起,不留空殼', (tester) async {
    widen(tester);
    await tester.pumpWidget(
      buildTestApp(AlertQuickSet(bars: const [], onSelected: (_, _) {})),
    );
    expect(find.byType(ActionChip), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('toOhlc 排序契約(2026-08-07 實機 bug 迴歸鎖)', () {
    DailyPriceEntry entry(DateTime d, double c) => DailyPriceEntry(
      symbol: '3231',
      date: d,
      open: c,
      high: c + 2,
      low: c - 2,
      close: c,
      volume: 1000,
    );

    test('🚨 不論輸入順序,輸出恆為升冪(最後一筆最新)', () {
      final old = entry(DateTime(2026, 1, 2), 120);
      final mid = entry(DateTime(2026, 5, 2), 150);
      final recent = entry(DateTime(2026, 8, 7), 183.5);

      for (final input in [
        [old, mid, recent], // 升冪(DAO 實際行為)
        [recent, mid, old], // 降冪
        [mid, recent, old], // 亂序
      ]) {
        final out = AlertQuickSet.toOhlc(input);
        expect(
          out.map((o) => o.close).toList(),
          [120, 150, 183.5],
          reason: '輸入 \${input.map((e) => e.close).toList()} 應一律排成升冪',
        );
      }
    });

    test('OHLC 缺值或收盤 ≤0 的列略過(停牌)', () {
      final ok = entry(DateTime(2026, 8, 7), 183.5);
      final zero = entry(DateTime(2026, 8, 6), 0);
      final nullHigh = DailyPriceEntry(
        symbol: '3231',
        date: DateTime(2026, 8, 5),
        open: 180,
        high: null,
        low: 178,
        close: 179,
        volume: 1000,
      );
      final out = AlertQuickSet.toOhlc([ok, zero, nullHigh]);
      expect(out.length, 1);
      expect(out.single.close, 183.5);
    });
  });

  group('toOhlc 把分割、減資之前的價格換算成後來的價位', () {
    DailyPriceEntry bar(
      DateTime date,
      double? high,
      double? low,
      double? close,
      double? change,
    ) => DailyPriceEntry(
      symbol: '0053',
      date: date,
      open: close,
      high: high,
      low: low,
      close: close,
      volume: close == null ? 0 : 1000,
      priceChange: change,
    );

    // 0053 在 2026-12-08 一拆八，12/2～12/7 停牌、沒有列
    final split = [
      bar(DateTime(2026, 11, 26), 202.3, 196.8, 200.7, 5.7),
      bar(DateTime(2026, 11, 27), 202.3, 199, 201.5, 0.8),
      bar(DateTime(2026, 11, 30), 212.5, 205.8, 211.55, 10.05),
      bar(DateTime(2026, 12), 218.3, 211.9, 214.75, 3.2),
      bar(DateTime(2026, 12, 8), 26.41, 24.58, 24.96, -1.88),
      bar(DateTime(2026, 12, 9), 24.96, 24.53, 24.7, -0.26),
      bar(DateTime(2026, 12, 10), 25.37, 24.75, 24.88, 0.18),
      bar(DateTime(2026, 12, 11), 24.3, 23.29, 23.4, -1.48),
      bar(DateTime(2026, 12, 14), 24.15, 23.57, 23.6, 0.2),
      bar(DateTime(2026, 12, 15), 23.49, 22.97, 23.04, -0.56),
      bar(DateTime(2026, 12, 16), 23.67, 22.33, 23.63, 0.59),
      bar(DateTime(2026, 12, 17), 24.7, 24.17, 24.69, 1.06),
      bar(DateTime(2026, 12, 18), 25.45, 24.58, 24.68, -0.01),
      bar(DateTime(2026, 12, 21), 25.63, 25.06, 25.6, 0.92),
      bar(DateTime(2026, 12, 22), 25.54, 24.78, 24.88, -0.72),
      bar(DateTime(2026, 12, 23), 24.8, 23.79, 23.81, -1.07),
      bar(DateTime(2026, 12, 24), 24.57, 24.1, 24.42, 0.61),
      bar(DateTime(2026, 12, 28), 24.57, 23.83, 24.4, -0.02),
      bar(DateTime(2026, 12, 29), 25.1, 24.61, 24.98, 0.58),
      bar(DateTime(2026, 12, 30), 25.11, 24.66, 25.08, 0.1),
      bar(DateTime(2026, 12, 31), 25.08, 24.68, 24.96, -0.12),
    ];

    Map<AlertKind, double> prices(List<DailyPriceEntry> history) => {
      for (final MapEntry(:key, :value) in AlertTargetCalculator.compute(
        AlertQuickSet.toOhlc(history),
      ).entries)
        key: value.price,
    };

    test('🚨 分割後：月線、20 日高、守門價都在新的價位，不是 52.18、218.30、2.51', () {
      final t = prices(split);
      expect(t[AlertKind.breakBelowMa20], closeTo(24.7087, 1e-3));
      expect(t[AlertKind.breakAboveMa20], closeTo(24.7087, 1e-3));
      expect(t[AlertKind.breakAbove20DayHigh], closeTo(27.2837, 1e-3));
      expect(t[AlertKind.stopGate], closeTo(23.1449, 1e-3));
      // 近 10 根都在分割之後，本來就對
      expect(t[AlertKind.breakBelowMa5], closeTo(24.768, 1e-9));
      expect(t[AlertKind.breakBelowMa10], closeTo(24.75, 1e-9));
    });

    test('輸入順序不影響換算', () {
      expect(prices(split.reversed.toList()), prices(split));
    });

    test('連續幾天沒成交不是停牌，之前的價格不換算', () {
      // 沒成交的日子有列、沒有收盤價；恢復成交那天的平盤價 90 是買賣報價
      final history = [
        bar(DateTime(2026, 12, 21), 101, 99, 100, 0),
        bar(DateTime(2026, 12, 22), null, null, null, null),
        bar(DateTime(2026, 12, 23), null, null, null, null),
        bar(DateTime(2026, 12, 24), null, null, null, null),
        bar(DateTime(2026, 12, 28), 92, 90, 91, 1),
      ];
      final out = AlertQuickSet.toOhlc(history);
      expect(out.map((b) => b.close), [100, 91]);
      expect(out.map((b) => b.high), [101, 92]);
    });

    test('除權息不換算：守門價的倍數是用沒還原的價格回測的', () {
      // 12/22 除息 5 元：平盤價 95、前一個收盤 100
      final history = [
        bar(DateTime(2026, 12, 21), 101, 99, 100, 0),
        bar(DateTime(2026, 12, 22), 97, 94, 96, 1),
      ];
      final out = AlertQuickSet.toOhlc(history);
      expect(out.map((b) => b.close), [100, 96]);
      expect(out.map((b) => b.low), [99, 94]);
    });
  });

  group('🚨 條件已成立的種類不可設(設了會立刻觸發)', () {
    // 2026-08-07 實機(緯創 3231):現價 183.5 已在 5MA 189.4 之下、
    // 月線 166.3 之上——這兩顆若可點,設完立刻響一次就結束,是純噪音。
    // 改為停用並在標籤標明現況,讓這排按鈕同時是狀態讀數。
    testWidgets('已跌破的向下型、已突破的向上型 → 停用', (tester) async {
      widen(tester);
      await tester.pumpWidget(
        buildTestApp(
          AlertQuickSet(
            bars: bars(30), // 最新收盤 129
            currentPrice: 129,
            onSelected: (_, _) {},
          ),
        ),
      );
      // 5MA=127 → 現價 129 在其上,跌破尚未成立 → 可點
      final chips = tester.widgetList<ActionChip>(find.byType(ActionChip));
      final enabled = chips.where((c) => c.onPressed != null).length;
      final disabled = chips.length - enabled;
      expect(disabled, greaterThan(0), reason: '突破月線(119.5)已成立應被停用');
      expect(enabled, greaterThan(0), reason: '尚未成立的仍可點');
    });

    testWidgets('未提供現價時全部可點(不臆測狀態)', (tester) async {
      widen(tester);
      await tester.pumpWidget(
        buildTestApp(
          AlertQuickSet(
            bars: bars(30),
            currentPrice: null,
            onSelected: (_, _) {},
          ),
        ),
      );
      final chips = tester.widgetList<ActionChip>(find.byType(ActionChip));
      expect(chips.every((c) => c.onPressed != null), isTrue);
    });
  });

  group('🚨 已存在同種提醒 → 停用(2026-08-08 實機:同一顆點兩次建出兩筆)', () {
    testWidgets('existingTargets 命中的種類不可再點', (tester) async {
      widen(tester);
      await tester.pumpWidget(
        buildTestApp(
          AlertQuickSet(
            bars: bars(30),
            currentPrice: null, // 不給現價,單測 existingTargets 的效果
            existingTargets: {(AlertParams.typeBelow, 127.0)}, // 5MA
            onSelected: (_, _) {},
          ),
        ),
      );
      final chips = tester.widgetList<ActionChip>(find.byType(ActionChip));
      final disabled = chips.where((c) => c.onPressed == null).length;
      expect(disabled, 1, reason: '只有 5MA 那顆該停用——區間斷言會讓「六顆全停用」也過');
    });

    testWidgets('🚨 同價不同向:設了「跌破月線」不可連「突破月線」一起封死', (tester) async {
      // 2026-08-08 三次審查:breakBelowMa20 與 breakAboveMa20 的目標價
      // **完全相同**(都是 ma20),只有方向不同。原本去重只比價格,於是
      // 建了停損型的「跌破月線」之後,語意完全相反的「突破月線」
      // (回榜資格)會被一起停用,而且 UI 謊稱「已設定」——使用者不會
      // 發現自己被擋住。closes = 100..129 → ma20 = 119.5。
      widen(tester);
      await tester.pumpWidget(
        buildTestApp(
          AlertQuickSet(
            bars: bars(30),
            currentPrice: null,
            existingTargets: {(AlertParams.typeBelow, 119.5)},
            onSelected: (_, _) {},
          ),
        ),
      );
      final chips = tester.widgetList<ActionChip>(find.byType(ActionChip));
      final disabled = chips.where((c) => c.onPressed == null).length;
      expect(disabled, 1, reason: '只有「跌破月線」該停用;「突破月線」同價但反向,必須仍可點');
    });

    testWidgets('existingTargets 為空 → 不受影響', (tester) async {
      widen(tester);
      await tester.pumpWidget(
        buildTestApp(
          AlertQuickSet(
            bars: bars(30),
            // 不給現價:避免與「已成立」邏輯糾纏,單測 existingTargets
            currentPrice: null,
            existingTargets: const <(String, double)>{},
            onSelected: (_, _) {},
          ),
        ),
      );
      final chips = tester.widgetList<ActionChip>(find.byType(ActionChip));
      expect(chips.every((c) => c.onPressed != null), isTrue);
    });
  });

  group('🚨 盤中的資料陳舊提示(2026-08-08)', () {
    // 均線與「已成立」判斷都來自最後一根日線(每日更新 15:30 才跑),
    // 對今天盤中一無所知。盤中設提醒時,一個已經跌破的價位看起來仍可
    // 點,點下去會在 5 分鐘內立刻觸發、把一次性提醒燒掉。
    //
    // 沒有今天的價格時才標示限制。2026-10-06 起個股頁把報價中心已在抓的
    // 即時價傳進來(priceIsToday),不多花 MIS 額度(見下方「距現價多少」)。
    testWidgets('盤中 → 顯示「以昨收判斷」警語', (tester) async {
      widen(tester);
      await tester.pumpWidget(
        buildTestApp(
          AlertQuickSet(
            bars: bars(30),
            // 2026-08-10 是週一,10:30 在 09:00~13:30 之內
            now: DateTime(2026, 8, 10, 10, 30),
            onSelected: (_, _) {},
          ),
        ),
      );
      expect(find.byKey(AlertQuickSet.staleWarningKey), findsOneWidget);
    });

    testWidgets('盤前/盤後 → 不顯示(資料本來就是最新的,不打擾)', (tester) async {
      widen(tester);
      await tester.pumpWidget(
        buildTestApp(
          AlertQuickSet(
            bars: bars(30),
            now: DateTime(2026, 8, 10, 20, 0), // 同一天晚上 8 點
            onSelected: (_, _) {},
          ),
        ),
      );
      expect(find.byKey(AlertQuickSet.staleWarningKey), findsNothing);
    });

    testWidgets('週末 → 不顯示', (tester) async {
      widen(tester);
      await tester.pumpWidget(
        buildTestApp(
          AlertQuickSet(
            bars: bars(30),
            now: DateTime(2026, 8, 8, 10, 30), // 週六同一時刻
            onSelected: (_, _) {},
          ),
        ),
      );
      expect(find.byKey(AlertQuickSet.staleWarningKey), findsNothing);
    });
  });

  group('距現價多少(2026-10-06,路線圖第 2 項)', () {
    testWidgets('🚨 尚未成立的種類在價位後面顯示距現價 %', (tester) async {
      widen(tester);
      await tester.pumpWidget(
        buildTestApp(
          AlertQuickSet(
            bars: bars(30), // 5MA = 127
            currentPrice: 130,
            onSelected: (_, _) {},
          ),
        ),
      );
      // (127 − 130) ÷ 130 = −2.31%
      expect(find.textContaining('127.00 · -2.3%'), findsOneWidget);
    });

    testWidgets('沒有現價 → 不顯示距離', (tester) async {
      widen(tester);
      await tester.pumpWidget(
        buildTestApp(AlertQuickSet(bars: bars(30), onSelected: (_, _) {})),
      );
      expect(find.textContaining('%'), findsNothing);
    });

    testWidgets('🚨 盤中有今天的價格(即時報價)→ 不顯示「以昨收判斷」', (tester) async {
      widen(tester);
      await tester.pumpWidget(
        buildTestApp(
          AlertQuickSet(
            bars: bars(30),
            currentPrice: 130,
            priceIsToday: true,
            now: DateTime(2026, 8, 10, 10, 30),
            onSelected: (_, _) {},
          ),
        ),
      );
      expect(find.byKey(AlertQuickSet.staleWarningKey), findsNothing);
    });
  });
}
