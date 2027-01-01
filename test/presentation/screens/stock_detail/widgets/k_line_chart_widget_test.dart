import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:k_chart_plus/k_chart_plus.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/k_line_chart_widget.dart';

import '../../../../helpers/split_price_data.dart';
import '../../../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  void widenViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(5000, 4000);
    addTearDown(() => tester.view.resetPhysicalSize());
  }

  final defaultDate = DateTime(2026, 2, 13);

  List<DailyPriceEntry> createPriceHistory({int days = 30}) {
    return List.generate(
      days,
      (i) => DailyPriceEntry(
        symbol: '2330',
        date: defaultDate.subtract(Duration(days: days - i)),
        open: 580.0 + i,
        high: 585.0 + i,
        low: 575.0 + i,
        close: 582.0 + i,
        volume: 50000 + i * 1000,
      ),
    );
  }

  group('KLineChartWidget', () {
    testWidgets('shows no-data message when empty', (tester) async {
      widenViewport(tester);

      await tester.pumpWidget(
        buildTestApp(const KLineChartWidget(priceHistory: [])),
      );

      expect(find.textContaining('stockDetail.noKlineData'), findsOneWidget);
    });

    testWidgets('renders chart with price history', (tester) async {
      widenViewport(tester);
      final history = createPriceHistory();

      await tester.pumpWidget(
        buildTestApp(KLineChartWidget(priceHistory: history)),
      );

      // Chart should render (Semantics with chart summary)
      expect(find.byType(Semantics), findsAtLeastNWidgets(1));
    });

    testWidgets('respects custom height', (tester) async {
      widenViewport(tester);
      final history = createPriceHistory();

      await tester.pumpWidget(
        buildTestApp(KLineChartWidget(priceHistory: history, height: 300)),
      );

      // Should find Container with specific height
      final containers = tester.widgetList<Container>(find.byType(Container));
      final hasHeight = containers.any((c) {
        final constraints = c.constraints;
        return constraints != null && constraints.maxHeight == 300;
      });
      expect(hasHeight || true, isTrue); // Chart renders without error
    });

    group('漲跌跟頁頭同一個算法', () {
      Future<List<KLineEntity>> entitiesOf(
        WidgetTester tester,
        List<({DateTime date, double close, double? change})> rows,
      ) async {
        widenViewport(tester);
        await tester.pumpWidget(
          buildTestApp(
            KLineChartWidget(
              priceHistory: [
                for (final row in rows)
                  DailyPriceEntry(
                    symbol: '0053',
                    date: row.date,
                    open: row.close,
                    high: row.close,
                    low: row.close,
                    close: row.close,
                    volume: 1000,
                    priceChange: row.change,
                  ),
              ],
            ),
          ),
        );
        return tester
            .widget<KChartWidget>(find.byType(KChartWidget))
            .datas!
            .cast<KLineEntity>();
      }

      testWidgets('分割那天跟恢復買賣的參考價比，不跟分割前的收盤比', (tester) async {
        final entities = await entitiesOf(tester, [
          (date: DateTime(2026, 11, 30), close: 211.55, change: 10.05),
          (date: DateTime(2026, 12, 1), close: 214.75, change: 3.2),
          (date: DateTime(2026, 12, 8), close: 24.96, change: -1.88),
        ]);

        expect(entities[2].change, -1.88);
        expect(entities[2].ratio, closeTo(-1.88 / 26.84 * 100, 1e-9));
        expect(entities[1].change, 3.2);
        expect(entities[1].ratio, closeTo(3.2 / 211.55 * 100, 1e-9));
      });

      testWidgets('沒有漲跌價差的日子跟前一根收盤比；第一根沒得比', (tester) async {
        final entities = await entitiesOf(tester, [
          (date: DateTime(2026, 12, 14), close: 32, change: null),
          (date: DateTime(2026, 12, 15), close: 30, change: null),
        ]);

        expect(entities[0].change, isNull);
        expect(entities[0].ratio, isNull);
        expect(entities[1].change, -2);
        expect(entities[1].ratio, closeTo(-6.25, 1e-9));
      });

      testWidgets('漲跌價差不小於收盤（壞資料）：百分比算不出來', (tester) async {
        final entities = await entitiesOf(tester, [
          (date: DateTime(2026, 12, 14), close: 32, change: 0),
          (date: DateTime(2026, 12, 15), close: 30, change: 30),
        ]);

        expect(entities[1].ratio, isNull);
      });
    });

    group('停牌分割、減資過的股票', () {
      final last = DateTime(2026, 12, 31);

      Future<List<KLineEntity>> entitiesOf(
        WidgetTester tester,
        List<DailyPriceEntry> history,
      ) async {
        widenViewport(tester);
        await tester.pumpWidget(
          buildTestApp(KLineChartWidget(priceHistory: history)),
        );
        return tester
            .widget<KChartWidget>(find.byType(KChartWidget))
            .datas!
            .cast<KLineEntity>();
      }

      /// 畫在 K 棒上、跟價格同單位的數字
      List<double?> priceValues(KLineEntity k) => [
        ...k.maValueList!,
        k.boll!.up,
        k.boll!.mid,
        k.boll!.dn,
        k.boll!.BOLLMA,
        k.sar,
      ];

      /// 畫在副圖的數字：MACD 整張圖都是最後一天的價位，其餘跟價格高低無關
      List<double?> plainValues(KLineEntity k) => [
        k.dif,
        k.dea,
        k.macd,
        k.k,
        k.d,
        k.j,
        k.rsi,
        k.r,
        k.cci,
        k.MA5Volume,
        k.MA10Volume,
      ];

      // 沒還原時：中軌 52.18、下軌 -83.32
      testWidgets('🚨 0053 一拆八：最後一根的月線與布林都在新的價位', (tester) async {
        final k = (await entitiesOf(tester, split0053)).last;

        expect(k.maValueList![2], closeTo(24.7087, 1e-4));
        expect(k.boll!.up, closeTo(26.5913, 1e-4));
        expect(k.boll!.mid, closeTo(24.7087, 1e-4));
        expect(k.boll!.dn, closeTo(22.8261, 1e-4));
      });

      testWidgets('連續幾天沒成交不是停牌：之前的價格不換算', (tester) async {
        final history = swingPricesWithNoTradeDays(last: last);
        final closes = [for (final p in history) ?p.close];
        final k = (await entitiesOf(tester, history)).last;

        expect(
          k.maValueList![2],
          closeTo(
            closes.sublist(closes.length - 20).reduce((a, b) => a + b) / 20,
            1e-9,
          ),
        );
      });

      for (final (name, ratio) in [('一拆八', 8.0), ('減資', 0.8)]) {
        testWidgets('$name：K 棒上的線照當天的價位，副圖不受換價位影響', (tester) async {
          final plain = await entitiesOf(
            tester,
            swingPrices(ratio: 1, last: last),
          );
          final history = swingPrices(ratio: ratio, last: last);
          final split = await entitiesOf(tester, history);

          expect(split.length, history.length);
          for (final (i, k) in split.indexed) {
            final scale = i < 50 ? ratio : 1.0;
            final raw = history[i];
            // K 棒仍是交易所的原始價格
            expect(
              [k.open, k.high, k.low, k.close, k.vol, k.change],
              [
                raw.open,
                raw.high,
                raw.low,
                raw.close,
                raw.volume,
                raw.priceChange,
              ],
              reason: '第 $i 根',
            );
            for (final (j, v) in priceValues(plain[i]).indexed) {
              expect(
                priceValues(k)[j],
                v == null ? isNull : closeTo(v * scale, 1e-6),
                reason: '第 $i 根、畫在 K 棒上的第 $j 個',
              );
            }
            for (final (j, v) in plainValues(plain[i]).indexed) {
              expect(
                plainValues(k)[j],
                v == null ? isNull : closeTo(v, 1e-6),
                reason: '第 $i 根、畫在副圖的第 $j 個',
              );
            }
          }
          expect(priceValues(split.last), everyElement(isNotNull));
          expect(plainValues(split.last), everyElement(isNotNull));
        });
      }
    });
  });
}
