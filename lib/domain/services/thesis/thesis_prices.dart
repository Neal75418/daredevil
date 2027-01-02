import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/price_restorer.dart';

/// 釘選價與之後的收盤價，換算成同一個價位。
///
/// 釘選之後停牌分割、減資過的，釘選那天的收盤跟現在的差了好幾倍：0053 在
/// 2026-12-08 一拆八，分割前釘選的直接相比是跌 88%，滿 40 個交易日就會判失效。
abstract final class ThesisPrices {
  /// [prices] 為釘選日（含）起的升冪價格序列，要含沒成交的列（[PriceRestorer]）。
  /// [pinnedAt] 是按下釘選的時刻（`createdAt`），不是釘選日。
  ///
  /// 回傳最後一個收盤價的價位：[closes] 跟 [prices] 一樣長。沒換過價位時兩個都
  /// 是原本的數字。
  static ({double reference, List<double?> closes}) restore(
    double referencePrice,
    List<DailyPriceEntry> prices, {
    required DateTime pinnedAt,
  }) {
    final restored = PriceRestorer.restore(prices);
    final closes = [for (final p in restored) p.close];
    if (identical(restored, prices)) {
      return (reference: referencePrice, closes: closes);
    }

    final day = _referenceDay(referencePrice, prices, pinnedAt);
    return (
      reference: referencePrice * (closes[day]! / prices[day].close!),
      closes: closes,
    );
  }

  /// 釘選價是哪一列的收盤。
  ///
  /// 多半是第一列，但釘選日是那檔最近的分析日，可能比按下釘選早幾個月；釘選價是
  /// 按下當時最新的收盤，所以從 [pinnedAt] 往回找第一個一樣的。往後找會碰到換價位
  /// 之前剛好同價的列，多換算一次。
  /// 找不到一樣的（收盤價事後更正過）就當作 [pinnedAt] 以前最後一個有收盤價的列，
  /// 都沒有才用之後的第一個。
  static int _referenceDay(
    double referencePrice,
    List<DailyPriceEntry> prices,
    DateTime pinnedAt,
  ) {
    bool known(DailyPriceEntry p) =>
        p.close != null && !p.date.isAfter(pinnedAt);

    final same = prices.lastIndexWhere(
      (p) => known(p) && (p.close! - referencePrice).abs() < 0.005,
    );
    if (same >= 0) return same;
    final last = prices.lastIndexWhere(known);
    return last >= 0 ? last : prices.indexWhere((p) => p.close != null);
  }
}
