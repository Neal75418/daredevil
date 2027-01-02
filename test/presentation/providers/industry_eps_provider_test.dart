import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/presentation/providers/data_update_epoch_provider.dart';
import 'package:daredevil/presentation/providers/industry_eps_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';

class _MockTpexClient extends Mock implements TpexClient {}

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting());
  tearDown(() => db.close());

  testWidgets('🚨 幽靈 reload:畫面關閉且 keepAlive 窗過期後,epoch bump 不得再打 API', (
    tester,
  ) async {
    // 2026-08-29 稽核實證:provider keepAlive + epoch listener 無 guard
    // → 進過一次畫面後,**每次每日更新都打一次 TPEx API 直到 app 關掉**。
    // 註解寫「畫面開著時自動 reload」,程式碼是「永遠」。修法照 epoch
    // provider 文件的規約 #2(listener 不加條件判斷)——生命週期交給
    // autoDispose:畫面關閉 → provider dispose → listener 消失。
    final mock = _MockTpexClient();
    when(() => mock.getIndustryEps()).thenAnswer((_) async => const []);

    final watching = ValueNotifier(true);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tpexClientProvider.overrideWithValue(mock),
          databaseProvider.overrideWithValue(db),
        ],
        child: MaterialApp(
          home: ValueListenableBuilder<bool>(
            valueListenable: watching,
            builder: (context, isWatching, _) => isWatching
                ? Consumer(
                    builder: (context, ref, _) {
                      ref.watch(industryEpsProvider);
                      return const SizedBox();
                    },
                  )
                : const SizedBox(),
          ),
        ),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    );

    // 模擬畫面進入:主動載入一次
    await container.read(industryEpsProvider.notifier).loadData();
    verify(() => mock.getIndustryEps()).called(1);

    // 畫面開著時 bump → 自動 reload(這是 M6 follow-up 的正當行為,釘住)
    container.read(dataUpdateEpochProvider.notifier).bump();
    await tester.pump();
    verify(() => mock.getIndustryEps()).called(1);

    // 畫面關閉(listener 移除)+ keepAlive 窗過期 → provider 應 dispose
    watching.value = false;
    await tester.pump();
    await tester.pump(
      const Duration(minutes: ApiConfig.keepAliveMin, seconds: 5),
    );

    // 之後的每日更新 bump 不得再喚起任何 API 呼叫
    container.read(dataUpdateEpochProvider.notifier).bump();
    await tester.pump();
    verifyNever(() => mock.getIndustryEps());
  });

  testWidgets(
    '🚨 loadData 在途中 dispose:不得拋 UnmountedRefException、不得種假失敗 breadcrumb',
    (tester) async {
      // review 重現(2026-08-29):3 分鐘窗過後 epoch 觸發 loadData、使用者
      // 在 TPEx 請求 in-flight 時離頁 → notifier dispose → post-await 的
      // state= 拋 UnmountedRefException → catch 記「載入失敗」(API 其實
      // 成功)→ catch 內再讀 state 二次拋、逸出成 unhandled。修法=
      // comparison_provider 的 _active guard(epoch 規約 #2 禁的是 listener
      // 內的條件判斷,notifier 自身的早退 guard 是它明文要求的)。
      final mock = _MockTpexClient();
      final gate = Completer<List<TpexIndustryEps>>();
      when(() => mock.getIndustryEps()).thenAnswer((_) => gate.future);

      final watching = ValueNotifier(true);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tpexClientProvider.overrideWithValue(mock),
            databaseProvider.overrideWithValue(db),
          ],
          child: MaterialApp(
            home: ValueListenableBuilder<bool>(
              valueListenable: watching,
              builder: (context, isWatching, _) => isWatching
                  ? Consumer(
                      builder: (context, ref, _) {
                        ref.watch(industryEpsProvider);
                        return const SizedBox();
                      },
                    )
                  : const SizedBox(),
            ),
          ),
        ),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );

      // 啟動 loadData(卡在 gate 上),隨即離頁並讓 keepAlive 窗過期
      final logs = <String>[];
      final pending = runZoned(
        () => container.read(industryEpsProvider.notifier).loadData(),
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => logs.add(line),
        ),
      );
      watching.value = false;
      await tester.pump();
      await tester.pump(
        const Duration(minutes: ApiConfig.keepAliveMin, seconds: 5),
      );

      // 請求此刻才完成——notifier 已 dispose
      gate.complete(const []);
      await pending;
      await tester.pump();

      expect(
        tester.takeException(),
        isNull,
        reason: 'dispose 後的 state 寫入必須早退,不得逸出 UnmountedRefException',
      );
      expect(logs.where((l) => l.contains('失敗')), isEmpty);
    },
  );

  testWidgets('🚨 loadData 在途中 dispose 且 API 失敗:catch 也必須先 guard', (
    tester,
  ) async {
    // 對稱情境:真 API 錯誤落在 dispose 之後——catch 若不 guard,會記
    // 一筆與畫面無關的失敗、且 state 寫入照樣 throw 逸出。
    final mock = _MockTpexClient();
    final gate = Completer<List<TpexIndustryEps>>();
    when(() => mock.getIndustryEps()).thenAnswer((_) => gate.future);

    final watching = ValueNotifier(true);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tpexClientProvider.overrideWithValue(mock),
          databaseProvider.overrideWithValue(db),
        ],
        child: MaterialApp(
          home: ValueListenableBuilder<bool>(
            valueListenable: watching,
            builder: (context, isWatching, _) => isWatching
                ? Consumer(
                    builder: (context, ref, _) {
                      ref.watch(industryEpsProvider);
                      return const SizedBox();
                    },
                  )
                : const SizedBox(),
          ),
        ),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    );

    final logs = <String>[];
    final pending = runZoned(
      () => container.read(industryEpsProvider.notifier).loadData(),
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => logs.add(line),
      ),
    );
    watching.value = false;
    await tester.pump();
    await tester.pump(
      const Duration(minutes: ApiConfig.keepAliveMin, seconds: 5),
    );

    gate.completeError(StateError('API down'));
    await pending;
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(logs.where((l) => l.contains('失敗')), isEmpty);
  });

  testWidgets('keepAlive 窗內返回畫面沿用快取,不重打 API', (tester) async {
    final mock = _MockTpexClient();
    when(() => mock.getIndustryEps()).thenAnswer(
      (_) async => const [
        TpexIndustryEps(
          symbol: '6488',
          companyName: '環球晶',
          industry: '半導體',
          eps: 10.5,
          year: 2026,
          quarter: 2,
          revenue: 0,
          operatingProfit: 0,
          netIncome: 0,
        ),
      ],
    );
    final watching = ValueNotifier(true);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tpexClientProvider.overrideWithValue(mock),
          databaseProvider.overrideWithValue(db),
        ],
        child: MaterialApp(
          home: ValueListenableBuilder<bool>(
            valueListenable: watching,
            builder: (context, isWatching, _) => isWatching
                ? Consumer(
                    builder: (context, ref, _) {
                      ref.watch(industryEpsProvider);
                      return const SizedBox();
                    },
                  )
                : const SizedBox(),
          ),
        ),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    );
    await container.read(industryEpsProvider.notifier).loadData();

    // 離開畫面 30 秒後回來(窗內)——資料還在,不需重載
    watching.value = false;
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));
    watching.value = true;
    await tester.pump();

    expect(
      container.read(industryEpsProvider).allData,
      isNotEmpty,
      reason: '3 分鐘 keepAlive 窗內返回應沿用快取(與 stock_detail 同一樣板)',
    );
    verify(() => mock.getIndustryEps()).called(1);
  });

  test('重新載入時簡稱跟著更新；那次讀不到股票清單就留著上次的', () async {
    final mock = _MockTpexClient();
    when(() => mock.getIndustryEps()).thenAnswer(
      (_) async => const [
        TpexIndustryEps(
          symbol: '3105',
          companyName: '穩懋半導體股份有限公司',
          industry: '半導體業',
          eps: 3.56,
          year: 2026,
          quarter: 3,
          revenue: 0,
          operatingProfit: 0,
          netIncome: 0,
        ),
      ],
    );
    final container = ProviderContainer(
      overrides: [
        tpexClientProvider.overrideWithValue(mock),
        databaseProvider.overrideWithValue(db),
      ],
    );
    addTearDown(container.dispose);
    container.listen(industryEpsProvider, (_, _) {});

    Future<Map<String, String>> reload() async {
      await container.read(industryEpsProvider.notifier).loadData();
      expect(container.read(industryEpsProvider).error, isNull);
      expect(container.read(industryEpsProvider).allData, hasLength(1));
      return container.read(industryEpsProvider).stockNames;
    }

    Future<void> setName(String name) => db.upsertStocks([
      StockMasterCompanion.insert(symbol: '3105', name: name, market: 'TPEx'),
    ]);

    await setName('穩懋');
    expect(await reload(), {'3105': '穩懋'});
    await setName('新穩懋');
    expect(await reload(), {'3105': '新穩懋'});
    await setName('沒讀到的名字');
    await db.customStatement('ALTER TABLE stock_master RENAME TO gone');
    expect(await reload(), {'3105': '新穩懋'});
  });
}
