import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/providers/stock_detail_provider.dart';
import 'package:daredevil/presentation/mappers/lots_format.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/insider_tab.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';
import 'package:daredevil/presentation/widgets/metric_card.dart';
import 'package:daredevil/presentation/widgets/section_header.dart';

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

// ==========================================
// Test Helpers
// ==========================================

InsiderHoldingEntry createHolding({
  String symbol = '2330',
  required DateTime date,
  double? insiderRatio,
  double? pledgeRatio,
  double? directorShares,
  double? supervisorShares,
  double? managerShares,
  int dataYear = 2026,
  int dataMonth = 1,
  double? sharesChange,
  double? sharesIssued = 1000000,
}) {
  return InsiderHoldingEntry(
    symbol: symbol,
    dataYear: dataYear,
    dataMonth: dataMonth,
    date: date,
    insiderRatio: insiderRatio,
    pledgeRatio: pledgeRatio,
    sharesChange: sharesChange,
    sharesIssued: sharesIssued,
  );
}

// ==========================================
// Tests
// ==========================================

void main() {
  // 沒載翻譯時測試 App 的語系
  const testLocale = Locale('en', 'US');

  setUpAll(() async {
    await setupTestLocalization();
  });

  void widenViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(5000, 8000);
    addTearDown(() => tester.view.resetPhysicalSize());
  }

  late StockDetailState testState;

  Widget buildTestWidget(
    StockDetailState state, {
    Brightness brightness = Brightness.light,
  }) {
    testState = state;
    return buildProviderTestApp(
      const InsiderTab(symbol: '2330'),
      overrides: [
        stockDetailProvider.overrideWith2((symbol) {
          final n = FakeStockDetailNotifier(symbol);
          n.initialState = testState;
          return n;
        }),
      ],
      brightness: brightness,
    );
  }

  // 資料月份 2026/02、2026/01、2025/12，出表日期是下個月 16 號
  final holdings = [
    createHolding(
      dataYear: 2026,
      dataMonth: 2,
      date: DateTime(2026, 3, 16),
      insiderRatio: 25.0,
      pledgeRatio: 10.0,
      sharesChange: 30000,
    ),
    createHolding(
      dataYear: 2026,
      dataMonth: 1,
      date: DateTime(2026, 2, 16),
      insiderRatio: 23.5,
      pledgeRatio: 10.0,
      sharesChange: -5000,
    ),
    createHolding(
      dataYear: 2025,
      dataMonth: 12,
      date: DateTime(2026, 1, 16),
      insiderRatio: 24.0,
      pledgeRatio: 9.0,
    ),
  ];

  group('InsiderTab', () {
    testWidgets('shows loading state', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(isLoadingInsider: true);
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      // 轉讓申報區段 + 持股歷史區段各一個 loading indicator
      expect(find.byType(CircularProgressIndicator), findsNWidgets(2));
    });

    testWidgets('shows empty state when no insider history', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget(const StockDetailState()));
      await tester.pump(const Duration(seconds: 1));

      // Empty state with message
      expect(find.byType(InsiderTab), findsOneWidget);
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('shows section header', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget(const StockDetailState()));
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(SectionHeader), findsOneWidget);
      expect(find.byIcon(Icons.history), findsOneWidget);
    });

    testWidgets('shows metrics row with 3 metric cards', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(insiderHistory: holdings);
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(MetricCard), findsNWidgets(3));
    });

    // 清單放得下 12 個月
    for (final (months, shown) in [(0, false), (3, true), (12, false)]) {
      testWidgets('有 $months 個月的持股：${shown ? '說明' : '不說明'}過去的月份會逐月累積', (
        tester,
      ) async {
        widenViewport(tester);
        final state = const StockDetailState().copyWith(
          insiderError: months == 0 ? 'x' : null,
          insiderHistory: [
            for (var i = 0; i < months; i++)
              createHolding(date: DateTime(2026, 3 - i, 16), insiderRatio: 25),
          ],
        );
        await tester.pumpWidget(buildTestWidget(state));
        await tester.pump(const Duration(seconds: 1));

        expect(
          find.text('stockDetail.insiderHistoryAccumulating'),
          shown ? findsOneWidget : findsNothing,
        );
      });
    }

    testWidgets('displays insider ratio value', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(insiderHistory: holdings);
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('25.0%'), findsAtLeastNWidgets(1));
    });

    testWidgets('displays pledge ratio value', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(insiderHistory: holdings);
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('10.0%'), findsAtLeastNWidgets(1));
    });

    testWidgets('指標卡顯示最新一列的股數增減，不是持股比例相減', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(insiderHistory: holdings);
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      expect(
        find.descendant(
          of: find.byType(MetricCard),
          matching: find.text(
            formatSharesAsLots(30000, testLocale, signed: true),
          ),
        ),
        findsOneWidget,
      );
      // 比例相減是 25.0 − 23.5 = +1.50%
      expect(find.text('+1.50%'), findsNothing);
    });

    testWidgets('指標卡與變化欄照畫面語系分級（en：K，不是中文的千／萬）', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        insiderHistory: [
          createHolding(
            dataYear: 2026,
            dataMonth: 2,
            date: DateTime(2026, 3, 16),
            insiderRatio: 25.0,
            sharesChange: 5505803,
          ),
          createHolding(
            dataYear: 2026,
            dataMonth: 1,
            date: DateTime(2026, 2, 16),
            insiderRatio: 24.0,
            sharesChange: -12345678,
          ),
        ],
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      final latest = formatSharesAsLots(5505803, testLocale, signed: true);
      final previous = formatSharesAsLots(-12345678, testLocale, signed: true);
      expect(latest, startsWith('+5.5K'));
      expect(previous, startsWith('-12.3K'));
      expect(
        find.descendant(
          of: find.byType(MetricCard),
          matching: find.text(latest),
        ),
        findsOneWidget,
      );
      // 上一列只出現在持股歷史表
      expect(find.text(previous), findsOneWidget);
    });

    testWidgets('最新一列的增減是空值 → 指標卡與表格那一格都顯示 -', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        insiderHistory: [
          createHolding(
            dataYear: 2026,
            dataMonth: 2,
            date: DateTime(2026, 3, 16),
            insiderRatio: 25.0,
            pledgeRatio: 10.0,
          ),
          createHolding(
            dataYear: 2026,
            dataMonth: 1,
            date: DateTime(2026, 2, 16),
            insiderRatio: 23.5,
            pledgeRatio: 10.0,
            sharesChange: 1000,
          ),
        ],
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      expect(
        find.descendant(of: find.byType(MetricCard), matching: find.text('-')),
        findsOneWidget,
      );
      // 持股歷史表最新那一列（2026/02）的變化欄
      final latestRow = find
          .ancestor(of: find.text('115/02'), matching: find.byType(Row))
          .first;
      expect(
        find.descendant(of: latestRow, matching: find.text('-')),
        findsOneWidget,
      );
    });

    testWidgets('shows dash when no data', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        insiderHistory: [createHolding(date: DateTime(2026, 2))],
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      // Metric cards should show "-" for null values
      expect(find.text('-'), findsAtLeastNWidgets(1));
    });

    testWidgets('shows insider table with data rows', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(insiderHistory: holdings);
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(Card), findsAtLeastNWidgets(1));
      // 月份欄是資料月份，不是出表月份
      expect(find.text('115/02'), findsOneWidget);
      expect(find.text('115/01'), findsOneWidget);
      expect(find.text('114/12'), findsOneWidget);
      expect(find.text('115/03'), findsNothing);
    });

    testWidgets('表格月份用資料月份：出表 2026/03/16、資料月 2026/02', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        insiderHistory: [
          createHolding(
            dataYear: 2026,
            dataMonth: 2,
            date: DateTime(2026, 3, 16),
            insiderRatio: 25.0,
          ),
        ],
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('115/02'), findsOneWidget);
      expect(find.text('115/03'), findsNothing);
    });

    // 最新一列 +5,000 股（指標卡顯示它），上一列是要驗的那一格
    List<InsiderHoldingEntry> withPreviousChange(
      double change, {
      double sharesIssued = 1000000,
    }) => [
      createHolding(
        dataYear: 2026,
        dataMonth: 2,
        date: DateTime(2026, 3, 16),
        insiderRatio: 25.0,
        sharesChange: 5000,
      ),
      createHolding(
        dataYear: 2026,
        dataMonth: 1,
        date: DateTime(2026, 2, 16),
        insiderRatio: 24.0,
        sharesChange: change,
        sharesIssued: sharesIssued,
      ),
    ];

    // 變化欄的徽章底色（Text 外面那層 Container）
    Color? badgeColor(WidgetTester tester, Finder text) {
      final box = tester.widget<Container>(
        find.ancestor(of: text, matching: find.byType(Container)).first,
      );
      return (box.decoration as BoxDecoration?)?.color;
    }

    testWidgets('變化欄：10,000 股／發行 1,000,000 股（1 個百分點）→ 粗體', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        insiderHistory: withPreviousChange(10000),
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      final text = find.text(
        formatSharesAsLots(10000, testLocale, signed: true),
      );
      expect(tester.widget<Text>(text).style?.fontWeight, FontWeight.bold);
      expect(badgeColor(tester, text), isNot(Colors.transparent));
    });

    testWidgets('變化欄：−10,000 股（減持 1 個百分點）→ 粗體、有底色', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        insiderHistory: withPreviousChange(-10000),
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      final text = find.text(
        formatSharesAsLots(-10000, testLocale, signed: true),
      );
      expect(tester.widget<Text>(text).style?.fontWeight, FontWeight.bold);
      expect(badgeColor(tester, text), isNot(Colors.transparent));
    });

    testWidgets('變化欄：10,000 股／發行 2,000,000 股（0.5 個百分點）→ 不粗體', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        insiderHistory: withPreviousChange(10000, sharesIssued: 2000000),
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      final text = find.text(
        formatSharesAsLots(10000, testLocale, signed: true),
      );
      expect(
        tester.widget<Text>(text).style?.fontWeight,
        isNot(FontWeight.bold),
      );
    });

    testWidgets('變化欄：9,999 股 → 不粗體', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        insiderHistory: withPreviousChange(9999),
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      final text = find.text(
        formatSharesAsLots(9999, testLocale, signed: true),
      );
      expect(
        tester.widget<Text>(text).style?.fontWeight,
        isNot(FontWeight.bold),
      );
      expect(badgeColor(tester, text), Colors.transparent);
    });

    testWidgets('high pledge ratio shows warning color', (tester) async {
      widenViewport(tester);
      final state = const StockDetailState().copyWith(
        insiderHistory: [
          createHolding(
            date: DateTime(2026, 2),
            insiderRatio: 15.0,
            pledgeRatio: 75.0, // > 70.0 threshold
          ),
        ],
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('75.0%'), findsAtLeastNWidgets(1));
    });

    testWidgets('持股歷史只列最新 12 個資料月', (tester) async {
      widenViewport(tester);
      // 資料月 2026/01 往前 15 個月（到 2024/11），出表日是下個月 15 號
      final manyHoldings = List.generate(15, (i) {
        final month = DateTime(2026, 1 - i);
        return createHolding(
          dataYear: month.year,
          dataMonth: month.month,
          date: DateTime(month.year, month.month + 1, 15),
          insiderRatio: 20.0 + i * 0.5,
        );
      });
      final state = const StockDetailState().copyWith(
        insiderHistory: manyHoldings,
      );
      await tester.pumpWidget(buildTestWidget(state));
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('115/01'), findsOneWidget);
      expect(find.text('114/02'), findsOneWidget);
      expect(find.text('114/01'), findsNothing);
      expect(find.text('113/11'), findsNothing);
    });
  });

  group('InsiderTab 資料日期', () {
    // 撥時間（DeviceTime）時日期跟著走；與「現在」同一年，標籤不帶年份
    final today = DateContext.normalize(DeviceTime.now());
    final recent = [
      createHolding(date: today, insiderRatio: 25.0, pledgeRatio: 10.0),
      createHolding(
        date: today.subtract(const Duration(days: 5)),
        insiderRatio: 24.0,
        pledgeRatio: 10.0,
      ),
    ];
    final expected = DataAsOf(
      DataAsOfKind.monthlyPublished,
      '${today.month}/${today.day}',
    );
    Finder label() =>
        find.byWidgetPredicate((w) => w is DataAsOfLabel && w.asOf == expected);

    testWidgets('有資料 → 指標卡那一排正上方、靠右標最新一次公布日', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          StockDetailState(chip: ChipAnalysisState(insiderHistory: recent)),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(label(), findsOneWidget);
      final labelRect = tester.getRect(label());
      final firstCard = tester.getRect(find.byType(MetricCard).first);
      final lastCard = tester.getRect(find.byType(MetricCard).last);
      // 在那一排上面、中間沒有別的東西
      expect(labelRect.bottom, lessThanOrEqualTo(firstCard.top));
      expect(
        firstCard.top - labelRect.bottom,
        lessThanOrEqualTo(DesignTokens.spacing8),
      );
      // 靠右：右緣對齊最後一張卡
      expect(labelRect.right, closeTo(lastCard.right, 0.5));
    });

    testWidgets('載入失敗的提示在最上面，標籤在提示下面', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestWidget(
          StockDetailState(
            chip: ChipAnalysisState(insiderHistory: recent),
            insiderError: 'load failed',
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(
        tester.getRect(label()).top,
        greaterThanOrEqualTo(tester.getRect(find.text('load failed')).bottom),
      );
      expect(
        tester.getRect(label()).bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(MetricCard).first).top),
      );
    });

    testWidgets('沒有資料 → 不標', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestWidget(const StockDetailState()));
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(MetricCard), findsNWidgets(3));
      expect(find.byType(DataAsOfLabel), findsNothing);
    });
  });
}
