import 'dart:math' as math;

import 'package:daredevil/core/constants/portfolio_params.dart';
import 'package:daredevil/core/constants/transaction_types.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/portfolio_transaction_order.dart';
import 'package:meta/meta.dart';

/// 從交易紀錄換算年化報酬。
///
/// 把投資當成一個戶頭：買進的錢存進去，賣出、現金股利、退還股款的錢提出來，
/// 餘額用同一個年報酬率複利成長，讓最後的餘額剛好等於現在的市值，那個報酬率
/// 就是年化。餘額不成長的時候有兩種：
/// - 餘額是負的：拿回來的比存進去的還多，錢已經不在股票裡
/// - 空手：收盤後沒有任何持股
///
/// 這兩種都沒有時，就是 XIRR。XIRR 在這兩種時候也照樣滾：短期獲利賣光、空手
/// 幾年再進場，算出來的幾乎只剩那段短期報酬的外推，還可能有好幾個解。
///
/// 同一天的錢先互抵才算餘額，當天買賣、同一天換股都不受輸入先後影響。交易日
/// 可能晚於資料日（當天的收盤還沒寫入就記了交易），那些交易當成發生在資料日。
class InvestedCapital {
  InvestedCapital(
    Iterable<PortfolioTransactionEntry> transactions, {
    required DateTime end,
  }) : _end = _dayNumber(end) {
    final byDay = <int, List<PortfolioTransactionEntry>>{};
    for (final tx in sortPortfolioTransactions(transactions)) {
      final day = math.min(_dayNumber(tx.date), _end);
      (byDay[day] ??= []).add(tx);
    }
    final days = byDay.keys.toList();
    final holdings = <String, _Holding>{};
    for (final (i, MapEntry(key: day, value: entries))
        in byDay.entries.indexed) {
      var paid = 0.0;
      for (final tx in entries) {
        paid += (holdings[tx.symbol] ??= _Holding()).apply(tx);
      }
      _periods.add((
        start: day,
        end: i + 1 < days.length ? days[i + 1] : _end,
        paid: paid,
        costChanges: {
          for (final symbol in entries.map((tx) => tx.symbol).toSet())
            symbol: holdings[symbol]!.closeDay(),
        },
        holding: holdings.values.any((h) => h.quantity > 0),
      ));
    }
  }

  /// 資料日（[_dayNumber]）
  final int _end;

  /// 每個有交易的日子到下一個有交易的日子（最後一段到資料日），依日期排：
  /// - paid：第一天淨拿出來的錢，拿回來的比較多時是負的
  /// - costChanges：第一天收盤後，有交易的每一檔成本怎麼變
  /// - holding：這段期間有沒有持股
  final _periods =
      <
        ({
          int start,
          int end,
          double paid,
          Map<String, _CostChange> costChanges,
          bool holding,
        })
      >[];

  /// 年化報酬，回小數（0.1＝每年 10%），虧光是 -1。[marketValue] 是資料日的持股
  /// 市值。
  ///
  /// 換算沒有意義時回 null（[investedDays] 的兩個天數）：
  /// - 本金平均沒放滿 `PortfolioParams.minAnnualizeDays`：算出來的是短期報酬的
  ///   外推
  /// - 本金最多的時候沒放滿 `PortfolioParams.minPeakInvestedDays`：例如小額放了
  ///   很久、最近才加碼好幾倍，加碼後幾天的漲跌會被放大成一整年的
  ///
  /// 沒有報酬率能解時也回 null：沒有自己的錢放過夜，或資料日當天賠掉的超過市值
  double? annualReturn(double marketValue) {
    // 之前的錢全部賠光也還比市值多：市值是 0、有本金放過夜才是 -100%
    if (_balanceAt(0) >= marketValue) {
      final lostEverything = marketValue <= 0 && investedDays(1).average > 0;
      return lostEverything &&
              _end - _periods.first.start >= PortfolioParams.minAnnualizeDays
          ? -1
          : null;
    }

    // 一年後變成幾倍。餘額隨倍數遞增，先找出夠大的倍數再二分
    var low = 0.0;
    var high = 1.0;
    while (_balanceAt(high) < marketValue) {
      high *= 2;
      if (high.isInfinite) return null;
    }
    for (var i = 0; i < _bisections; i++) {
      final middle = (low + high) / 2;
      if (_balanceAt(middle) > marketValue) {
        high = middle;
      } else {
        low = middle;
      }
    }

    final (:average, :atPeak) = investedDays(low);
    return average + PortfolioParams.investedDaysTolerance >=
                PortfolioParams.minAnnualizeDays &&
            atPeak >= PortfolioParams.minPeakInvestedDays
        ? low - 1
        : null;
  }

  /// 每年變成 [growth] 倍時，本金放了幾天。只買一次時兩個都是持有天數。
  /// - average：平均放了幾天，(Σ 本金 × 天數)² ÷ Σ(本金² × 天數)
  /// - atPeak：Σ 本金 × 天數 ÷ 最近 `PortfolioParams.peakLookbackDays` 天內最多
  ///   的本金。天數愈少，當時的漲跌對年化的影響愈大：半年時，市值動 1%，
  ///   「一年後變成幾倍」大約動 2%
  ///
  /// 本金是餘額扣掉之前的獲利（÷ 累計成長倍數），最多算到留在股票裡的成本：
  /// 停損後沒拿回來的錢不算還在投入。成本在買進那天也先扣掉之前的獲利，同一筆
  /// 錢賺很多倍後換股，本金不會變大。
  @visibleForTesting
  ({double average, double atPeak}) investedDays(double growth) {
    var balance = 0.0;
    var grown = 1.0;
    final costs = <String, double>{};
    var sum = 0.0;
    var squares = 0.0;
    var peak = 0.0;
    for (final period in _periods) {
      balance += period.paid;
      for (final MapEntry(key: symbol, value: change)
          in period.costChanges.entries) {
        final refunded = (costs[symbol] ?? 0) - change.refund / grown;
        costs[symbol] =
            math.max(0, refunded) * change.kept + change.added / grown;
      }
      final principal = math.min(
        math.max(0.0, balance) / grown,
        costs.values.fold(0.0, (total, cost) => total + cost),
      );
      final days = period.end - period.start;
      sum += principal * days;
      squares += principal * principal * days;
      if (period.end >= _end - PortfolioParams.peakLookbackDays) {
        peak = math.max(peak, principal);
      }
      if (period.holding && balance > 0) {
        final growthOverPeriod = _growthOver(growth, days);
        balance *= growthOverPeriod;
        grown *= growthOverPeriod;
      }
    }
    return (average: sum * sum / squares, atPeak: sum / peak);
  }

  /// 每年變成 [growth] 倍時，資料日的餘額
  double _balanceAt(double growth) {
    var balance = 0.0;
    for (final period in _periods) {
      balance += period.paid;
      if (period.holding && balance > 0) {
        balance *= _growthOver(growth, period.end - period.start);
      }
    }
    return balance;
  }

  static double _growthOver(double growth, int days) =>
      math.pow(growth, days / PortfolioParams.daysPerYear).toDouble();

  /// 二分的次數：區間縮到原本的 2^-60，跟 double 的精度差不多
  static const _bisections = 60;
}

/// 一檔股票當天的成本變化，依序：減掉 refund（退還的股款，最低到 0）、乘上
/// kept（賣出後剩下的比例）、加上 added（買進的成本）
typedef _CostChange = ({double refund, double kept, double added});

/// 一檔股票的股數，與當天累計的買賣
class _Holding {
  /// 股數小於等於這個值當成 0（小數股加總留下的浮點殘量）
  static const _quantityEpsilon = 1e-9;

  double quantity = 0;

  double _bought = 0;
  double _boughtCost = 0;
  double _sold = 0;
  double _refund = 0;

  /// 記一筆交易，回這筆拿出來的錢；拿回來的是負的
  double apply(PortfolioTransactionEntry tx) {
    switch (tx.txType) {
      case TransactionTypes.buy:
        final paid = tx.quantity * tx.price + tx.fee;
        _bought += tx.quantity;
        _boughtCost += paid;
        return paid;
      case TransactionTypes.sell:
        _sold += tx.quantity;
        return tx.fee + tx.tax - tx.quantity * tx.price;
      case TransactionTypes.dividendStock:
        quantity += tx.quantity;
      case TransactionTypes.dividendCash:
        return -tx.quantity;
      case TransactionTypes.adjust:
        quantity = tx.quantity;
        _refund += tx.price;
        return -tx.price;
    }
    return 0;
  }

  /// 當天的買賣互抵後，多買的加成本、多賣的依比例減成本
  _CostChange closeDay() {
    final change = _bought - _sold;
    final remaining = quantity + change;
    final left = remaining > _quantityEpsilon ? remaining : 0.0;
    final result = (
      refund: _refund,
      kept: change < 0 && quantity > 0 ? left / quantity : 1.0,
      added: change > _quantityEpsilon ? _boughtCost * change / _bought : 0.0,
    );
    quantity = left;
    _bought = _boughtCost = _sold = _refund = 0;
    return result;
  }
}

/// 日曆日的序號（天）。用 UTC 算，相減不受裝置時區的日光節約影響
int _dayNumber(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/
    Duration.millisecondsPerDay;
