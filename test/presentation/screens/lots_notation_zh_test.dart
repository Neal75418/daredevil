// 張數在每個畫面是同一種寫法：千分位、滿一萬縮成「萬張」、一定看得到單位
// （寫在數字後面或欄名裡）。真實翻譯寫入全域 Localization.instance、會污染同檔
// 其他測試，故獨立成檔
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:k_chart_plus/k_chart_plus.dart' show KLineEntity;
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/dao/institutional_dao.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/domain/services/chip_anomaly_service.dart';
import 'package:daredevil/presentation/providers/comparison_provider.dart';
import 'package:daredevil/presentation/providers/institutional_ranking_provider.dart';
import 'package:daredevil/presentation/providers/market_overview_provider.dart';
import 'package:daredevil/presentation/providers/notification_provider.dart';
import 'package:daredevil/presentation/providers/price_alert_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/stock_detail_provider.dart';
import 'package:daredevil/presentation/screens/comparison/widgets/comparison_table.dart';
import 'package:daredevil/presentation/screens/institutional/institutional_ranking_screen.dart';
import 'package:daredevil/presentation/screens/short_sell/short_sell_ranking_screen.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/institutional_section.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/margin_trading_section.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/insider_tab.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/technical/ohlcv_card.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/k_chart_detail_popup.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/stock_detail_header.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';
import 'package:daredevil/presentation/widgets/market_dashboard/chip_anomaly_row.dart';
import 'package:daredevil/presentation/widgets/market_dashboard/margin_compact_row.dart';

import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

class _MockTpexClient extends Mock implements TpexClient {}

final _day = DateTime(2026, 12, 31);
final _asOf = AsOfContext(
  basis: _day,
  now: DateTime(2026, 12, 31, 18),
  showRocYear: true,
);

DailyInstitutionalEntry _inst(
  String symbol, {
  double foreign = 0,
  double trust = 0,
  double dealer = 0,
}) => DailyInstitutionalEntry(
  symbol: symbol,
  date: _day,
  foreignNet: foreign,
  investmentTrustNet: trust,
  dealerNet: dealer,
);

ChipAnomaly _anomaly(
  String symbol,
  ChipAnomalyType type, {
  required double shares,
  int? filings,
  double? netDirection,
}) => ChipAnomaly(
  type: type,
  severity: ChipSeverity.medium,
  symbol: symbol,
  stockName: '名$symbol',
  market: 'TWSE',
  shares: shares,
  filings: filings,
  netDirection: netDirection,
);

class _FakeRanking extends InstitutionalRankingNotifier {
  @override
  InstitutionalRankingState build() => InstitutionalRankingState(
    ranking: InstitutionalRanking(
      date: _day,
      foreignBuy: [
        for (final (symbol, shares) in [
          ('2887', 53389000.0),
          ('2330', 3617000.0),
        ])
          InstitutionalRankingRow(
            symbol: symbol,
            name: '名$symbol',
            market: 'TWSE',
            netShares: shares,
            netAmount: 1e9,
            streakDays: 1,
            isDualSide: false,
          ),
      ],
      foreignSell: const [],
      trustBuy: const [],
      trustSell: const [],
    ),
  );

  @override
  Future<void> loadData() async {}
}

class _FakeStockDetail extends StockDetailNotifier {
  _FakeStockDetail(super.symbol);

  @override
  StockDetailState build() => StockDetailState(
    chip: ChipAnalysisState(
      insiderHistory: [
        InsiderHoldingEntry(
          symbol: '2330',
          dataYear: 2026,
          dataMonth: 11,
          date: DateTime(2026, 12, 15),
          insiderRatio: 34.9,
          pledgeRatio: 0,
          sharesChange: -5000000,
          sharesIssued: 1000000000,
        ),
      ],
      insiderTransfers: [
        for (final (name, shares) in [('甲', 633235000), ('乙', 800)])
          InsiderTransferEntry(
            symbol: '2330',
            reportDate: _day,
            identity: '董事',
            name: name,
            transferMethod: '一般交易',
            transferShares: shares,
            currentHolding: 0,
          ),
      ],
    ),
  );

  @override
  Future<void> loadInsiderData() async {}

  @override
  Future<void> loadData() async {}
}

void main() {
  setUpAll(() async => setupTestLocalization());

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    bool english = false,
    List<dynamic> overrides = const [],
  }) async {
    tester.view.physicalSize = const Size(3600, 9000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      buildProviderTestApp(
        child,
        overrides: [...overrides],
        zhTranslations: !english,
        enTranslations: english,
      ),
    );
    await tester.pumpAndSettle();
  }

  Matcher shows(int count) =>
      count == 1 ? findsOneWidget : findsNWidgets(count);

  testWidgets('籌碼分頁三大法人：摘要卡與明細表', (tester) async {
    await pump(
      tester,
      SingleChildScrollView(
        child: InstitutionalSection(
          asOf: _asOf,
          history: [_inst('2330', foreign: -3617000, trust: 500)],
        ),
      ),
    );

    expect(find.text('-3,617張'), shows(2));
    expect(find.text('+500股'), shows(2));
    expect(find.text('0張'), shows(2));
  });

  testWidgets('籌碼分頁融資融券', (tester) async {
    await pump(
      tester,
      SingleChildScrollView(
        child: MarginTradingSection(
          asOf: _asOf,
          history: [
            MarginTradingEntry(
              symbol: '2330',
              date: _day,
              marginBalance: 27000,
              shortBalance: 9876,
            ),
          ],
        ),
      ),
    );

    expect(find.text('2.7萬張'), shows(2));
    expect(find.text('9,876張'), findsOneWidget, reason: '摘要卡寫的是券資比');
  });

  testWidgets('董監分頁：持股變化與轉讓申報', (tester) async {
    await pump(
      tester,
      const InsiderTab(symbol: '2330'),
      overrides: [stockDetailProvider.overrideWith2(_FakeStockDetail.new)],
    );

    expect(find.text('-5,000張'), shows(2));
    expect(find.text('轉讓 63.3萬張'), findsOneWidget);
    expect(find.text('轉讓 800股'), findsOneWidget);
  });

  for (final (shares, text) in [
    (9876000.0, '9,876張'),
    (18210000.0, '1.8萬張'),
    (500.0, '500股'),
  ]) {
    testWidgets('成交量 $text：頁首、開高低收卡、K 線浮層一樣', (tester) async {
      await pump(
        tester,
        ListView(
          children: [
            StockDetailHeader(
              symbol: '2330',
              data: StockHeaderData(
                stockName: '台積電',
                latestClose: 100,
                dataDate: _day,
                open: 99,
                high: 101,
                low: 98,
                volumeShares: shares,
              ),
            ),
            OhlcvCard(
              asOf: _asOf,
              priceChange: 1,
              latestPrice: DailyPriceEntry(
                symbol: '2330',
                date: _day,
                open: 99,
                high: 101,
                low: 98,
                close: 100,
                volume: shares,
              ),
            ),
            KChartDetailPopup(
              entity: KLineEntity.fromCustom(
                open: 99,
                high: 101,
                low: 98,
                close: 100,
                vol: shares,
                time: _day.millisecondsSinceEpoch,
              ),
            ),
          ],
        ),
      );

      expect(find.text('成交量 $text'), findsOneWidget, reason: '頁首');
      expect(find.text(text), shows(2), reason: '開高低收卡、K 線浮層');
    });
  }

  testWidgets('大盤頁融資融券', (tester) async {
    await pump(
      tester,
      const MarginCompactRow(
        data: MarginTradingTotals(
          marginChange: 26000,
          marginBalance: 5819000,
          shortChange: -3018,
          shortBalance: 9876,
        ),
      ),
    );

    expect(find.text('+2.6萬張'), findsOneWidget);
    expect(find.text('餘額 581.9萬張'), findsOneWidget);
    expect(find.text('-3,018張'), findsOneWidget);
    expect(find.text('餘額 9,876張'), findsOneWidget);
  });

  const surge = ChipAnomalyType.institutionalSurge;
  const transfer = ChipAnomalyType.insiderTransfer;
  for (final (english, texts) in [
    (false, ['+3,774張', '-1.2萬張', '4.1萬張（2 筆）', '800股', '0張']),
    (
      true,
      [
        '+3.8K lots',
        '-12.0K lots',
        '41.0K lots (2 filings)',
        '800 shares',
        '0 lots',
      ],
    ),
  ]) {
    testWidgets('大盤頁籌碼異動（${english ? '英文' : '中文'}）', (tester) async {
      await pump(
        tester,
        ChipAnomalyRow(
          anomalies: [
            _anomaly('3014', surge, shares: 3774000, netDirection: 3774000),
            _anomaly('2618', surge, shares: -12000000, netDirection: -12000000),
            _anomaly('2905', transfer, shares: 41000000, filings: 2),
            _anomaly('2344', transfer, shares: 800, filings: 1),
            _anomaly('6674', transfer, shares: 0, filings: 1),
          ],
        ),
        english: english,
      );

      for (final text in texts) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
    });
  }

  testWidgets('法人買賣超排行：單位寫在欄名', (tester) async {
    await pump(
      tester,
      const InstitutionalRankingScreen(),
      overrides: [institutionalRankingProvider.overrideWith(_FakeRanking.new)],
    );

    for (final text in ['張數', '5.3萬', '3,617']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
  });

  testWidgets('融券排行：單位寫在欄名', (tester) async {
    final client = _MockTpexClient();
    when(client.getShortSellRanking).thenAnswer(
      (_) async => [
        TpexShortSellRanking(
          date: _day,
          rank: 1,
          symbol: '6182',
          companyName: '合晶',
          previousBalance: 31801,
          currentBalance: 33000,
          shortSell: 100,
        ),
        TpexShortSellRanking(
          date: _day,
          rank: 2,
          symbol: '6187',
          companyName: '萬潤',
          previousBalance: 9500,
          currentBalance: 9400,
          shortSell: 100,
        ),
      ],
    );
    await pump(
      tester,
      const ShortSellRankingScreen(),
      overrides: [tpexClientProvider.overrideWithValue(client)],
    );

    for (final text in [
      '當日餘額(張)',
      '增減(張)',
      '3.3萬',
      '+1,199',
      '9,400',
      '-100',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
  });

  testWidgets('比較頁：單位寫在區塊標題', (tester) async {
    await pump(
      tester,
      SingleChildScrollView(
        child: ComparisonTable(
          state: ComparisonState(
            symbols: const ['2330', '2317'],
            institutionalMap: {
              '2330': [
                _inst('2330', foreign: 3026000, trust: -28460000, dealer: 300),
              ],
              '2317': [
                _inst('2317', foreign: -691000, trust: 1000, dealer: 2589000),
              ],
            },
          ),
        ),
      ),
    );

    for (final text in [
      '法人動向(張)', '外資5日淨買', '投信5日淨買', '自營5日淨買', //
      '+3,026', '-691', '-2.8萬', '+1', '0', '+2,589',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
  });

  testWidgets('警示與通知：句子裡的張數寫完整、有千分位', (tester) async {
    await pump(tester, const SizedBox());
    final alert = PriceAlertEntry(
      id: 1,
      symbol: '2330',
      alertType: AlertType.volumeAbove.value,
      targetValue: 12345,
      isActive: true,
      createdAt: _day,
    );

    expect(getAlertDescription(alert, AlertType.volumeAbove), '成交量高於 12,345 張');
    expect(
      NotificationNotifier.getAlertBody(alert, AlertType.volumeAbove, null),
      '成交量超過 12,345 張',
    );
  });
}
