import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/rule_enums.dart';
import 'package:daredevil/domain/models/signal_names.dart';
import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/presentation/providers/live_price_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/stock_detail_provider.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/ai_summary_card.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/stock_detail_header.dart';
import 'package:daredevil/presentation/widgets/stock_card.dart';

import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

class _FakeDetail extends StockDetailNotifier {
  _FakeDetail(super.symbol);

  @override
  StockDetailState build() => const StockDetailState(
    aiSummary: StockSummary(
      overallLines: ['趨勢：上升'],
      keySignals: ['a', 'b', 'c'],
      riskFactors: ['d', 'e'],
      sentiment: SummarySentiment.neutral,
    ),
  );

  @override
  Future<void> loadData() async {}
}

class _FakeSettings extends SettingsNotifier {
  @override
  SettingsState build() => const SettingsState(summaryExpanded: false);
}

/// 螢幕報讀念出來的文字：要是中文，不是規則或趨勢的代碼
void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    List<Override> overrides = const [],
  }) async {
    tester.view.physicalSize = const Size(3000, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      buildProviderTestApp(
        Scaffold(body: child),
        overrides: overrides,
        zhTranslations: true,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('股票卡片念前兩個訊號的名稱', (tester) async {
    await pump(
      tester,
      const StockCard(
        symbol: '2330',
        reasons: [
          SignalName.reversalW2S,
          SignalName.volumeSpike,
          SignalName.techBreakout,
        ],
      ),
    );

    expect(find.bySemanticsLabel(RegExp(r'訊號: 弱轉強, 放量$')), findsOneWidget);
  });

  testWidgets('個股頁頁首念趨勢的名稱', (tester) async {
    await pump(
      tester,
      StockDetailHeader(
        data: StockHeaderData(
          stockName: '台積電',
          trendState: TrendState.down.code,
        ),
        symbol: '2330',
      ),
    );

    // 頁首自己的文字後面還併著子元件的文字，只比對開頭
    expect(find.bySemanticsLabel(RegExp('^台積電, 2330, 下降趨勢')), findsOneWidget);
  });

  testWidgets('規則摘要卡念幾項訊號、幾項風險，數字後面有單位', (tester) async {
    await pump(
      tester,
      const AiSummaryCard(symbol: '2330'),
      overrides: [
        stockDetailProvider.overrideWith2(_FakeDetail.new),
        settingsProvider.overrideWith(_FakeSettings.new),
        stockDetailAsOfBasisProvider.overrideWith((ref, symbol) => null),
      ],
    );

    expect(
      find.bySemanticsLabel(RegExp('趨勢：上升, 3 項關鍵訊號, 2 項風險提示')),
      findsOneWidget,
    );
  });
}
