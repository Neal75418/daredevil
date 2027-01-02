// 分數寫明算的是哪些規則、哪一套權重：同一檔在今日訊號是那個分頁的規則，在
// 掃描、自選與個股頁是全部規則。真實翻譯寫入全域 Localization.instance、會污染
// 同檔其他測試，故獨立成檔
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/scoring_mode.dart';
import 'package:daredevil/presentation/providers/comparison_provider.dart';
import 'package:daredevil/presentation/screens/comparison/widgets/comparison_table.dart';
import 'package:daredevil/presentation/screens/today/widgets/signal_card_guide_sheet.dart';
import 'package:daredevil/presentation/widgets/stock_preview_sheet.dart';

import '../../helpers/analysis_data_generators.dart';
import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async => setupTestLocalization());

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    required bool english,
    double width = 900,
  }) async {
    tester.view
      ..physicalSize = Size(width, 3000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      buildProviderTestApp(
        child,
        zhTranslations: !english,
        enTranslations: english,
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final (english, mode, label) in [
    (false, null, '全部規則總分（60日）'),
    (false, ScoringMode.momentumEntry, '起漲候選規則總分'),
    (false, ScoringMode.strengthObserve, '強勢觀察規則總分'),
    (true, null, 'All rules total (60D)'),
    (true, ScoringMode.momentumEntry, 'Early Trend rules total'),
    (true, ScoringMode.strengthObserve, 'Strong rules total'),
  ]) {
    testWidgets('🚨 長按預覽：分數前面寫「$label」，朗讀也念', (tester) async {
      await pump(
        tester,
        StockPreviewSheet(
          data: StockPreviewData(symbol: '2610', score: 43, scoreMode: mode),
        ),
        english: english,
      );

      expect(find.text('43'), findsOneWidget, reason: '前提：分數有畫出來');
      expect(find.text(label), findsOneWidget);
      expect(
        tester
            .widget<Semantics>(
              find
                  .descendant(
                    of: find.byType(StockPreviewSheet),
                    matching: find.byType(Semantics),
                  )
                  .first,
            )
            .properties
            .label,
        contains(label),
      );
    });
  }

  for (final (english, mode, label) in [
    (false, null, '全部規則總分（60日）'),
    (true, ScoringMode.momentumEntry, 'Early Trend rules total'),
  ]) {
    testWidgets('🚨 窄手機加系統大字級：「$label」折行，分數不被擠出右邊', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(
        tester,
        StockPreviewSheet(
          data: StockPreviewData(symbol: '2610', score: 43, scoreMode: mode),
        ),
        english: english,
        width: 320,
      );

      expect(tester.getRect(find.text('43')).right, lessThanOrEqualTo(320));
      expect(tester.takeException(), isNull);
    });
  }

  for (final (english, texts) in [
    (false, ['只加總這個分頁的規則', '掃描、自選頁的卡片是全部規則的總分（60日）', '60日、5日兩個總分都寫']),
    (
      true,
      [
        'adds up only the rules of this tab',
        'total of all rules (60D)',
        'both the 60D and 5D totals',
      ],
    ),
  ]) {
    testWidgets('🚨 ${english ? '英文' : '中文'}：今日訊號的說明寫為什麼跟其他頁的分數不同', (
      tester,
    ) async {
      await pump(tester, const SignalCardGuideSheet(), english: english);

      for (final text in texts) {
        expect(find.textContaining(text), findsOneWidget, reason: text);
      }
    });
  }

  for (final (english, label) in [(false, '總分 (5日)'), (true, 'Total (5D)')]) {
    testWidgets('比較頁的表格寫「$label」', (tester) async {
      final state = ComparisonState(
        symbols: const ['1111', '2222'],
        analysesMap: {
          '1111': createTestAnalysis(symbol: '1111', score: 57),
          '2222': createTestAnalysis(symbol: '2222', score: 12),
        },
      );
      await pump(
        tester,
        SingleChildScrollView(child: ComparisonTable(state: state)),
        english: english,
      );
      expect(find.text('57'), findsOneWidget, reason: '前提：分數那一列有畫出來');
      expect(find.text(label), findsOneWidget);
    });
  }
}
