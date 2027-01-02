import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/price_restorer.dart';

/// 釘選價與之後的收盤價，換算成同一個價位。
///
/// 釘選之後停牌分割、減資過的，釘選那天的收盤跟現在的差了好幾倍：0053 在
/// 2026-12-08 一拆八，分割前釘選的直接相比是跌 88%，滿 40 個交易日就會判失效。
abstract final class ThesisPrices {
  /// [prices] 為釘選日（含）起的升冪價格序列，要含沒成交的列（[PriceRestorer]）。
  /// [referencePrice] 是第一列那天的收盤；那天事後更正成沒有收盤價的，當作之後
  /// 第一個有收盤價的價位。
  ///
  /// 回傳最後一個收盤價的價位：[closes] 跟 [prices] 一樣長。沒換過價位時兩個都
  /// 是原本的數字。
  static ({double reference, List<double?> closes}) restore(
    double referencePrice,
    List<DailyPriceEntry> prices,
  ) {
    final restored = PriceRestorer.restore(prices);
    final closes = [for (final p in restored) p.close];
    if (identical(restored, prices)) {
      return (reference: referencePrice, closes: closes);
    }

    final first = prices.indexWhere((p) => p.close != null);
    return (
      reference: referencePrice * (closes[first]! / prices[first].close!),
      closes: closes,
    );
  }
}
