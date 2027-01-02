import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/models/dividend_context.dart';
import 'package:daredevil/domain/services/dividend_adjuster.dart';

/// 把歷史價格換算到最後一個收盤價的價位，跨過分割、減資、除權息的漲跌才能直接比。
///
/// `daily_price` 存交易所的原始收盤價。0053 在 2026-12-08 一拆八，前一個收盤
/// 214.75、當天收 24.96，直接相比是跌 88%，實際跌 7%。
///
/// 換算比例用交易所每天公布的平盤價（收盤 − 漲跌價差）÷ 前一個收盤：換了價位
/// 的那天，平盤價已經是新的價位。現金增資不調整平盤價，所以不換算。
///
/// 給畫面、提醒與釘選追蹤用，評分不用：大盤判定與訊號規則是用原始價格校準的，仍讀
/// 原始價格。
abstract final class PriceRestorer {
  /// [prices] 為同一檔的升冪價格序列，要含沒成交、收盤是空的列：停牌靠缺了
  /// 哪幾天來認，先去掉空的列會把沒成交當成停牌。回傳同長度、同順序的序列，
  /// 沒有要換算的就回傳 [prices] 本身。
  ///
  /// 分割與減資從價格自己看得出來，一律換算。除權息要給 [dividends] 才換算，
  /// 只給有配發的列（`getDividendDistributionsBatch`），範圍可以比 [prices] 大。
  static List<DailyPriceEntry> restore(
    List<DailyPriceEntry> prices, {
    List<DividendDistributionEntry> dividends = const [],
  }) {
    if (prices.isEmpty) return prices;
    return DividendAdjuster.adjust(
      prices,
      _events(prices, dividends),
      asOf: prices.last.date,
    );
  }

  /// 每兩個相鄰的收盤價之間換了價位的每一次。
  ///
  /// 平盤價跟前一個收盤不同，不一定是換價位：
  /// - 前幾天沒有成交，平盤價改用買賣報價。那幾天有列、只是沒有收盤價；停牌
  ///   是整列都沒有
  /// - 興櫃轉上市櫃，平盤價是承銷價。興櫃的列沒有漲跌價差
  /// - 資料庫漏了一兩天，平盤價是漏掉那天的收盤
  ///
  /// 所以只有兩種情況照平盤價換算：停牌之後恢復買賣（含停牌期間的除權息），
  /// 或中間有除權息、前後兩個交易日都有成交。有除權息但平盤價不能用時，改用
  /// 配發表的參考價；它含現金增資那一段，跟平盤價多半只差一點。
  static List<DividendPriceEvent> _events(
    List<DailyPriceEntry> prices,
    List<DividendDistributionEntry> dividends,
  ) {
    final exDays = [
      for (final d in dividends) (day: DateContext.normalize(d.exDate), row: d),
    ];
    final events = <DividendPriceEvent>[];
    int? before;
    for (var i = 0; i < prices.length; i++) {
      final close = prices[i].close;
      if (close == null || close <= 0) continue;
      final from = before;
      before = i;
      if (from == null) continue;

      final last = prices[from];
      final exDividends = exDays.isEmpty
          ? const <DividendDistributionEntry>[]
          : _between(exDays, last.date, prices[i].date);
      final base = _basePrice(last, prices[i]);
      final moved = base != null && (base - last.close!).abs() > _roundingSlack;
      if (!moved && exDividends.isEmpty) continue;

      final baseUsable =
          base != null &&
          (_hasGap(prices, from, i, days: _minHaltDays) ||
              exDividends.isNotEmpty &&
                  i == from + 1 &&
                  !_hasGap(prices, from, i, days: 1));
      if (baseUsable) {
        if (moved) {
          events.add(
            DividendPriceEvent(
              exDate: prices[i].date,
              closeBefore: last.close!,
              referencePrice: base,
            ),
          );
        }
        continue;
      }
      for (final d in exDividends) {
        if ((d.closeBefore, d.referencePrice) case (
          final closeBefore?,
          final reference?,
        ) when closeBefore > 0 && reference > 0) {
          events.add(
            DividendPriceEvent(
              exDate: d.exDate,
              closeBefore: closeBefore,
              referencePrice: reference,
            ),
          );
        }
      }
    }
    return events;
  }

  /// 除權息日在 [after] 之後、[until] 以前（含）的列，以日期比較
  static List<DividendDistributionEntry> _between(
    List<({DateTime day, DividendDistributionEntry row})> exDays,
    DateTime after,
    DateTime until,
  ) {
    final from = DateContext.normalize(after);
    final to = DateContext.normalize(until);
    return [
      for (final (:day, :row) in exDays)
        if (day.isAfter(from) && !day.isAfter(to)) row,
    ];
  }

  /// [current] 那天的平盤價；不知道、或前一列 [last] 在興櫃時回 null
  static double? _basePrice(DailyPriceEntry last, DailyPriceEntry current) {
    final change = current.priceChange;
    if (last.priceChange == null || change == null) return null;
    final base = current.close! - change;
    return base > 0 ? base : null;
  }

  /// 收盤減漲跌的浮點誤差；價格最小單位是 0.01
  static const _roundingSlack = 0.005;

  /// 連續幾個交易日整列都沒有才算停牌：停牌換價位的量到最短 4 天，資料庫漏抓
  /// 的量到 1 天。資料庫連漏 3 天以上時分不出來，會當成停牌，補齊後恢復
  static const _minHaltDays = 3;

  /// 第 [from] 列到第 [to] 列之間，有沒有連續 [days] 個交易日整列都沒有
  static bool _hasGap(
    List<DailyPriceEntry> prices,
    int from,
    int to, {
    required int days,
  }) {
    for (var i = from + 1; i <= to; i++) {
      final earliestMissing = TaiwanCalendar.subtractTradingDays(
        DateContext.normalize(prices[i].date),
        days,
      );
      if (earliestMissing.isAfter(DateContext.normalize(prices[i - 1].date))) {
        return true;
      }
    }
    return false;
  }
}
