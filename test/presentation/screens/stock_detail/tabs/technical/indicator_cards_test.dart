import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/screens/stock_detail/tabs/technical/chart_indicators.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/technical_indicator_service.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/technical/indicator_cards.dart';

import '../../../../../helpers/split_price_data.dart';
import '../../../../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  final indicatorService = TechnicalIndicatorService();

  void widenViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(5000, 4000);
    addTearDown(() => tester.view.resetPhysicalSize());
  }

  List<DailyPriceEntry> generatePriceHistory({int count = 30}) {
    return List.generate(
      count,
      (i) => DailyPriceEntry(
        symbol: '2330',
        date: DateTime(2026, 1, 1 + i),
        open: 100.0 + (i % 5),
        high: 105.0 + (i % 5),
        low: 95.0 + (i % 5),
        close: 100.0 + (i % 5) * 2 - 4,
        volume: 1000000.0 + i * 50000,
      ),
    );
  }

  group('IndicatorCardsSection', () {
    testWidgets('shows insufficient data card when < 14 prices', (
      tester,
    ) async {
      widenViewport(tester);
      final shortHistory = generatePriceHistory(count: 5);

      await tester.pumpWidget(
        buildTestApp(
          IndicatorCardsSection(
            priceHistory: shortHistory,
            secondaryIndicators: {ChartSecondaryIndicator.rsi},
            mainIndicators: {},
            indicatorService: indicatorService,
          ),
        ),
      );

      expect(find.byType(Card), findsOneWidget);
    });

    testWidgets('displays RSI card when RSI indicator selected', (
      tester,
    ) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestApp(
          IndicatorCardsSection(
            priceHistory: generatePriceHistory(),
            secondaryIndicators: {ChartSecondaryIndicator.rsi},
            mainIndicators: {},
            indicatorService: indicatorService,
          ),
        ),
      );

      expect(find.text('RSI(14)'), findsOneWidget);
    });

    testWidgets('displays MACD card when MACD indicator selected', (
      tester,
    ) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestApp(
          IndicatorCardsSection(
            priceHistory: generatePriceHistory(count: 40),
            secondaryIndicators: {ChartSecondaryIndicator.macd},
            mainIndicators: {},
            indicatorService: indicatorService,
          ),
        ),
      );

      expect(find.text('MACD(12,26,9)'), findsOneWidget);
    });

    testWidgets('displays Bollinger card when BOLL main indicator selected', (
      tester,
    ) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestApp(
          IndicatorCardsSection(
            priceHistory: generatePriceHistory(),
            secondaryIndicators: {},
            mainIndicators: {ChartMainIndicator.boll},
            indicatorService: indicatorService,
          ),
        ),
      );

      expect(find.text('BOLL(20,2)'), findsOneWidget);
    });

    testWidgets('displays OBV and ATR cards always', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(
        buildTestApp(
          IndicatorCardsSection(
            priceHistory: generatePriceHistory(),
            secondaryIndicators: {},
            mainIndicators: {},
            indicatorService: indicatorService,
          ),
        ),
      );

      expect(find.text('OBV'), findsOneWidget);
      expect(find.text('ATR(14)'), findsOneWidget);
    });

    testWidgets(
      'OBV card still renders (not blank) when priceHistory has halt/gap rows',
      (tester) async {
        widenViewport(tester);
        // 混入停牌列（close/high/low=null、volume=0）：舊版 _ExtractedPrices
        // 對 prices/highs/lows/volumes 各自獨立 filter，volume!=null 對停牌
        // 列仍為 true（0.0 非 null）而被保留，導致 volumes 比 prices 長，
        // calculateOBV 的長度守衛回傳 []，OBV 卡片永久空白。
        final history = <DailyPriceEntry>[
          for (int i = 0; i < 30; i++)
            if (i % 6 == 5)
              DailyPriceEntry(
                symbol: '2330',
                date: DateTime(2026, 1, 1 + i),
                close: null,
                high: null,
                low: null,
                volume: 0.0,
              )
            else
              DailyPriceEntry(
                symbol: '2330',
                date: DateTime(2026, 1, 1 + i),
                open: 100.0 + (i % 5),
                high: 105.0 + (i % 5),
                low: 95.0 + (i % 5),
                close: 100.0 + (i % 5) * 2 - 4,
                volume: 1000000.0 + i * 50000,
              ),
        ];

        await tester.pumpWidget(
          buildTestApp(
            IndicatorCardsSection(
              priceHistory: history,
              secondaryIndicators: {},
              mainIndicators: {},
              indicatorService: indicatorService,
            ),
          ),
        );

        expect(find.text('OBV'), findsOneWidget);
      },
    );

    group('停牌分割、減資過的股票', () {
      Future<List<String>> cardTexts(
        WidgetTester tester,
        List<DailyPriceEntry> history,
      ) async {
        widenViewport(tester);
        await tester.pumpWidget(
          buildTestApp(
            IndicatorCardsSection(
              priceHistory: history,
              secondaryIndicators: ChartSecondaryIndicator.values.toSet(),
              mainIndicators: ChartMainIndicator.values.toSet(),
              indicatorService: indicatorService,
            ),
          ),
        );
        return [
          for (final t in tester.widgetList<Text>(find.byType(Text))) t.data!,
        ];
      }

      // 沒還原時：上軌 184.24、中軌 52.18、下軌 -79.89、ATR 9.84（39.44%）、RSI 8.8
      testWidgets('🚨 0053 一拆八：布林、ATR、RSI 都在新的價位', (tester) async {
        final texts = await cardTexts(tester, split0053);

        expect(texts, containsAllInOrder(['26.54', '24.71', '22.87']));
        expect(texts, containsAllInOrder(['0.87', '3.47%']));
        expect(texts, contains('50.3'));
      });

      testWidgets('連續幾天沒成交不是停牌：之前的價格不換算', (tester) async {
        final history = swingPricesWithNoTradeDays(
          last: DateTime(2026, 12, 31),
        );
        final closes = [for (final p in history) ?p.close];
        final ma20 =
            closes.sublist(closes.length - 20).reduce((a, b) => a + b) / 20;

        expect(
          await cardTexts(tester, history),
          contains(ma20.toStringAsFixed(2)),
        );
      });

      for (final (name, ratio) in [('一拆八', 8.0), ('減資', 0.8)]) {
        // 只換價格；真的分割後成交股數也會變，那部分沒有模擬
        testWidgets('$name：只換價格時，六張卡都跟沒換過價位的一樣', (tester) async {
          final last = DateTime(2026, 12, 31);
          final expected = await cardTexts(
            tester,
            swingPrices(ratio: 1, last: last),
          );
          expect(
            expected,
            containsAll([
              'RSI(14)',
              'KDJ(9,3,3)',
              'MACD(12,26,9)',
              'BOLL(20,2)',
              'OBV',
              'ATR(14)',
            ]),
          );

          expect(
            await cardTexts(tester, swingPrices(ratio: ratio, last: last)),
            expected,
          );
        });
      }
    });
  });
}
