import 'package:drift/drift.dart' show Value;

import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/analysis/support_resistance_service.dart';
import 'package:daredevil/domain/services/price_restorer.dart';

/// 畫面顯示的支撐、壓力：停牌分割、減資過的股票，用還原後的價格重新找。
///
/// `daily_analysis` 存的是每日評分用原始價格找的，換價位前後的高低點混在一起：
/// 3714 減資後跌到 69.8，存的支撐 60.0 是減資前的低點，換算後是 101.8、在現價
/// 之上。所以不能拿存下的乘上比例，要重新找。
///
/// 存下的不改：突破、跌破等評分規則用的就是它。
abstract final class DisplayLevels {
  /// 把 [analysis] 的支撐、壓力換成重新找的，是分析日的價位；沒換過價位時回傳
  /// [analysis] 本身。
  ///
  /// [history] 為同一檔到分析日為止的升冪價格序列，要含沒成交的列，範圍要跟
  /// 評分讀的一樣（`RuleParams.historyRequiredDays` 天）：關卡的挑選看高低點落在
  /// 整段的哪個位置，範圍不同時，跟換價位無關的關卡也會變。
  static DailyAnalysisEntry? of(
    DailyAnalysisEntry? analysis,
    List<DailyPriceEntry> history,
  ) {
    if (analysis == null) return null;
    final restored = PriceRestorer.restore(history);
    if (identical(restored, history)) return analysis;

    // 跟評分一樣不含分析日那一根
    final (support, resistance) = SupportResistanceService()
        .findSupportResistance(restored.sublist(0, restored.length - 1));
    return analysis.copyWith(
      supportLevel: Value(support),
      resistanceLevel: Value(resistance),
    );
  }

  /// [day] 當時的價位是 [history] 最後一天的幾倍：一拆八之前是 8，沒換過價位是
  /// 1。那天沒有收盤價時看之前最近的一天。
  ///
  /// [of] 找出來的支撐、壓力乘上它，才能跟那一天的價格放在一起看。
  static double scaleOn(List<DailyPriceEntry> history, DateTime? day) {
    if (day == null) return 1;
    final restored = PriceRestorer.restore(history);
    if (identical(restored, history)) return 1;
    for (var i = history.length - 1; i >= 0; i--) {
      final close = history[i].close;
      if (close == null || close <= 0) continue;
      if (DateContext.isBeforeOrEqual(history[i].date, day)) {
        return close / restored[i].close!;
      }
    }
    return 1;
  }
}
