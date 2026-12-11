import 'package:daredevil/core/constants/transaction_types.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/data/database/app_database.dart';

/// 交易紀錄的計算順序：日曆日 → 同一天的股數調整排最前 → 原始日期（含時刻）
/// → 建立時間 → id。
///
/// 持股重算、期間報酬、收盤摘要的進場日、新增交易表單的「這天交易前持有」
/// 提示要共用這個順序。股數調整的調整後股數是「公司行動生效後、當天交易之前」
/// 的股數，所以同一天排最前。沒有股數調整時，這個順序跟
/// `getTransactionsForSymbol` 的「日期 → 建立時間」相同。
///
/// 放在 data 層：參數是 data 層的型別，放 core 會被分層守門擋下。
int comparePortfolioTransactions(
  PortfolioTransactionEntry a,
  PortfolioTransactionEntry b,
) {
  final byDay = DateContext.normalize(
    a.date,
  ).compareTo(DateContext.normalize(b.date));
  if (byDay != 0) return byDay;
  final aIsAdjust = a.txType == TransactionTypes.adjust;
  if (aIsAdjust != (b.txType == TransactionTypes.adjust)) {
    return aIsAdjust ? -1 : 1;
  }
  final byDate = a.date.compareTo(b.date);
  if (byDate != 0) return byDate;
  final byCreated = a.createdAt.compareTo(b.createdAt);
  if (byCreated != 0) return byCreated;
  return a.id.compareTo(b.id);
}

/// 依 [comparePortfolioTransactions] 排好的新 list（不動傳入的集合）
List<PortfolioTransactionEntry> sortPortfolioTransactions(
  Iterable<PortfolioTransactionEntry> transactions,
) => [...transactions]..sort(comparePortfolioTransactions);

/// [day] 那天的交易之前持有的股數：照計算順序走日期早於 [day]（日曆日）的
/// 交易，略過 id 是 [excludeId] 的那筆（編輯中的交易）。買進與股票股利加、
/// 賣出減，股數調整把持股設成調整後股數，現金股利不影響股數。
double sharesHeldBefore(
  Iterable<PortfolioTransactionEntry> transactions,
  DateTime day, {
  int? excludeId,
}) {
  final cutoff = DateContext.normalize(day);
  var held = 0.0;
  for (final tx in sortPortfolioTransactions(transactions)) {
    if (!DateContext.normalize(tx.date).isBefore(cutoff)) break;
    if (tx.id == excludeId) continue;
    switch (tx.txType) {
      case TransactionTypes.buy || TransactionTypes.dividendStock:
        held += tx.quantity;
      case TransactionTypes.sell:
        held -= tx.quantity;
      case TransactionTypes.adjust:
        held = tx.quantity;
    }
  }
  return held;
}
