import 'dart:math' as math;

import 'package:drift/drift.dart';

import 'package:daredevil/core/constants/analysis_params.dart';
import 'package:daredevil/core/constants/transaction_types.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/share_allocation.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/portfolio_transaction_order.dart';

/// 投資組合 Repository
///
/// 管理持倉與交易紀錄，使用 FIFO 方法計算損益。
class PortfolioRepository {
  PortfolioRepository({required AppDatabase database}) : _db = database;

  final AppDatabase _db;

  /// 台灣券商手續費率（0.1425%）
  static const double brokerageFeeRate = AnalysisParams.brokerageFeeRate;

  /// 台灣證交稅率（0.3%）
  static const double transactionTaxRate = AnalysisParams.transactionTaxRate;

  // ==================================================
  // 交易操作
  // ==================================================

  /// 計算建議手續費
  static double calculateFee(double quantity, double price) {
    final fee = quantity * price * brokerageFeeRate;
    return fee < AnalysisParams.minBrokerageFee
        ? AnalysisParams.minBrokerageFee
        : fee;
  }

  /// 計算建議交易稅（僅賣出）
  static double calculateTax(double quantity, double price) {
    return quantity * price * transactionTaxRate;
  }

  /// 新增買進交易
  Future<void> addBuyTransaction({
    required String symbol,
    required DateTime date,
    required double quantity,
    required double price,
    double? fee,
    String? note,
  }) async {
    _validateTrade(quantity, price);

    final actualFee = fee ?? calculateFee(quantity, price);

    await _wrapTransaction('addBuy', symbol, () async {
      await _db.insertTransaction(
        PortfolioTransactionCompanion.insert(
          symbol: symbol,
          txType: 'BUY',
          date: date,
          quantity: quantity,
          price: price,
          fee: Value(actualFee),
          note: Value(note),
        ),
      );
      await _recalculatePosition(symbol);
    });
  }

  /// 新增賣出交易
  ///
  /// 寫入後照日期重走 FIFO：賣出當下的持股不夠時拋出 [ValidationException]
  /// (`portfolio.sellExceedsHolding`)；賣光後碰到較晚的股數調整時拋
  /// `portfolio.adjustWithoutHolding`。兩種都會 rollback。不拿「目前」持股數
  /// 先比：中間有股數調整時，目前的股數跟賣出當下不同（見 [_applyAdjustment]）。
  Future<void> addSellTransaction({
    required String symbol,
    required DateTime date,
    required double quantity,
    required double price,
    double? fee,
    double? tax,
    String? note,
  }) async {
    _validateTrade(quantity, price);

    final actualFee = fee ?? calculateFee(quantity, price);
    final actualTax = tax ?? calculateTax(quantity, price);

    await _wrapTransaction('addSell', symbol, () async {
      await _db.insertTransaction(
        PortfolioTransactionCompanion.insert(
          symbol: symbol,
          txType: 'SELL',
          date: date,
          quantity: quantity,
          price: price,
          fee: Value(actualFee),
          tax: Value(actualTax),
          note: Value(note),
        ),
      );
      await _recalculatePosition(symbol);
    });
  }

  /// 新增股利交易
  Future<void> addDividendTransaction({
    required String symbol,
    required DateTime date,
    required double amount,
    required bool isCash,
    String? note,
  }) async {
    _validateDividend(amount);

    await _wrapTransaction('addDividend', symbol, () async {
      await _db.insertTransaction(
        PortfolioTransactionCompanion.insert(
          symbol: symbol,
          txType: isCash ? 'DIVIDEND_CASH' : 'DIVIDEND_STOCK',
          date: date,
          quantity: amount, // 股利金額或股數
          price: 0,
          note: Value(note),
        ),
      );
      await _recalculatePosition(symbol);
    });
  }

  /// 新增股數調整（分割、面額變更、減資）
  ///
  /// [sharesAfter] 是調整後的整個持股股數（不是變動量），[refund] 是退還股款
  /// 總額（元，沒有退款是 0）。日期存成當天午夜；持股怎麼重算見
  /// [_applyAdjustment]。
  Future<void> addAdjustTransaction({
    required String symbol,
    required DateTime date,
    required int sharesAfter,
    required double refund,
    String? note,
  }) async {
    _validateAdjustment(sharesAfter.toDouble(), refund);

    await _wrapTransaction('addAdjust', symbol, () async {
      await _db.insertTransaction(
        PortfolioTransactionCompanion.insert(
          symbol: symbol,
          txType: TransactionTypes.adjust,
          date: DateContext.normalize(date),
          quantity: sharesAfter.toDouble(),
          price: refund,
          fee: const Value(0),
          tax: const Value(0),
          note: Value(note),
        ),
      );
      await _recalculatePosition(symbol);
    });
  }

  /// 買進、賣出的數值檢查。新增與修改共用。
  static void _validateTrade(double quantity, double price) {
    if (quantity <= 0) {
      throw const ValidationException('portfolio.quantityMustBePositive');
    }
    if (price <= 0) {
      throw const ValidationException('portfolio.priceMustBePositive');
    }
  }

  /// 股利金額或配股股數的檢查。新增與修改共用。
  static void _validateDividend(double amount) {
    if (amount <= 0) {
      throw const ValidationException('portfolio.amountMustBePositive');
    }
  }

  /// 股數調整的數值檢查：調整後股數是大於等於 1 的整數，退款是大於等於 0 的
  /// 有限數。新增與修改共用。
  static void _validateAdjustment(double sharesAfter, double refund) {
    if (!sharesAfter.isFinite ||
        sharesAfter < 1 ||
        sharesAfter != sharesAfter.roundToDouble()) {
      throw const ValidationException('portfolio.adjustSharesInvalid');
    }
    if (!refund.isFinite || refund < 0) {
      throw const ValidationException('portfolio.adjustRefundInvalid');
    }
  }

  /// 刪除交易紀錄並重新計算
  ///
  /// 交易不存在、或 [symbol] 不是它的股票時拋 [ArgumentError]（見 [_readOriginal]）。
  Future<void> deleteTransaction(int txId, String symbol) async {
    await _wrapTransaction('delete', symbol, () async {
      final original = await _readOriginal(txId, symbol);
      await _db.deleteTransaction(txId);
      await _recalculatePosition(original.symbol);
    });
  }

  /// 把刪掉的交易 [tx] 原樣放回去，並重新計算
  ///
  /// id 與建立時間也用原本的：換成新的，同一天有多筆時順序會跟刪除前不同
  /// （見 [comparePortfolioTransactions]），已實現損益就跟著變。
  Future<void> restoreTransaction(PortfolioTransactionEntry tx) async {
    await _wrapTransaction('restore', tx.symbol, () async {
      await _db.insertTransaction(tx.toCompanion(false));
      await _recalculatePosition(tx.symbol);
    });
  }

  /// 更新交易紀錄並重新計算 FIFO
  ///
  /// 只改日期、數量、價格、手續費、交易稅與備註；股票與類型不能改。交易不存在、
  /// 或 [symbol] 不是它的股票時拋 [ArgumentError]（見 [_readOriginal]）。
  ///
  /// 數值檢查依原交易的類型，跟新增時相同。原交易是股數調整時：[quantity]、
  /// [price] 是調整後股數與退款，日期存成當天午夜，手續費與交易稅存 0。
  Future<void> updateTransaction({
    required int txId,
    required String symbol,
    required DateTime date,
    required double quantity,
    required double price,
    double? fee,
    double? tax,
    String? note,
  }) async {
    await _wrapTransaction('update', symbol, () async {
      final original = await _readOriginal(txId, symbol);
      final isAdjust = original.txType == TransactionTypes.adjust;
      switch (original.txType) {
        case TransactionTypes.buy || TransactionTypes.sell:
          _validateTrade(quantity, price);
        case TransactionTypes.dividendCash || TransactionTypes.dividendStock:
          _validateDividend(quantity);
        case TransactionTypes.adjust:
          _validateAdjustment(quantity, price);
      }
      await (_db.update(
        _db.portfolioTransaction,
      )..where((t) => t.id.equals(txId))).write(
        PortfolioTransactionCompanion(
          date: Value(isAdjust ? DateContext.normalize(date) : date),
          quantity: Value(quantity),
          price: Value(price),
          fee: Value(isAdjust ? 0 : fee ?? 0),
          tax: Value(isAdjust ? 0 : tax ?? 0),
          note: Value(note),
        ),
      );
      await _recalculatePosition(original.symbol);
    });
  }

  /// 讀出要改或刪的那筆交易，確認 [symbol] 就是它的股票。
  ///
  /// 交易不存在、或 [symbol] 不是它的股票時拋 [ArgumentError]：用別的股票重算
  /// 會讓原股票留下沒重算過的交易（例如早於買進的賣出），之後那檔的新增都被
  /// FIFO 擋下。呼叫端要在 transaction 內呼叫。
  Future<PortfolioTransactionEntry> _readOriginal(
    int txId,
    String symbol,
  ) async {
    final original = await _db.getTransactionById(txId);
    if (original == null) {
      throw ArgumentError.value(txId, 'txId', '交易不存在');
    }
    if (original.symbol != symbol) {
      throw ArgumentError.value(
        symbol,
        'symbol',
        '跟交易 $txId 的股票 ${original.symbol} 不同',
      );
    }
    return original;
  }

  /// 以 [DatabaseException] 包裝 Drift transaction 失敗。
  ///
  /// Drift / SQLite 原生例外（如 `SqliteException`）若直接 leak 到 provider，
  /// ErrorDisplay 會落到 `error.unknown.tr()`，使用者看不到可辨識訊息。
  /// 本 helper 統一將寫入路徑失敗包成 `DatabaseException`，並保留
  /// [ValidationException] 的 rethrow 以維持原契約（賣出量超持有、quantity ≤ 0）。
  /// [ArgumentError] 也原樣拋出：那是呼叫端傳錯參數（見 [_readOriginal]），
  /// 不是資料庫失敗。[RangeError]（含 `IndexError`）雖然也是 [ArgumentError]，
  /// 卻是程式內部的索引錯誤，照舊包成 [DatabaseException]。
  Future<void> _wrapTransaction(
    String op,
    String symbol,
    Future<void> Function() body,
  ) async {
    try {
      await _db.transaction(body);
    } on ValidationException {
      rethrow;
    } catch (e) {
      if (e is ArgumentError && e is! RangeError) rethrow;
      throw DatabaseException('Portfolio transaction failed ($op:$symbol)', e);
    }
  }

  // ==================================================
  // FIFO 損益計算
  // ==================================================

  /// 從所有交易紀錄重新計算某 symbol 的持倉
  ///
  /// 照 [sortPortfolioTransactions] 的順序走（同一天的股數調整排在當天交易
  /// 之前）。呼叫端已在 transaction 中，此處不再包裝避免巢狀 transaction
  Future<void> _recalculatePosition(String symbol) async {
    final transactions = sortPortfolioTransactions(
      await _db.getTransactionsForSymbol(symbol),
    );

    if (transactions.isEmpty) {
      // 如果沒有交易紀錄，刪除 position
      final existing = await _db.getPortfolioPosition(symbol);
      if (existing != null) {
        await _db.deletePortfolioPosition(existing.id);
      }
      return;
    }

    // FIFO lot queue: 買入手續費分攤至每股成本，賣出費用直接扣除
    final List<_FifoLot> lots = [];
    double realizedPnl = 0;
    double totalDividend = 0;
    final adjustDays = <DateTime>{};

    for (final tx in transactions) {
      switch (tx.txType) {
        case TransactionTypes.buy:
          // 將買入手續費分攤至每股成本
          final feePerShare = tx.quantity > 0 ? tx.fee / tx.quantity : 0.0;
          lots.add(
            _FifoLot(
              quantity: tx.quantity,
              costPerShare: tx.price + feePerShare,
            ),
          );
        case TransactionTypes.sell:
          double remainingToSell = tx.quantity;
          final sellPrice = tx.price;

          while (remainingToSell > 0 && lots.isNotEmpty) {
            final lot = lots.first;

            if (lot.quantity <= remainingToSell) {
              // 整批售出
              realizedPnl += (sellPrice - lot.costPerShare) * lot.quantity;
              remainingToSell -= lot.quantity;
              lots.removeAt(0);
            } else {
              // 部分售出
              realizedPnl += (sellPrice - lot.costPerShare) * remainingToSell;
              lot.quantity -= remainingToSell;
              remainingToSell = 0;
            }
          }
          // FIFO 一致性守衛：lots 已耗盡但仍有未配對 SELL 數量代表賣超。新增
          // 賣出、修改、刪除都不在寫入前比對持倉，由這裡 throw 讓 transaction
          // rollback，否則 realizedPnl 會少算掉未配對部份的成本。
          if (remainingToSell > 1e-9) {
            throw const ValidationException('portfolio.sellExceedsHolding');
          }
          // 賣出手續費與交易稅直接從已實現損益扣除
          realizedPnl -= tx.fee + tx.tax;
        case TransactionTypes.dividendCash:
          totalDividend += tx.quantity;
        case TransactionTypes.dividendStock:
          // 股票股利：增加持股，成本為 0
          if (tx.quantity > 0) {
            lots.add(_FifoLot(quantity: tx.quantity, costPerShare: 0));
          }
        case TransactionTypes.adjust:
          // 同一天兩筆只能靠 createdAt 排，最終股數就看哪一筆後記。新增、修改、
          // 復原都會重算，在這裡一起擋。
          if (!adjustDays.add(DateContext.normalize(tx.date))) {
            throw const ValidationException('portfolio.adjustDuplicateDay');
          }
          realizedPnl += _applyAdjustment(
            lots,
            sharesAfter: tx.quantity.round(),
            refund: tx.price,
          );
      }
    }

    // 計算剩餘持倉的加權平均成本
    double totalQuantity = 0;
    double totalCost = 0;
    for (final lot in lots) {
      totalQuantity += lot.quantity;
      totalCost += lot.quantity * lot.costPerShare;
    }
    final avgCost = totalQuantity > 0 ? totalCost / totalQuantity : 0.0;

    // 更新或建立 position
    final existing = await _db.getPortfolioPosition(symbol);
    if (existing != null) {
      await _db.updatePortfolioPosition(
        id: existing.id,
        quantity: totalQuantity,
        avgCost: avgCost,
        realizedPnl: realizedPnl,
        totalDividendReceived: totalDividend,
      );
    } else {
      await _db.upsertPortfolioPosition(
        PortfolioPositionCompanion.insert(
          symbol: symbol,
          quantity: Value(totalQuantity),
          avgCost: Value(avgCost),
          realizedPnl: Value(realizedPnl),
          totalDividendReceived: Value(totalDividend),
        ),
      );
    }
  }
}

/// 比較退款與總成本的容差（元）
///
/// 每股成本含分攤的手續費，乘回股數有浮點誤差：10.55 元買 1000 股、手續費
/// 15 元，總成本算成 10565.000000000002。剛好全額退回時若判成「退款小於
/// 成本」，均價會留下約 1e-15 的殘量，未實現損益 % 變成天文數字。
const _costTolerance = 1e-6;

/// 把 [lots] 換成股數調整後的批次，回傳要記進已實現損益的退款。
///
/// - 調整前沒有持股（股數合計 ≤ 1e-9）時拋 `portfolio.adjustWithoutHolding`。
/// - 退款當成拿回成本：各批總成本依比例扣；退款大於等於全部總成本時各批歸 0、
///   多的記已實現；全部總成本是 0（只剩股票股利配來的股數）時全部記已實現。
/// - 股數用 [allocateShares] 分成整數（加總剛好是 [sharesAfter]），各批總成本
///   不變、每股成本重算。分到 0 股的批次移除，成本併進往後第一個分到股數的
///   批次，後面沒有就併進往前最近的一個：連續多批分到 0 股時原清單的鄰居也被
///   移除，只看下一批會讓成本遺失。
double _applyAdjustment(
  List<_FifoLot> lots, {
  required int sharesAfter,
  required double refund,
}) {
  final before = lots.fold(0.0, (sum, lot) => sum + lot.quantity);
  if (before <= 1e-9) {
    throw const ValidationException('portfolio.adjustWithoutHolding');
  }

  final costs = [for (final lot in lots) lot.quantity * lot.costPerShare];
  final totalCost = costs.fold(0.0, (sum, cost) => sum + cost);
  var toRealized = 0.0;
  if (refund >= totalCost - _costTolerance) {
    // 含全部總成本是 0 的情況：退款全部記已實現
    costs.fillRange(0, costs.length, 0);
    toRealized = math.max(0, refund - totalCost);
  } else {
    for (var i = 0; i < costs.length; i++) {
      costs[i] -= refund * costs[i] / totalCost;
    }
  }

  final shares = allocateShares([
    for (final lot in lots) lot.quantity,
  ], sharesAfter);
  final keptShares = <int>[];
  final keptCosts = <double>[];
  var carried = 0.0;
  for (var i = 0; i < lots.length; i++) {
    if (shares[i] == 0) {
      carried += costs[i];
      continue;
    }
    keptShares.add(shares[i]);
    keptCosts.add(costs[i] + carried);
    carried = 0;
  }
  // sharesAfter ≥ 1，一定有一批分到股數
  keptCosts[keptCosts.length - 1] += carried;

  lots
    ..clear()
    ..addAll([
      for (var i = 0; i < keptShares.length; i++)
        _FifoLot(
          quantity: keptShares[i].toDouble(),
          costPerShare: keptCosts[i] / keptShares[i],
        ),
    ]);
  return toRealized;
}

/// FIFO lot（先進先出批次）
class _FifoLot {
  _FifoLot({required this.quantity, required this.costPerShare});

  double quantity;
  final double costPerShare;
}
