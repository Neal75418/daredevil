import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/transaction_types.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/portfolio_transaction_order.dart';

import '../../helpers/portfolio_data_builders.dart';

void main() {
  PortfolioTransactionEntry tx(
    int id,
    String type,
    DateTime date, {
    DateTime? createdAt,
    double quantity = 1000,
  }) => createTestPortfolioTransaction(
    id: id,
    symbol: '2330',
    txType: type,
    date: date,
    quantity: quantity,
    createdAt: createdAt ?? DateTime(2026, 12, 1),
  );

  List<int> idsOf(List<PortfolioTransactionEntry> txs) => [
    for (final t in txs) t.id,
  ];

  /// 輸入正反各排一次都要得到 [expected]：只比一個方向寫錯的比較函式，在其中
  /// 一種輸入順序下看不出來
  void expectSortedIds(
    List<PortfolioTransactionEntry> txs,
    List<int> expected,
  ) {
    expect(idsOf(sortPortfolioTransactions(txs)), expected);
    expect(idsOf(sortPortfolioTransactions(txs.reversed)), expected);
  }

  group('sortPortfolioTransactions', () {
    test('同一天的 ADJUST 排在買進、賣出之前，不論 createdAt', () {
      final day = DateTime(2026, 11, 2);
      final txs = [
        tx(1, TransactionTypes.buy, day, createdAt: DateTime(2026, 12, 1, 9)),
        tx(2, TransactionTypes.sell, day, createdAt: DateTime(2026, 12, 1, 10)),
        tx(
          3,
          TransactionTypes.adjust,
          day,
          createdAt: DateTime(2026, 12, 1, 11),
        ),
      ];
      expectSortedIds(txs, [3, 1, 2]);
    });

    test('同一天、調整的時刻比買進晚：仍排在前（先比日曆日，不是時刻）', () {
      final txs = [
        tx(
          1,
          TransactionTypes.buy,
          DateTime(2026, 11, 2, 9),
          createdAt: DateTime(2026, 12, 1, 9),
        ),
        tx(
          2,
          TransactionTypes.adjust,
          DateTime(2026, 11, 2, 18),
          createdAt: DateTime(2026, 12, 1, 10),
        ),
      ];
      expectSortedIds(txs, [2, 1]);
    });

    test('不同天依日期，不論 createdAt', () {
      final txs = [
        tx(
          1,
          TransactionTypes.buy,
          DateTime(2026, 11, 3),
          createdAt: DateTime(2026, 12, 1),
        ),
        tx(
          2,
          TransactionTypes.buy,
          DateTime(2026, 11, 2),
          createdAt: DateTime(2026, 12, 2),
        ),
      ];
      expectSortedIds(txs, [2, 1]);
    });

    test('同一天不看時刻，依 createdAt', () {
      final txs = [
        tx(
          1,
          TransactionTypes.buy,
          DateTime(2026, 11, 2, 14, 30),
          createdAt: DateTime(2026, 12, 1, 9),
        ),
        tx(
          2,
          TransactionTypes.sell,
          DateTime(2026, 11, 2),
          createdAt: DateTime(2026, 12, 1, 10),
        ),
      ];
      expectSortedIds(txs, [1, 2]);
    });

    test('同一個時刻依 createdAt', () {
      final day = DateTime(2026, 11, 2);
      final txs = [
        tx(1, TransactionTypes.sell, day, createdAt: DateTime(2026, 12, 2)),
        tx(2, TransactionTypes.buy, day, createdAt: DateTime(2026, 12, 1)),
      ];
      expectSortedIds(txs, [2, 1]);
    });

    test('日期與 createdAt 都相同時依 id', () {
      final day = DateTime(2026, 11, 2);
      final txs = [
        tx(5, TransactionTypes.buy, day),
        tx(3, TransactionTypes.buy, day),
      ];
      expectSortedIds(txs, [3, 5]);
    });

    test('回傳新的 list，不改傳入的順序', () {
      final txs = [
        tx(1, TransactionTypes.buy, DateTime(2026, 11, 3)),
        tx(2, TransactionTypes.buy, DateTime(2026, 11, 2)),
      ];
      sortPortfolioTransactions(txs);
      expect(idsOf(txs), [1, 2]);
    });
  });

  group('sharesHeldBefore', () {
    final txs = [
      tx(1, TransactionTypes.buy, DateTime(2026, 10, 1), quantity: 1000),
      tx(2, TransactionTypes.adjust, DateTime(2026, 11, 2), quantity: 4000),
      tx(3, TransactionTypes.sell, DateTime(2026, 11, 10), quantity: 1000),
      tx(4, TransactionTypes.buy, DateTime(2026, 11, 16), quantity: 50),
    ];

    test('調整那天之前', () {
      expect(sharesHeldBefore(txs, DateTime(2026, 11, 2)), 1000);
    });

    test('調整之後', () {
      expect(sharesHeldBefore(txs, DateTime(2026, 11, 10)), 4000);
    });

    test('不含同一天的交易，日期帶時刻也一樣', () {
      expect(sharesHeldBefore(txs, DateTime(2026, 11, 10, 15)), 4000);
    });

    test('賣出之後', () {
      expect(sharesHeldBefore(txs, DateTime(2026, 11, 16)), 3000);
    });

    test('排除正在編輯的那一筆調整', () {
      expect(sharesHeldBefore(txs, DateTime(2026, 11, 16), excludeId: 2), 0);
    });

    test('傳入的順序是新到舊：先排好再走', () {
      expect(sharesHeldBefore(txs.reversed, DateTime(2026, 11, 16)), 3000);
    });

    test('同一天先建立買進、後建立調整：調整先算，買進加在調整之後', () {
      final sameDay = [
        tx(1, TransactionTypes.buy, DateTime(2026, 10, 1), quantity: 1000),
        tx(
          2,
          TransactionTypes.buy,
          DateTime(2026, 11, 2),
          quantity: 100,
          createdAt: DateTime(2026, 12, 1, 9),
        ),
        tx(
          3,
          TransactionTypes.adjust,
          DateTime(2026, 11, 2),
          quantity: 2000,
          createdAt: DateTime(2026, 12, 1, 10),
        ),
      ];
      expect(sharesHeldBefore(sameDay, DateTime(2026, 11, 3)), 2100);
    });

    test('股票股利加、現金股利略過', () {
      final withDividends = [
        ...txs,
        tx(
          5,
          TransactionTypes.dividendStock,
          DateTime(2026, 11, 17),
          quantity: 30,
        ),
        tx(
          6,
          TransactionTypes.dividendCash,
          DateTime(2026, 11, 18),
          quantity: 9999,
        ),
      ];
      expect(sharesHeldBefore(withDividends, DateTime(2026, 11, 19)), 3080);
    });
  });
}
