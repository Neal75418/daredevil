// 上下檔比的倍數：顯示用無條件捨去，不用四捨五入
//
// 讀的人會拿畫面上的倍數跟 1 比：小於 1 是下檔空間比較大。四捨五入會把
// 0.96 顯示成「1.0 倍」，看起來上下檔相當，實際上下檔比較大。捨去後的值
// 不會大於原值，所以「顯示值小於 1」跟「原值小於 1」一定同時成立；對上檔
// 空間也是保守的估計（誤差不到 0.1，文案寫「約」）。
//
// 捨去後是 0.0 時不寫「0.0 倍」（上檔空間不是零），改寫「不到 0.1 倍」。
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/calibrated_scores/horizon.dart';
import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/domain/services/analysis_summary_service.dart';

import '../../helpers/analysis_data_generators.dart';
import '../../helpers/price_data_generators.dart';

void main() {
  const service = AnalysisSummaryService();
  final date = DateTime(2026, 7, 24);

  List<LocalizableString> riskRewardLines({
    required double close,
    required double support,
    required double resistance,
  }) {
    final result = service.generate(
      analysis: createTestAnalysis(
        trendState: 'DOWN',
        score: 20,
        supportLevel: support,
        resistanceLevel: resistance,
      ),
      reasons: [createTestReason(reasonType: 'ROE_EXCELLENT', ruleScore: 8)],
      latestPrice: createTestPrice(date: date, close: close),
      priceChange: -1.0,
      institutionalHistory: [],
      revenueHistory: [],
      latestPER: null,
      horizon: Horizon.short,
    );
    return [
      for (final p in result.overallParts)
        if (p.key.startsWith('summary.overallRiskReward')) p,
    ];
  }

  String? ratioFor({
    required double close,
    required double support,
    required double resistance,
  }) {
    final lines = riskRewardLines(
      close: close,
      support: support,
      resistance: resistance,
    );
    return lines.isEmpty ? null : lines.single.namedArgs['ratio'];
  }

  test('🚨 1.9630 顯示「1.9」，不進位成「2.0」', () {
    // (241.0 - 214.5) / (214.5 - 201.0) = 1.9630
    expect(ratioFor(close: 214.5, support: 201.0, resistance: 241.0), '1.9');
  });

  test('🚨 0.96 顯示「0.9」，不進位成「1.0」', () {
    // 上檔 9.6、下檔 10.0
    expect(
      ratioFor(close: 100.0, support: 90.0, resistance: 109.6),
      '0.9',
      reason: '顯示 1.0 倍會被讀成上下檔相當，實際上下檔比較大',
    );
  });

  test('對照組：2.3333 顯示「2.3」、1.05 顯示「1.0」', () {
    expect(ratioFor(close: 206.0, support: 198.5, resistance: 223.5), '2.3');
    expect(ratioFor(close: 191.0, support: 181.0, resistance: 201.5), '1.0');
  });

  test('邊界：恰好是整數倍時不被捨去到下一格', () {
    expect(ratioFor(close: 100.0, support: 90.0, resistance: 120.0), '2.0');
    expect(ratioFor(close: 100.0, support: 90.0, resistance: 110.0), '1.0');
  });

  // 捨去要先消除浮點誤差：`(rr * 10).floor()` 在原值恰好是 x.x 時會被上檔／
  // 下檔相除的誤差咬到（0.6 算成 0.5999999999999999 → 0.5），整整掉一格。
  test('🚨 原值恰好是 x.x 時不因浮點誤差掉一格', () {
    // 6.7 * 0.6 / 6.7 在 IEEE 754 下算出 0.5999999999999999
    expect(
      ratioFor(
        close: 100.0,
        support: 100.0 - 6.7,
        resistance: 100.0 + 6.7 * 0.6,
      ),
      '0.6',
      reason: '直接 floor 會顯示 0.5',
    );

    // 0.1 * 0.7 / 0.1 → 0.6999999999999998
    expect(
      ratioFor(
        close: 100.0,
        support: 100.0 - 0.1,
        resistance: 100.0 + 0.1 * 0.7,
      ),
      '0.7',
      reason: '直接 floor 會顯示 0.6',
    );
  });

  test('🚨 不到 0.1 倍時不寫「0.0 倍」', () {
    // 上檔 0.3、下檔 10：0.03 倍
    final tiny = riskRewardLines(
      close: 100.0,
      support: 90.0,
      resistance: 100.3,
    );
    // 上檔 0.99、下檔 10：0.099 倍
    final justUnder = riskRewardLines(
      close: 100.0,
      support: 90.0,
      resistance: 100.99,
    );

    for (final lines in [tiny, justUnder]) {
      expect(lines.single.key, 'summary.overallRiskRewardBelowTenth');
      expect(lines.single.namedArgs, isEmpty);
    }
  });

  test('邊界：剛好 0.1 倍時照寫倍數', () {
    final lines = riskRewardLines(
      close: 100.0,
      support: 90.0,
      resistance: 101.0,
    );

    expect(lines.single.key, 'summary.overallRiskReward');
    expect(lines.single.namedArgs, {'ratio': '0.1'});
  });

  test('🚨 整段區間：顯示值不大於原值、差不到 0.1，跟 1 的大小關係與原值相同', () {
    const downside = 10.0;
    final offenders = <String>[];
    var checked = 0;
    // 上檔 4.0 ~ 30.0 每 0.05 一步 → 原值 0.40 ~ 3.00
    for (var i = 80; i <= 600; i++) {
      // 用整數算出原值，避免拿有浮點誤差的值當標準：原值 × 1000 ＝ i × 5
      final exactThousandths = i * 5;
      final upside = i * 0.05;
      final shown = double.parse(
        ratioFor(
          close: 100.0,
          support: 100.0 - downside,
          resistance: 100.0 + upside,
        )!,
      );
      final shownThousandths = (shown * 10).round() * 100;
      final label = '原值 ${exactThousandths / 1000} 顯示 $shown';
      checked++;

      if (shownThousandths > exactThousandths) {
        offenders.add('$label：比原值大');
      }
      if (exactThousandths - shownThousandths >= 100) {
        offenders.add('$label：少了一格以上');
      }
      if ((shownThousandths < 1000) != (exactThousandths < 1000)) {
        offenders.add('$label：跟 1 的大小關係相反');
      }
    }

    expect(checked, 521);
    expect(offenders.take(8), isEmpty, reason: '共 ${offenders.length} 處');
  });
}
