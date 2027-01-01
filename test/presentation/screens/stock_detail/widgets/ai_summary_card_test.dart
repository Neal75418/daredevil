import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/presentation/providers/live_price_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/stock_detail_provider.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/ai_summary_card.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';

import '../../../../helpers/provider_test_helpers.dart';
import '../../../../helpers/widget_test_helpers.dart';

// ==========================================
// Fake Notifier
// ==========================================

class FakeStockDetailNotifier extends StockDetailNotifier {
  FakeStockDetailNotifier(super.symbol);

  StockDetailState initialState = const StockDetailState();

  @override
  StockDetailState build() => initialState;

  @override
  Future<void> loadInsiderData() async {}

  @override
  Future<void> loadData() async {}
}

class _FakeSettings extends SettingsNotifier {
  _FakeSettings({required this.summaryExpanded});

  final bool summaryExpanded;

  @override
  SettingsState build() =>
      SettingsState(showROCYear: false, summaryExpanded: summaryExpanded);

  @override
  void setSummaryExpanded(bool value) =>
      state = state.copyWith(summaryExpanded: value);
}

// ==========================================
// Tests
// ==========================================

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  void widenViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(5000, 8000);
    addTearDown(() => tester.view.resetPhysicalSize());
  }

  late StockDetailState testState;

  /// [basis]：頁頭價格的日期（卡片的資料日期跟它不同才標）
  /// [expanded]：預設展開，內容才看得到（使用者的預設是收合）
  Widget buildTestWidget(
    StockDetailState state, {
    Brightness brightness = Brightness.light,
    DateTime? basis,
    bool expanded = true,
  }) {
    testState = state;
    return buildProviderTestApp(
      // 個股頁放在捲動區裡，高度由內容決定
      const SingleChildScrollView(child: AiSummaryCard(symbol: '2330')),
      overrides: [
        stockDetailProvider.overrideWith2((symbol) {
          final n = FakeStockDetailNotifier(symbol);
          n.initialState = testState;
          return n;
        }),
        primaryRuleAccuracySummaryProvider.overrideWith(
          (ref, symbol) async => null,
        ),
        settingsProvider.overrideWith(
          () => _FakeSettings(summaryExpanded: expanded),
        ),
        stockDetailAsOfBasisProvider.overrideWith((ref, symbol) => basis),
      ],
      brightness: brightness,
    );
  }

  const bullishSummary = StockSummary(
    overallLines: ['Strong bullish trend detected', 'Score 72 of 100'],
    keySignals: ['Volume breakout', 'Golden cross'],
    riskFactors: ['High valuation'],
    supportingData: ['Foreign net buy 5 days'],
    sentiment: SummarySentiment.bullish,
    confidence: AnalysisConfidence.high,
    confluenceCount: 3,
  );

  const bearishSummary = StockSummary(
    overallLines: ['Bearish reversal expected'],
    sentiment: SummarySentiment.bearish,
    confidence: AnalysisConfidence.low,
  );

  const neutralSummary = StockSummary(
    overallLines: ['Sideways consolidation'],
    sentiment: SummarySentiment.neutral,
    confidence: AnalysisConfidence.medium,
    hasConflict: true,
  );

  String cardSemanticsLabel(WidgetTester tester) => tester
      .widget<Semantics>(
        find
            .descendant(
              of: find.byType(AiSummaryCard),
              matching: find.byType(Semantics),
            )
            .first,
      )
      .properties
      .label!;

  bool isBulletDot(Widget w) =>
      w is Container &&
      w.decoration is BoxDecoration &&
      (w.decoration! as BoxDecoration).shape == BoxShape.circle;

  /// [line] 那一個條列項的圓點
  Finder bulletDotOf(String line) => find.descendant(
    of: find.ancestor(of: find.text(line), matching: find.byType(Row)).first,
    matching: find.byWidgetPredicate(isBulletDot),
  );

  Color bulletDotColorOf(WidgetTester tester, String line) {
    final dot = tester.widget<Container>(bulletDotOf(line));
    return (dot.decoration! as BoxDecoration).color!;
  }

  group('AiSummaryCard', () {
    testWidgets('shows shimmer skeleton when aiSummary is null', (
      tester,
    ) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget(const StockDetailState()));
      await tester.pump();

      // Shimmer containers should be present
      expect(find.byType(AiSummaryCard), findsOneWidget);
      // No overall assessment text
      expect(find.text('Strong bullish trend detected'), findsNothing);
    });

    testWidgets('shows overall assessment text', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        aiSummary: bullishSummary,
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump();

      expect(find.text('Strong bullish trend detected'), findsOneWidget);
    });

    testWidgets('shows key signals section', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        aiSummary: bullishSummary,
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump();

      expect(find.text('Volume breakout'), findsOneWidget);
      expect(find.text('Golden cross'), findsOneWidget);
    });

    testWidgets('shows risk factors section', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        aiSummary: bullishSummary,
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump();

      expect(find.text('High valuation'), findsOneWidget);
    });

    testWidgets('shows supporting data section', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        aiSummary: bullishSummary,
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump();

      expect(find.text('Foreign net buy 5 days'), findsOneWidget);
    });

    testWidgets('hides sections when summary has no signals/risks', (
      tester,
    ) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        aiSummary: bearishSummary,
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump();

      expect(find.text('Bearish reversal expected'), findsOneWidget);
      // No bullet items for signals or risks
      expect(find.text('Volume breakout'), findsNothing);
    });

    // 摘要是規則模板算出來的，不是語言模型寫的：不用 ✦（auto_awesome）
    testWidgets('🚨 標題圖示是 Icons.rule，不用 auto_awesome', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        aiSummary: bullishSummary,
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump();

      expect(find.byIcon(Icons.rule), findsOneWidget);
      expect(find.byIcon(Icons.auto_awesome), findsNothing);
    });

    // 訊號強度條已移除（2026-07-26）。四個獨立理由：
    //
    // 1. 與 confidence 徽章同軸重複——_calculateStrength 的五個加項中，
    //    hasSignals／hasSupportingData 幾乎恆真、hasConflict 罕見、
    //    confluenceCount 在 156 檔中有 149 檔為 0，於是 95.5% 的股票條長
    //    就是 confBase + 0.20，是三級徽章的算術改寫。
    // 2. 假精度——實際只有 5 種可達值 {20,30,44,60,70}，90.4% 擠在兩格，
    //    卻渲染成連續進度條並標出精確百分比。
    // 3. 九成塗警示色——_getStrengthColor 的 [0.4,0.7) 區間是 warningColor，
    //    44 與 60 都落在裡面。對每檔股票都出現的警示會訓練使用者忽略警示
    //    （與 missing_domains_test 記錄的假「資料缺漏」是同一個病）。
    // 4. 挪用股價專屬色——≥0.7 走 AppTheme.upColor，而台股紅＝漲。一檔
    //    偏空但佐證充足的股票會拿到紅色條。CLAUDE.md 的「紅綠專屬股價」
    //    在此被違反，且 semantic_colors_test 守的是色值與對比、不守用途。
    //
    // 移除不損失資訊：條長唯一獨立於徽章的輸入是匯流，而有匯流時匯流句
    // 列在關鍵訊號／風險提示。
    testWidgets('🚨 不再渲染訊號強度條（與 confidence 徽章同軸且色彩誤導）', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        aiSummary: bullishSummary,
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump();

      expect(find.byIcon(Icons.signal_cellular_alt), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('shows action chips', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        aiSummary: bullishSummary,
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump();

      expect(find.byIcon(Icons.notifications_outlined), findsOneWidget);
      expect(find.byIcon(Icons.compare_arrows), findsOneWidget);
    });

    testWidgets('bearish sentiment renders correctly', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        aiSummary: bearishSummary,
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump();

      expect(find.text('Bearish reversal expected'), findsOneWidget);
    });

    testWidgets('neutral sentiment renders correctly', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        aiSummary: neutralSummary,
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump();

      expect(find.text('Sideways consolidation'), findsOneWidget);
    });

    testWidgets('collapse toggle hides content', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        aiSummary: bullishSummary,
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump();

      // Content is visible initially
      expect(find.text('Strong bullish trend detected'), findsOneWidget);

      // Tap header to collapse
      await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
      await tester.pumpAndSettle();

      // Arrow should change to down
      expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
      expect(find.text('Strong bullish trend detected'), findsNothing);
    });

    testWidgets('🚨 收合時：標題、總評徽章還在，點一下展開', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        aiSummary: bullishSummary,
      );
      await tester.pumpWidget(buildTestWidget(state, expanded: false));
      await tester.pump();

      expect(find.text('summary.title'), findsOneWidget);
      expect(find.text('summary.sentimentBullish'), findsOneWidget);
      expect(find.text('Strong bullish trend detected'), findsNothing);
      expect(
        cardSemanticsLabel(tester),
        contains('Strong bullish trend detected'),
        reason: '報讀仍念得到總評',
      );

      await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
      await tester.pumpAndSettle();
      expect(find.text('Strong bullish trend detected'), findsOneWidget);
    });

    testWidgets('🚨 收合時：載入中的佔位跟載完一樣高，畫面不跳', (tester) async {
      widenViewport(tester);
      double cardHeight() => tester.getSize(find.byType(Card)).height;

      await tester.pumpWidget(
        buildTestWidget(const StockDetailState(), expanded: false),
      );
      await tester.pump();
      final loading = cardHeight();

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        buildTestWidget(
          const StockDetailState().copyWith(aiSummary: bullishSummary),
          expanded: false,
        ),
      );
      await tester.pump();

      expect(loading, closeTo(cardHeight(), 1));
    });

    testWidgets('renders in dark mode', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        aiSummary: bullishSummary,
      );
      await tester.pumpWidget(
        buildTestWidget(state, brightness: Brightness.dark),
      );
      await tester.pump();

      expect(find.text('Strong bullish trend detected'), findsOneWidget);
    });
  });

  // 總評不接成一段：每個片段一行，跟下面三組同一種條列
  group('總評逐行條列', () {
    Future<void> pumpCard(WidgetTester tester, StockSummary summary) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(const StockDetailState().copyWith(aiSummary: summary)),
      );
      await tester.pump();
    }

    double topOf(WidgetTester tester, String text) =>
        tester.getTopLeft(find.text(text)).dy;

    testWidgets('🚨 每一行各自一個文字，照原順序、排在關鍵訊號之上', (tester) async {
      await pumpCard(tester, bullishSummary);

      expect(find.text('Strong bullish trend detected'), findsOneWidget);
      expect(find.text('Score 72 of 100'), findsOneWidget);
      expect(
        topOf(tester, 'Strong bullish trend detected'),
        lessThan(topOf(tester, 'Score 72 of 100')),
      );
      expect(
        topOf(tester, 'Score 72 of 100'),
        lessThan(topOf(tester, 'summary.keySignals')),
      );
    });

    testWidgets('🚨 每一行前面都有圓點（總評 2 行＋訊號 2＋風險 1＋輔助 1）', (tester) async {
      await pumpCard(tester, bullishSummary);

      expect(find.byWidgetPredicate(isBulletDot), findsNWidgets(6));
    });

    testWidgets('只有一行（沒有訊號）也是條列', (tester) async {
      await pumpCard(tester, bearishSummary);

      expect(find.text('Bearish reversal expected'), findsOneWidget);
      expect(find.byWidgetPredicate(isBulletDot), findsOneWidget);
    });

    // 紅／綠留給股價與多空，警示色留給風險；總評是中性的事實
    testWidgets('🚨 總評的圓點用次要文字色，不用訊號的漲跌色', (tester) async {
      await pumpCard(tester, bullishSummary);

      final theme = Theme.of(tester.element(find.byType(AiSummaryCard)));
      final neutralDot = theme.colorScheme.onSurfaceVariant.withValues(
        alpha: 0.7,
      );
      expect(
        bulletDotColorOf(tester, 'Strong bullish trend detected'),
        neutralDot,
      );
      expect(bulletDotColorOf(tester, 'Score 72 of 100'), neutralDot);
      // 對照：關鍵訊號仍是漲色
      expect(
        bulletDotColorOf(tester, 'Volume breakout'),
        AppTheme.upColor.withValues(alpha: 0.7),
      );
    });

    testWidgets('🚨 跟關鍵訊號同一種條列：字的樣式、文字左緣、圓點大小都相同', (tester) async {
      await pumpCard(tester, bullishSummary);

      const overall = 'Score 72 of 100';
      const signal = 'Volume breakout';
      expect(
        tester.widget<Text>(find.text(overall)).style,
        tester.widget<Text>(find.text(signal)).style,
      );
      expect(
        tester.getTopLeft(find.text(overall)).dx,
        tester.getTopLeft(find.text(signal)).dx,
      );
      expect(
        tester.getSize(bulletDotOf(overall)),
        tester.getSize(bulletDotOf(signal)),
      );
    });

    testWidgets('🚨 報讀標籤逐行念總評（行與行之間有停頓）', (tester) async {
      await pumpCard(tester, bullishSummary);

      expect(
        cardSemanticsLabel(tester),
        'summary.title, summary.sentimentBullish, '
        'Strong bullish trend detected, Score 72 of 100, '
        'summary.keySignalsCount, summary.riskFactorsCount',
      );
    });
  });

  // 摘要是分析日（DB 最新價格日）的；頁頭可能是今天的即時報價，或為了對齊法人
  // 退回前一天。兩者不同天時卡片自己標日期
  group('資料日期', () {
    // 撥時間（DeviceTime）時日期跟著走
    final today = DateContext.normalize(DeviceTime.now());
    final dayBefore = today.subtract(const Duration(days: 1));

    StockDetailState stateOn(DateTime? summaryDate) => const StockDetailState()
        .copyWith(aiSummary: bullishSummary, summaryDate: summaryDate);

    Future<void> pumpCard(
      WidgetTester tester, {
      required DateTime? summaryDate,
      required DateTime? basis,
    }) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(stateOn(summaryDate), basis: basis),
      );
      await tester.pump();
    }

    DataAsOf shownAsOf(WidgetTester tester) =>
        tester.widget<DataAsOfLabel>(find.byType(DataAsOfLabel)).asOf;

    String monthDay(DateTime d) => '${d.month}/${d.day}';

    testWidgets('🚨 摘要日比頁頭舊（盤中，頁頭是今天的即時報價）→ 標摘要那天', (tester) async {
      await pumpCard(tester, summaryDate: dayBefore, basis: today);

      expect(shownAsOf(tester).kind, DataAsOfKind.daily);
      expect(shownAsOf(tester).dateText, endsWith(monthDay(dayBefore)));
    });

    testWidgets('摘要日比頁頭新（頁頭退回前一天）→ 也標摘要那天', (tester) async {
      await pumpCard(tester, summaryDate: today, basis: dayBefore);

      expect(shownAsOf(tester).dateText, endsWith(monthDay(today)));
    });

    testWidgets('🚨 同一天 → 不標', (tester) async {
      await pumpCard(tester, summaryDate: today, basis: today);

      expect(find.byType(DataAsOfLabel), findsNothing);
      expect(cardSemanticsLabel(tester), isNot(contains('dataAsOf')));
    });

    testWidgets('沒有摘要日 → 不標', (tester) async {
      await pumpCard(tester, summaryDate: null, basis: today);

      expect(find.byType(DataAsOfLabel), findsNothing);
    });

    testWidgets('收合後日期還在（標在標題列，不在可收合的內容裡）', (tester) async {
      await pumpCard(tester, summaryDate: dayBefore, basis: today);

      await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
      await tester.pumpAndSettle();

      expect(find.text('Strong bullish trend detected'), findsNothing);
      expect(find.byType(DataAsOfLabel), findsOneWidget);
    });

    testWidgets('報讀標籤緊接在標題後念出資料日期', (tester) async {
      await pumpCard(tester, summaryDate: dayBefore, basis: today);

      expect(
        cardSemanticsLabel(tester),
        startsWith('summary.title, dataAsOf.daily, '),
      );
    });
  });
}
