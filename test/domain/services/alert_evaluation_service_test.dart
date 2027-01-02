import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/alert_evaluation_service.dart';
import 'package:daredevil/domain/services/insider_signal.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/price_data_generators.dart';

/// [AlertEvaluationService] 的 RSI/KD 警示檢查與 AnalysisCoordinatorService
/// 修復前重複同一份 gap-naive 擷取邏輯（sibling bug，同一 root cause）。
/// 此檔案原本沒有測試覆蓋，這裡補上聚焦於 gap-awareness 的迴歸測試。
void main() {
  group('skippedNoPrice(2026-08-29 靜默稽核 #10)', () {
    // 當日價格 map 缺 symbol(部分同步/停牌)時,已實作型別的警示原本
    // 靜默 continue——KD/量能類不必然依賴現價的也一併跳過,零訊號零
    // 計數。「提醒沒響」與「提醒沒被評估」不可分。
    test('🚨 缺現價的警示要計數,不得靜默消失', () {
      final service = AlertEvaluationService();
      final result = service.evaluateAlerts(
        [
          PriceAlertEntry(
            id: 1,
            symbol: 'NOPRICE',
            alertType: 'ABOVE',
            targetValue: 100,
            isActive: true,
            createdAt: DateTime(2026, 8, 20),
          ),
          PriceAlertEntry(
            id: 2,
            symbol: 'HASPRICE',
            alertType: 'ABOVE',
            targetValue: 100,
            isActive: true,
            createdAt: DateTime(2026, 8, 20),
          ),
        ],
        const AlertEvaluationContext(
          currentPrices: {'HASPRICE': 150},
          priceChanges: {},
          volumeDataMap: {},
          priceHistoryMap: {},
          indicatorDataMap: {},
          warningSymbols: {},
          disposalSymbols: {},
        ),
      );
      expect(result.skippedNoPrice, ['NOPRICE']);
      expect(result.triggered.map((a) => a.id), [2], reason: '有價的照常評估');
    });

    test('全部有價 → skippedNoPrice 為空(不誤報)', () {
      final service = AlertEvaluationService();
      final result = service.evaluateAlerts(
        [
          PriceAlertEntry(
            id: 1,
            symbol: 'A',
            alertType: 'BELOW',
            targetValue: 100,
            isActive: true,
            createdAt: DateTime(2026, 8, 20),
          ),
        ],
        const AlertEvaluationContext(
          currentPrices: {'A': 150},
          priceChanges: {},
          volumeDataMap: {},
          priceHistoryMap: {},
          indicatorDataMap: {},
          warningSymbols: {},
          disposalSymbols: {},
        ),
      );
      expect(result.skippedNoPrice, isEmpty);
    });
  });

  late AlertEvaluationService service;

  setUp(() {
    service = AlertEvaluationService();
  });

  PriceAlertEntry rsiOverboughtAlert({double targetValue = 70.0}) {
    return PriceAlertEntry(
      id: 1,
      symbol: 'TEST',
      alertType: AlertParams.typeRsiOverbought,
      targetValue: targetValue,
      isActive: true,
      createdAt: DateTime(2026, 1, 1),
    );
  }

  AlertEvaluationContext contextFor(List<DailyPriceEntry> indicatorData) {
    return AlertEvaluationContext(
      currentPrices: {'TEST': indicatorData.last.close ?? 0},
      priceChanges: const {},
      volumeDataMap: const {},
      priceHistoryMap: const {},
      indicatorDataMap: {'TEST': indicatorData},
      warningSymbols: const {},
      disposalSymbols: const {},
    );
  }

  group('RSI_OVERBOUGHT — gap-awareness', () {
    test(
      'does NOT fire on a phantom spike fabricated by bridging a halt gap',
      () {
        final now = DateTime(2026, 1, 1);
        final entries = <DailyPriceEntry>[
          for (int i = 0; i < 70; i++)
            createTestPrice(
              date: now.add(Duration(days: i)),
              close: 100.0 + (i.isEven ? 0.3 : -0.3),
              volume: 1000,
            ),
          // 兩日停牌
          createTestPrice(
            date: now.add(const Duration(days: 70)),
            close: null,
            volume: 0,
          ),
          createTestPrice(
            date: now.add(const Duration(days: 71)),
            close: null,
            volume: 0,
          ),
          // 復牌當日：若跨缺口價差被誤採計，會虛假觸發 RSI 超買警示
          createTestPrice(
            date: now.add(const Duration(days: 72)),
            close: 250.0,
            volume: 1000,
          ),
        ];

        final result = service.evaluateAlerts([
          rsiOverboughtAlert(),
        ], contextFor(entries));

        expect(result.triggered, isEmpty);
      },
    );

    test('still fires on a genuine (non-gapped) RSI overbought run', () {
      final now = DateTime(2026, 1, 1);
      final entries = List.generate(
        30,
        (i) => createTestPrice(
          date: now.add(Duration(days: i)),
          close: 100.0 + i * 2.0, // 持續上漲，無缺口 → 真正的 RSI 超買
          volume: 1000,
        ),
      );

      final result = service.evaluateAlerts([
        rsiOverboughtAlert(),
      ], contextFor(entries));

      expect(result.triggered, hasLength(1));
    });
  });

  // 提醒對話框原本會把預填現價當成任何類型的 targetValue 存下去(已修),
  // 但既有 DB 裡已經躺著這種資料。不需目標值的類型在評估時不得再讀它。
  group('不需目標值的類型不讀 targetValue(既有髒資料)', () {
    PriceAlertEntry pledgeAlert({required double targetValue}) =>
        PriceAlertEntry(
          id: 1,
          symbol: '2330',
          alertType: AlertParams.typeHighPledgeRatio,
          targetValue: targetValue,
          isActive: true,
          createdAt: DateTime(2026, 9, 1),
        );

    AlertEvaluationContext pledgeContext(double ratio) =>
        AlertEvaluationContext(
          currentPrices: const {'2330': 850},
          priceChanges: const {},
          volumeDataMap: const {},
          priceHistoryMap: const {},
          indicatorDataMap: const {},
          warningSymbols: const {},
          disposalSymbols: const {},
          pledgeRatioMap: {'2330': ratio},
        );

    test('🚨 質押提醒存了現價 850 當門檻,質押比 45% 仍要觸發', () {
      final result = AlertEvaluationService().evaluateAlerts([
        pledgeAlert(targetValue: 850),
      ], pledgeContext(45));
      expect(result.triggered, hasLength(1));
    });

    test('質押比低於固定門檻不觸發(不論 targetValue)', () {
      final result = AlertEvaluationService().evaluateAlerts([
        pledgeAlert(targetValue: 0),
      ], pledgeContext(AlertParams.highPledgeRatioPct - 1));
      expect(result.triggered, isEmpty);
    });
  });

  // UI 說明是「成交量高於 {value} 張」,DB 的 volume 是「股」——原本直接拿
  // 股數比張數,輸入 10000(一萬張)實際在比一萬股=10 張,幾乎天天觸發。
  group('成交量高於:targetValue 單位是張', () {
    PriceAlertEntry volumeAboveAlert(double lots) => PriceAlertEntry(
      id: 1,
      symbol: '2330',
      alertType: AlertParams.typeVolumeAbove,
      targetValue: lots,
      isActive: true,
      createdAt: DateTime(2026, 9, 1),
    );

    AlertEvaluationContext withLatestShares(double shares) {
      final day = DateTime(2026, 9, 1);
      return AlertEvaluationContext(
        currentPrices: const {'2330': 850},
        priceChanges: const {},
        volumeDataMap: {
          '2330': [
            createTestPrice(symbol: '2330', date: day, close: 850, volume: 1),
            createTestPrice(
              symbol: '2330',
              date: day.add(const Duration(days: 1)),
              close: 850,
              volume: shares,
            ),
          ],
        },
        priceHistoryMap: const {},
        indicatorDataMap: const {},
        warningSymbols: const {},
        disposalSymbols: const {},
      );
    }

    test('🚨 設 10000 張、今天成交 5000 張(500 萬股)不得觸發', () {
      final result = AlertEvaluationService().evaluateAlerts([
        volumeAboveAlert(10000),
      ], withLatestShares(5000000));
      expect(result.triggered, isEmpty);
    });

    test('設 10000 張、今天成交 12000 張(1200 萬股)要觸發', () {
      final result = AlertEvaluationService().evaluateAlerts([
        volumeAboveAlert(10000),
      ], withLatestShares(12000000));
      expect(result.triggered, hasLength(1));
    });
  });

  // 董監提醒讀 computeInsiderStatus 的判斷（跟今日頁兩條規則同一套），
  // 不看最新一列股數增減的正負號
  group('董監提醒讀 insiderStatusMap', () {
    PriceAlertEntry insiderAlert(String type) => PriceAlertEntry(
      id: 1,
      symbol: '2330',
      alertType: type,
      targetValue: 0,
      isActive: true,
      createdAt: DateTime(2026, 9, 1),
    );

    AlertEvaluationContext insiderContext(Map<String, InsiderStatus> map) =>
        AlertEvaluationContext(
          currentPrices: const {'2330': 850},
          priceChanges: const {},
          volumeDataMap: const {},
          priceHistoryMap: const {},
          indicatorDataMap: const {},
          warningSymbols: const {},
          disposalSymbols: const {},
          insiderStatusMap: map,
        );

    test('INSIDER_SELLING 只在連續減持成立時觸發', () {
      final service = AlertEvaluationService();
      final alerts = [insiderAlert(AlertParams.typeInsiderSelling)];

      expect(
        service
            .evaluateAlerts(
              alerts,
              insiderContext({
                '2330': const InsiderStatus(
                  hasSellingStreak: true,
                  sellingStreakMonths: 3,
                ),
              }),
            )
            .triggered,
        hasLength(1),
      );
      expect(
        service
            .evaluateAlerts(
              alerts,
              insiderContext({
                '2330': const InsiderStatus(sellingStreakMonths: 2),
              }),
            )
            .triggered,
        isEmpty,
      );
    });

    test('INSIDER_BUYING 只在顯著增持成立時觸發', () {
      final service = AlertEvaluationService();
      final alerts = [insiderAlert(AlertParams.typeInsiderBuying)];

      expect(
        service
            .evaluateAlerts(
              alerts,
              insiderContext({
                '2330': const InsiderStatus(
                  hasSignificantBuying: true,
                  buyingChange: 5.0,
                ),
              }),
            )
            .triggered,
        hasLength(1),
      );
      expect(
        service
            .evaluateAlerts(
              alerts,
              insiderContext({'2330': const InsiderStatus(buyingChange: 4.9)}),
            )
            .triggered,
        isEmpty,
      );
    });

    test('insiderStatusMap 沒有這檔 → 不觸發', () {
      final result = AlertEvaluationService().evaluateAlerts([
        insiderAlert(AlertParams.typeInsiderSelling),
        insiderAlert(AlertParams.typeInsiderBuying),
      ], insiderContext(const {}));
      expect(result.triggered, isEmpty);
    });
  });

  // 分割、減資都先停牌幾天，恢復買賣那天的漲跌價差是跟換算過的平盤價比。標了代號
  // 的，停牌前後那兩天的收盤與漲跌價差是 daily_price 裡真的
  group('換過價位的股票：之前的價格先換算成後來的價位', () {
    DailyPriceEntry row(
      DateTime date,
      double? high,
      double? low,
      double? close,
      double? change,
    ) => DailyPriceEntry(
      symbol: 'TEST',
      date: date,
      open: close,
      high: high,
      low: low,
      close: close,
      volume: 1000,
      priceChange: change,
    );

    Set<String> triggered(
      List<DailyPriceEntry> history,
      Map<String, double> alerts,
    ) => {
      for (final a in service.evaluateAlerts(
        [
          for (final (i, e) in alerts.entries.indexed)
            PriceAlertEntry(
              id: i,
              symbol: 'TEST',
              alertType: e.key,
              targetValue: e.value,
              isActive: true,
              createdAt: DateTime(2026, 1, 1),
            ),
        ],
        AlertEvaluationContext(
          currentPrices: {'TEST': history.last.close!},
          priceChanges: const {},
          volumeDataMap: const {},
          priceHistoryMap: {'TEST': history},
          indicatorDataMap: {'TEST': history},
          warningSymbols: const {},
          disposalSymbols: const {},
        ),
      ).triggered)
        a.alertType,
    };

    /// 停牌前那幾天之前的一段，湊滿 52 週高低要的天數
    List<DailyPriceEntry> before(DateTime day, double close) => [
      for (var ago = kNewHighLowMinHistoryDays; ago > 0; ago--)
        row(day.subtract(Duration(days: ago)), close, close, close, 0),
    ];

    test('5904 一拆十，恢復買賣那天漲停：是新高，不是新低', () {
      final history = [
        ...before(DateTime(2026, 7, 28), 668),
        row(DateTime(2026, 7, 28), 717, 668, 679, 11),
        row(DateTime(2026, 7, 29), 740, 685, 720, 41),
        row(DateTime(2026, 8, 10), 79.2, 79.2, 79.2, 7.2),
      ];

      expect(
        triggered(history, {
          AlertParams.typeWeek52High: 0,
          AlertParams.typeWeek52Low: 0,
        }),
        {AlertParams.typeWeek52High},
      );
    });

    test('減資後收在最高：減資前換算過來更高，不是新高', () {
      final history = [
        ...before(DateTime(2026, 11, 3), 58),
        row(DateTime(2026, 11, 3), 60.4, 57.3, 57.3, -1.8),
        row(DateTime(2026, 11, 4), 59.3, 54.3, 56.7, -0.6),
        row(DateTime(2026, 11, 16), 87.4, 86.6, 87.4, -8.8),
      ];

      expect(triggered(history, {AlertParams.typeWeek52High: 0}), isEmpty);
    });

    test('連續幾天沒成交不是停牌：照原始價比，是新高', () {
      final history = [
        ...before(DateTime(2026, 11, 12), 13.8),
        row(DateTime(2026, 11, 12), 13.55, 13.55, 13.55, -0.25),
        for (final d in [13, 16, 17, 18])
          row(DateTime(2026, 11, d), null, null, null, null),
        row(DateTime(2026, 11, 19), 14.9, 14.9, 14.9, -0.1),
      ];

      expect(triggered(history, {AlertParams.typeWeek52High: 0}), {
        AlertParams.typeWeek52High,
      });
    });

    test('一拆十之後：突破、跌破、均線穿越都照換算過的價格判', () {
      // 100 與 110 之間來回，20 天一輪；60 天前恢復買賣，之前的價格是十倍
      final resumed = DateTime(2026, 10, 1);
      double swing(int day) => 100.0 + (day % 20 - 10).abs();
      List<DailyPriceEntry> split({required int until, required double close}) {
        final closes = [for (var d = -80; d < until; d++) swing(d), close];
        return [
          for (final (i, c) in closes.indexed)
            row(
              i < 80
                  ? resumed.subtract(Duration(days: 94 - i))
                  : resumed.add(Duration(days: i - 80)),
              i < 80 ? c * 10 : c,
              i < 80 ? c * 10 : c,
              i < 80 ? c * 10 : c,
              i == 0 ? 0 : (c - closes[i - 1]) * (i < 80 ? 10 : 1),
            ),
        ];
      }

      const ma = 60.0;
      const all = {
        AlertParams.typeBreakResistance: 0.0,
        AlertParams.typeBreakSupport: 0.0,
        AlertParams.typeCrossAboveMa: ma,
        AlertParams.typeCrossBelowMa: ma,
      };
      // 昨天 102、108：換算後的支撐 100、壓力 110，60 日線約 105
      expect(triggered(split(until: 13, close: 99), all), {
        AlertParams.typeBreakSupport,
      });
      expect(triggered(split(until: 19, close: 111), all), {
        AlertParams.typeBreakResistance,
      });
      expect(triggered(split(until: 14, close: 107), all), {
        AlertParams.typeCrossAboveMa,
      });
      expect(triggered(split(until: 18, close: 103), all), {
        AlertParams.typeCrossBelowMa,
      });
    });

    test('0053 一拆八，恢復買賣那天：RSI 沒有超賣', () {
      // 分割前一路漲到 214.75（真的收盤），那天實際跌 7%
      final history = [
        for (var i = 0; i < 20; i++)
          row(
            DateTime(2026, 11, 12).add(Duration(days: i)),
            200.0 + i,
            198.0 + i,
            i == 19 ? 214.75 : 199.0 + i * 0.75,
            0.75,
          ),
        row(DateTime(2026, 12, 8), 26.41, 24.58, 24.96, -1.88),
      ];

      expect(
        triggered(history, {
          AlertParams.typeRsiOversold: 30,
          AlertParams.typeRsiOverbought: 70,
        }),
        isEmpty,
      );
    });
  });

  // 收盤後檢查的提醒：拿今天的收盤跟今天以前的價格比
  group('漲跌幅、爆量、成交量高於：收盤後才設的不算當天', () {
    final day = DateTime(2026, 11, 30);

    /// 平常成交 1000 張，[day] 那天漲 5%、成交 5000 張
    final history = [
      for (var ago = 20; ago > 0; ago--)
        createTestPrice(
          date: day.subtract(Duration(days: ago)),
          close: 100,
          volume: 1000 * 1000,
        ),
      createTestPrice(date: day, close: 105, volume: 5000 * 1000),
    ];

    const targets = {
      AlertParams.typeChangePct: 5.0,
      AlertParams.typeVolumeSpike: 0.0,
      AlertParams.typeVolumeAbove: 5000.0,
    };

    Set<String> rings({
      required DateTime setAt,
      List<DailyPriceEntry>? prices,
      double change = 5,
    }) {
      final data = {'TEST': ?prices};
      return {
        for (final a in service.evaluateAlerts(
          [
            for (final (i, MapEntry(key: type, value: target))
                in targets.entries.indexed)
              PriceAlertEntry(
                id: i,
                symbol: 'TEST',
                alertType: type,
                targetValue: target,
                isActive: true,
                createdAt: setAt,
              ),
          ],
          AlertEvaluationContext(
            currentPrices: const {'TEST': 105},
            priceChanges: {'TEST': change},
            volumeDataMap: data,
            priceHistoryMap: data,
            indicatorDataMap: const {},
            warningSymbols: const {},
            disposalSymbols: const {},
          ),
        ).triggered)
          a.alertType,
      };
    }

    test('13:29 設的當天會響，13:30 起設的不會', () {
      expect(
        rings(setAt: DateTime(2026, 11, 30, 13, 29), prices: history),
        targets.keys.toSet(),
      );
      expect(
        rings(setAt: DateTime(2026, 11, 30, 13, 30), prices: history),
        isEmpty,
      );
    });

    test('前一天傍晚設的，隔天達標就響', () {
      expect(
        rings(setAt: DateTime(2026, 11, 29, 18), prices: history),
        targets.keys.toSet(),
      );
    });

    test('漲跌幅漲或跌到目標都算，差一點不算', () {
      bool ringsAt(double change) => rings(
        setAt: DateTime(2026, 11, 29),
        prices: history,
        change: change,
      ).contains(AlertParams.typeChangePct);

      expect(ringsAt(5), isTrue);
      expect(ringsAt(-5), isTrue);
      expect(ringsAt(4.99), isFalse);
      expect(ringsAt(-4.99), isFalse);
    });

    test('停牌太久、沒有價格歷史的不響：那個漲跌幅是停牌前的', () {
      expect(rings(setAt: DateTime(2026, 1, 1)), isEmpty);
    });
  });

  group('突破、新高新低、穿越', () {
    final today = DateTime(2026, 11, 30);
    DateTime daysAgo(int n) => DateTime(2026, 11, 30 - n);

    DailyPriceEntry bar(int ago, double close, {double? high, double? low}) =>
        DailyPriceEntry(
          symbol: 'TEST',
          date: daysAgo(ago),
          high: high ?? close,
          low: low ?? close,
          close: close,
          volume: 1000,
        );

    /// 兩份價格照資料庫那邊的讀法給：指標那份只有 40 天
    bool rings(
      String type,
      List<DailyPriceEntry> history, {
      double target = 0,
      DateTime? setAt,
    }) => service
        .evaluateAlerts(
          [
            PriceAlertEntry(
              id: 1,
              symbol: 'TEST',
              alertType: type,
              targetValue: target,
              isActive: true,
              createdAt: setAt ?? DateTime(2026, 1, 1),
            ),
          ],
          AlertEvaluationContext(
            currentPrices: {'TEST': history.last.close!},
            priceChanges: const {},
            volumeDataMap: const {},
            priceHistoryMap: {'TEST': history},
            indicatorDataMap: {
              'TEST': [
                for (final p in history)
                  if (!p.date.isBefore(daysAgo(40))) p,
              ],
            },
            warningSymbols: const {},
            disposalSymbols: const {},
          ),
        )
        .triggered
        .isNotEmpty;

    /// 100 與 110 之間來回，20 天一輪，到昨天收 [yesterday]
    List<DailyPriceEntry> swinging({required int until}) => [
      for (var i = 0; i < until; i++)
        bar(until - i, 100.0 + (i % 20 - 10).abs()),
    ];

    group('突破壓力、跌破支撐', () {
      // 昨天收 102，支撐 100；昨天收 108，壓力 110
      final nearSupport = swinging(until: 53);
      final nearResistance = swinging(until: 59);

      test('今天收在支撐之下、壓力之上才響', () {
        expect([nearSupport.last.close, nearResistance.last.close], [102, 108]);
        expect(
          {
            for (final close in [99.0, 101.0])
              close: rings(AlertParams.typeBreakSupport, [
                ...nearSupport,
                bar(0, close),
              ]),
          },
          {99.0: true, 101.0: false},
        );
        expect(
          {
            for (final close in [111.0, 109.0])
              close: rings(AlertParams.typeBreakResistance, [
                ...nearResistance,
                bar(0, close),
              ]),
          },
          {111.0: true, 109.0: false},
        );
      });

      test('昨天就跌破、突破了，今天不再響', () {
        List<DailyPriceEntry> shifted(List<DailyPriceEntry> p) => [
          for (final x in p)
            x.copyWith(date: x.date.subtract(const Duration(days: 1))),
        ];
        expect(
          rings(AlertParams.typeBreakSupport, [
            ...shifted(nearSupport),
            bar(1, 99),
            bar(0, 98),
          ]),
          isFalse,
        );
        expect(
          rings(AlertParams.typeBreakResistance, [
            ...shifted(nearResistance),
            bar(1, 111),
            bar(0, 112),
          ]),
          isFalse,
        );
      });

      test('看的歷史跟個股頁顯示的支撐一樣是 400 天', () {
        // 平常收 102、低點 102；只有 [dip] 天前那幾天低到 100
        List<DailyPriceEntry> dippedAt(int dip) => [
          for (var ago = 430; ago > 0; ago--)
            bar(ago, 102, high: 104, low: (ago - dip).abs() < 3 ? 100 : 102),
          bar(0, 99, high: 104),
        ];
        expect(
          {
            for (final dip in [385, 410])
              dip: rings(AlertParams.typeBreakSupport, dippedAt(dip)),
          },
          {385: true, 410: false},
        );
      });
    });

    group('52 週新高、新低', () {
      List<DailyPriceEntry> flatFor(int days) => [
        for (var ago = days; ago > 0; ago--) bar(ago, 100),
      ];
      final flat = flatFor(kNewHighLowMinHistoryDays);

      test('沒收在當天最高、最低，一樣算', () {
        expect(
          rings(AlertParams.typeWeek52High, [...flat, bar(0, 105, high: 110)]),
          isTrue,
        );
        expect(
          rings(AlertParams.typeWeek52Low, [...flat, bar(0, 95, low: 90)]),
          isTrue,
        );
      });

      test('要跟之前的最高、最低比，不是之前的收盤；平了不算新高、新低', () {
        final spiked = [...flat, bar(1, 100, high: 108, low: 92)];
        expect(
          {
            for (final close in [107.0, 108.0, 108.5])
              close: rings(AlertParams.typeWeek52High, [
                ...spiked,
                bar(0, close),
              ]),
          },
          {107.0: false, 108.0: false, 108.5: true},
        );
        expect(
          {
            for (final close in [93.0, 92.0, 91.5])
              close: rings(AlertParams.typeWeek52Low, [
                ...spiked,
                bar(0, close),
              ]),
          },
          {93.0: false, 92.0: false, 91.5: true},
        );
      });

      test('一年多以前的最高、最低不算進去', () {
        expect(
          {
            for (final ago in [360, 380])
              ago: [
                rings(AlertParams.typeWeek52High, [
                  bar(ago, 100, high: 200),
                  ...flat,
                  bar(0, 105),
                ]),
                rings(AlertParams.typeWeek52Low, [
                  bar(ago, 100, low: 50),
                  ...flat,
                  bar(0, 95),
                ]),
              ],
          },
          {
            360: [false, false],
            380: [true, true],
          },
        );
      });

      test('近一年成交不滿門檻天數的不判', () {
        const enough = kNewHighLowMinHistoryDays;
        // 有一列沒成交，不算一天
        final oneUntraded = [
          DailyPriceEntry(symbol: 'TEST', date: daysAgo(enough)),
          ...flatFor(enough - 1),
        ];
        // 一年多以前的不算
        final oneTooOld = [bar(380, 100), ...flatFor(enough - 1)];
        for (final (type, close) in [
          (AlertParams.typeWeek52High, 105.0),
          (AlertParams.typeWeek52Low, 95.0),
        ]) {
          expect(
            [
              for (final past in [
                <DailyPriceEntry>[],
                flatFor(enough - 1),
                oneUntraded,
                oneTooOld,
                flatFor(enough),
              ])
                rings(type, [...past, bar(0, close)]),
            ],
            [false, false, false, false, true],
            reason: type,
          );
        }
      });
    });

    group('均線', () {
      // 一直在 100 附近、均線也是，今天才走開
      List<DailyPriceEntry> leaving(double before, double close) => [
        for (var ago = AlertParams.maCrossMaxDays + 20; ago > 1; ago--)
          bar(ago, 100),
        bar(1, before),
        bar(0, close),
      ];

      for (final days in [5, 30, 60, AlertParams.maCrossMaxDays]) {
        test('$days 日線：穿越那天會響', () {
          final target = days.toDouble();
          expect(
            [
              rings(
                AlertParams.typeCrossAboveMa,
                leaving(99, 103),
                target: target,
              ),
              rings(
                AlertParams.typeCrossBelowMa,
                leaving(101, 97),
                target: target,
              ),
              rings(
                AlertParams.typeCrossAboveMa,
                leaving(101, 103),
                target: target,
              ),
              rings(
                AlertParams.typeCrossBelowMa,
                leaving(99, 97),
                target: target,
              ),
            ],
            [true, true, false, false],
          );
        });
      }

      test('昨天剛好等於均線，今天離開不算穿越；更早的價格不影響', () {
        // 兩組更早的價格：整段一路加減下來，均線一組會偏高、一組會偏低
        for (final cycle in [7, 9]) {
          final onTheLine = [
            for (var ago = 300; ago > 70; ago--)
              bar(ago, 100.05 + ago % cycle * 0.35),
            for (var ago = 70; ago > 0; ago--) bar(ago, 100.5),
          ];
          expect(
            [
              rings(AlertParams.typeCrossAboveMa, [
                ...onTheLine,
                bar(0, 103),
              ], target: 60),
              rings(AlertParams.typeCrossBelowMa, [
                ...onTheLine,
                bar(0, 98),
              ], target: 60),
            ],
            [false, false],
            reason: '$cycle 天一輪',
          );
        }
      });

      // 均線是加總再除出來的，這幾個價位的尾數不會剛好等於收盤
      final ticks = [for (var i = 1; i < 20; i++) (1000 + i * 5) / 100];

      test('收盤跟均線一樣高不算在上面或下面：昨天一樣高，今天離開不是穿越', () {
        for (final price in ticks) {
          final onTheLine = [
            for (var ago = 70; ago > 0; ago--) bar(ago, price),
          ];
          expect(
            [
              rings(AlertParams.typeCrossAboveMa, [
                ...onTheLine,
                bar(0, price + 1),
              ], target: 60),
              rings(AlertParams.typeCrossBelowMa, [
                ...onTheLine,
                bar(0, price - 1),
              ], target: 60),
            ],
            [false, false],
            reason: '$price',
          );
        }
      });

      test('昨天在均線下、今天回到跟均線一樣高，算站上；跌破反過來', () {
        for (final price in ticks) {
          List<DailyPriceEntry> backTo(double yesterday) => [
            for (var ago = 70; ago > 2; ago--) bar(ago, price),
            bar(2, price * 2 - yesterday),
            bar(1, yesterday),
            bar(0, price),
          ];
          expect(
            [
              rings(
                AlertParams.typeCrossAboveMa,
                backTo(price - 0.5),
                target: 60,
              ),
              rings(
                AlertParams.typeCrossBelowMa,
                backTo(price + 0.5),
                target: 60,
              ),
            ],
            [true, true],
            reason: '$price',
          );
        }
      });

      test('以前存下的 0 日、1 日均線不會響，也不會出錯', () {
        for (final target in [0.5, 1.0]) {
          for (final close in [103.0, 97.0]) {
            for (final type in [
              AlertParams.typeCrossAboveMa,
              AlertParams.typeCrossBelowMa,
            ]) {
              expect(
                rings(type, leaving(100, close), target: target),
                isFalse,
                reason: '$type $target 收 $close',
              );
            }
          }
        }
      });
    });

    group('設定之前的收盤不算，不會一設就響', () {
      final afterClose = today.add(const Duration(hours: 13, minutes: 30));
      final beforeClose = afterClose.subtract(const Duration(minutes: 1));
      // 多給一天：下面有一條會拿掉一天的成交
      final flat = [
        for (var ago = kNewHighLowMinHistoryDays + 1; ago > 1; ago--)
          bar(ago, 100),
      ];

      // 每一種都是 [0] 那天發生的
      final happened = <(String, double, List<DailyPriceEntry>)>[
        (AlertParams.typeBreakSupport, 0, [...swinging(until: 53), bar(0, 99)]),
        (
          AlertParams.typeBreakResistance,
          0,
          [...swinging(until: 59), bar(0, 111)],
        ),
        (AlertParams.typeWeek52High, 0, [...flat, bar(1, 100), bar(0, 105)]),
        (AlertParams.typeWeek52Low, 0, [...flat, bar(1, 100), bar(0, 95)]),
        (AlertParams.typeCrossAboveMa, 60, [...flat, bar(1, 99), bar(0, 103)]),
        (AlertParams.typeCrossBelowMa, 60, [...flat, bar(1, 101), bar(0, 97)]),
        (
          AlertParams.typeKdGoldenCross,
          0,
          [
            for (var ago = 30; ago > 0; ago--) bar(ago, 100.0 + ago),
            bar(0, 120),
          ],
        ),
        (
          AlertParams.typeKdDeathCross,
          0,
          [
            for (var ago = 30; ago > 0; ago--) bar(ago, 100.0 - ago),
            bar(0, 80),
          ],
        ),
      ];

      for (final (type, target, history) in happened) {
        test('$type：那天收盤前設的會響，收盤後才設的不會', () {
          expect(
            [
              rings(type, history, target: target, setAt: beforeClose),
              rings(type, history, target: target, setAt: afterClose),
            ],
            [true, false],
          );
        });
      }

      test('中間有幾天沒成交，還是看對日期', () {
        for (final (type, target, history) in happened) {
          final halted = [
            for (final (i, p) in history.indexed)
              i == history.length - 8
                  ? DailyPriceEntry(symbol: p.symbol, date: p.date)
                  : p,
          ];
          expect(
            [
              rings(type, halted, target: target, setAt: beforeClose),
              rings(type, halted, target: target, setAt: afterClose),
            ],
            [true, false],
            reason: type,
          );
        }
      });

      test('昨天才穿越：昨天收盤前設的，今天補響；昨天收盤後才設的不會', () {
        final yesterday = afterClose.subtract(const Duration(days: 1));
        for (final (type, target, history) in happened) {
          // 只有穿越類會回頭看前一天
          if (!const {
            AlertParams.typeCrossAboveMa,
            AlertParams.typeCrossBelowMa,
            AlertParams.typeKdGoldenCross,
            AlertParams.typeKdDeathCross,
          }.contains(type)) {
            continue;
          }
          final crossedYesterday = [
            for (final p in history)
              p.copyWith(date: p.date.subtract(const Duration(days: 1))),
            bar(0, history.last.close!),
          ];
          expect(
            [
              rings(
                type,
                crossedYesterday,
                target: target,
                setAt: yesterday.subtract(const Duration(minutes: 1)),
              ),
              rings(type, crossedYesterday, target: target, setAt: yesterday),
            ],
            [true, false],
            reason: type,
          );
        }
      });
    });
  });
}
