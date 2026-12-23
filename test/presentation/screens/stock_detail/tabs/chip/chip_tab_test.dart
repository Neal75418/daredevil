import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/providers/live_price_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/stock_detail_provider.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/chip_tab.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/insider_section.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/institutional_section.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/margin_trading_section.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';

import '../../../../../helpers/provider_test_helpers.dart';
import '../../../../../helpers/widget_test_helpers.dart';

class _FakeStockDetail extends StockDetailNotifier {
  _FakeStockDetail(super.symbol, this.initial);
  final StockDetailState initial;

  @override
  StockDetailState build() => initial;

  @override
  Future<void> loadChipData() async {}

  @override
  Future<void> loadData() async {}
}

/// 測試裡可以在執行中改的基準日來源
class _BasisSource extends Notifier<DateTime?> {
  _BasisSource(this.initial);
  final DateTime? initial;

  @override
  DateTime? build() => initial;

  void set(DateTime? value) => state = value;
}

final _basisSource = NotifierProvider<_BasisSource, DateTime?>(
  () => _BasisSource(null),
);

class _FakeSettings extends SettingsNotifier {
  @override
  SettingsState build() => const SettingsState(showROCYear: false);
}

/// 籌碼分頁：頁面的基準日接到各區塊
void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  // 撥時間（DeviceTime）時日期跟著走
  final today = DateContext.normalize(DeviceTime.now());
  final dayBefore = today.subtract(const Duration(days: 1));

  Future<void> pumpTab(
    WidgetTester tester, {
    required DateTime? basis,
    List<InsiderHoldingEntry> recentInsiderHoldings = const [],
    List<InsiderHoldingEntry> insiderHistory = const [],
  }) async {
    // 沒載翻譯時表頭是比中文長的 key 字串，視窗要夠寬才不會假溢位
    tester.view.physicalSize = const Size(5000, 12000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      buildProviderTestApp(
        const ChipTab(symbol: '2330'),
        overrides: [
          stockDetailProvider.overrideWith2(
            (symbol) => _FakeStockDetail(
              symbol,
              StockDetailState(
                chip: ChipAnalysisState(
                  institutionalHistory: [
                    DailyInstitutionalEntry(
                      symbol: '2330',
                      date: today,
                      foreignNet: 500,
                      investmentTrustNet: 200,
                      dealerNet: -100,
                    ),
                  ],
                  marginTradingHistory: [
                    MarginTradingEntry(
                      symbol: '2330',
                      date: dayBefore,
                      marginBalance: 50000,
                      shortBalance: 3000,
                    ),
                  ],
                  recentInsiderHoldings: recentInsiderHoldings,
                  insiderHistory: insiderHistory,
                ),
              ),
            ),
          ),
          settingsProvider.overrideWith(_FakeSettings.new),
          _basisSource.overrideWith(() => _BasisSource(basis)),
          stockDetailAsOfBasisProvider.overrideWith(
            (ref, symbol) => ref.watch(_basisSource),
          ),
        ],
      ),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  Finder labelIn(Type section) => find.descendant(
    of: find.byType(section),
    matching: find.byType(DataAsOfLabel),
  );

  testWidgets('融資比基準日舊 → 融資標日期；法人與基準日同一天 → 法人不標', (tester) async {
    await pumpTab(tester, basis: today);
    expect(labelIn(MarginTradingSection), findsOneWidget);
    expect(
      tester.widget<DataAsOfLabel>(labelIn(MarginTradingSection)).asOf.kind,
      DataAsOfKind.daily,
    );
    expect(labelIn(InstitutionalSection), findsNothing);
  });

  testWidgets('頁面開著時基準日改變 → 標籤跟著出現或消失', (tester) async {
    // 基準日是前一天：法人（今天）標，融資（前一天）不標
    await pumpTab(tester, basis: dayBefore);
    expect(labelIn(InstitutionalSection), findsOneWidget);
    expect(labelIn(MarginTradingSection), findsNothing);

    // 即時報價進來，基準日變成今天：反過來
    ProviderScope.containerOf(
      tester.element(find.byType(ChipTab)),
    ).read(_basisSource.notifier).set(today);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(labelIn(InstitutionalSection), findsNothing);
    expect(labelIn(MarginTradingSection), findsOneWidget);
  });

  testWidgets('董監區塊顯示籌碼分頁自己讀的那幾筆，不是董監分頁的 12 個月', (tester) async {
    InsiderHoldingEntry holding(int month) => InsiderHoldingEntry(
      symbol: '2330',
      dataYear: 2025,
      dataMonth: month,
      date: DateTime(2025, month, 15),
      insiderRatio: 10.0 + month,
    );

    await pumpTab(
      tester,
      basis: today,
      recentInsiderHoldings: [holding(12), holding(11)],
      insiderHistory: [for (var m = 12; m >= 1; m--) holding(m)],
    );

    final section = tester.widget<InsiderSection>(find.byType(InsiderSection));
    expect(section.history.map((e) => e.dataMonth), [12, 11]);
  });
}
