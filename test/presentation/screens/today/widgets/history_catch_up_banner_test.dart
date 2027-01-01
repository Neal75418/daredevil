// 補過去資料的進度：每個狀態說什麼、給什麼按鈕；手機寬度放得下。
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/domain/services/update/history_catch_up.dart';
import 'package:daredevil/presentation/providers/history_catch_up_provider.dart';
import 'package:daredevil/presentation/screens/today/widgets/history_catch_up_banner.dart';

import '../../../../helpers/provider_test_helpers.dart';
import '../../../../helpers/widget_test_helpers.dart';

HistoryCatchUpWork _work(int remaining) => HistoryCatchUpWork({
  for (final stage in HistoryCatchUpStage.values)
    stage: (remaining: remaining, total: 100),
});

void main() {
  setUpAll(setupTestLocalization);

  final calls = <String>[];
  setUp(calls.clear);

  Future<void> pump(
    WidgetTester tester,
    HistoryCatchUpState state, {
    bool english = false,
  }) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      buildProviderTestApp(
        Align(
          alignment: Alignment.topCenter,
          child: HistoryCatchUpBanner(
            state: state,
            onPause: () => calls.add('pause'),
            onStart: () => calls.add('start'),
          ),
        ),
        zhTranslations: !english,
        enTranslations: english,
      ),
    );
    await tester.pump();
  }

  HistoryCatchUpState running({
    HistoryCatchUpStage? stage,
    DateTime? day,
    int remaining = 60,
  }) => HistoryCatchUpState(
    phase: HistoryCatchUpPhase.running,
    checked: true,
    work: _work(remaining),
    stage: stage,
    day: day,
  );

  double progress(WidgetTester tester) => tester
      .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
      .value!;

  testWidgets('正在補：說補到哪一天、還要多久，可以暫停', (tester) async {
    await pump(
      tester,
      running(stage: HistoryCatchUpStage.prices, day: DateTime(2026, 3, 2)),
    );
    expect(find.text('正在補過去的行情，補到 2026/03/02'), findsOneWidget);
    final minutes = _work(60).timeLeft.inMinutes;
    expect(minutes, greaterThan(1));
    expect(find.textContaining('還要約 $minutes 分鐘'), findsOneWidget);
    expect(progress(tester), closeTo(0.4, 0.001));

    await tester.tap(find.text('暫停'));
    expect(calls, ['pause']);
  });

  testWidgets('剩不到一分鐘也說 1 分鐘', (tester) async {
    await pump(tester, running(remaining: 0));
    expect(find.textContaining('還要約 1 分鐘'), findsOneWidget);
  });

  for (final (stage, title) in [
    (null, '正在補過去的資料'),
    (HistoryCatchUpStage.prices, '正在補過去的資料'),
    (HistoryCatchUpStage.recentDividends, '正在補過去的除權息'),
    (HistoryCatchUpStage.revenue, '正在補過去的月營收'),
    (HistoryCatchUpStage.financials, '正在補過去的財報'),
    (HistoryCatchUpStage.indices, '正在補過去的大盤指數'),
    (HistoryCatchUpStage.dividends, '正在補過去的除權息'),
  ]) {
    testWidgets('${stage?.name ?? '還沒開始'}（沒有日期）：$title', (tester) async {
      await pump(tester, running(stage: stage));
      expect(find.text(title), findsOneWidget);
    });
  }

  testWidgets('補的是評分用不到的：不再說有些訊號還不會出現', (tester) async {
    for (final stage in [null, HistoryCatchUpStage.financials]) {
      await pump(tester, running(stage: stage));
      expect(find.textContaining('有些訊號還不會出現'), findsOneWidget);
    }
    await pump(tester, running(stage: HistoryCatchUpStage.indices));
    expect(find.textContaining('有些訊號還不會出現'), findsNothing);
  });

  // 手機切走後 App 會被凍結
  testWidgets(
    '手機要讓 App 開著，電腦可以照常使用',
    (tester) async {
      await pump(tester, running());
      final isPhone =
          defaultTargetPlatform != TargetPlatform.macOS &&
          defaultTargetPlatform != TargetPlatform.windows;
      expect(
        find.textContaining('請讓 App 開著'),
        isPhone ? findsOneWidget : findsNothing,
      );
      expect(
        find.textContaining('可以照常使用'),
        isPhone ? findsNothing : findsOneWidget,
      );
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets('暫停中：看得到停在哪，可以繼續', (tester) async {
    await pump(
      tester,
      HistoryCatchUpState(
        phase: HistoryCatchUpPhase.paused,
        checked: true,
        work: _work(60),
      ),
    );
    expect(find.text('已暫停補過去的資料'), findsOneWidget);
    expect(progress(tester), closeTo(0.4, 0.001));
    await tester.tap(find.text('繼續'));
    expect(calls, ['start']);
  });

  testWidgets('行動網路：說要用多少流量，同意才下載', (tester) async {
    await pump(
      tester,
      HistoryCatchUpState(
        phase: HistoryCatchUpPhase.mobileData,
        checked: true,
        work: _work(60),
      ),
    );
    expect(
      find.text('還有約 ${_work(60).megabytesLeft} MB 過去的資料要下載'),
      findsOneWidget,
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.tap(find.text('現在下載'));
    expect(calls, ['start']);
  });

  testWidgets('來源被擋：說多久後再試，沒有按鈕', (tester) async {
    await pump(
      tester,
      HistoryCatchUpState(
        phase: HistoryCatchUpPhase.retrying,
        checked: true,
        work: _work(60),
      ),
    );
    expect(
      find.textContaining('${ApiConfig.historyCatchUpRetryMinutes} 分鐘後'),
      findsOneWidget,
    );
    expect(find.byType(TextButton), findsNothing);
  });

  testWidgets('沒有網路：接上會自己繼續，沒有按鈕', (tester) async {
    await pump(
      tester,
      HistoryCatchUpState(
        phase: HistoryCatchUpPhase.offline,
        checked: true,
        work: _work(60),
      ),
    );
    expect(find.text('連上後會自動接著補。'), findsOneWidget);
    expect(find.byType(TextButton), findsNothing);
  });

  testWidgets('補不到：可以再試一次', (tester) async {
    await pump(
      tester,
      HistoryCatchUpState(
        phase: HistoryCatchUpPhase.gaveUp,
        checked: true,
        work: _work(60),
      ),
    );
    expect(find.text('有些過去的資料暫時補不到'), findsOneWidget);
    await tester.tap(find.text('再試一次'));
    expect(calls, ['start']);
  });

  for (final phase in HistoryCatchUpPhase.values) {
    testWidgets('英文的 ${phase.name}：手機寬度不溢位、沒有漏翻', (tester) async {
      await pump(
        tester,
        HistoryCatchUpState(phase: phase, checked: true, work: _work(60)),
        english: true,
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining('today.'), findsNothing);
    });
  }
}
