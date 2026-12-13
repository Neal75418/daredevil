// 投資組合 repository（真 in-memory DB）：編輯與刪除交易、股數調整
//
// mock 版（portfolio_repository_test.dart）驗不到 transaction rollback 與
// 「寫進哪一筆、重算哪一檔」，這裡用真的 DB 量資料有沒有變。
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/portfolio_repository.dart';

void main() {
  late AppDatabase db;
  late PortfolioRepository repo;

  setUp(() async {
    db = AppDatabase.forTesting();
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '2330', name: '台積電', market: 'TWSE'),
      StockMasterCompanion.insert(symbol: '2317', name: '鴻海', market: 'TWSE'),
    ]);
    repo = PortfolioRepository(database: db);
  });

  tearDown(() async => db.close());

  Future<double?> heldQuantity(String symbol) async =>
      (await db.getPortfolioPosition(symbol))?.quantity;

  Matcher throwsValidation(String key) => throwsA(
    isA<ValidationException>().having((e) => e.messageKey, 'messageKey', key),
  );

  Future<void> buy(
    DateTime date,
    double quantity, {
    double price = 100,
    double fee = 0,
  }) => repo.addBuyTransaction(
    symbol: '2330',
    date: date,
    quantity: quantity,
    price: price,
    fee: fee,
  );

  Future<void> sell(DateTime date, double quantity, {double price = 100}) =>
      repo.addSellTransaction(
        symbol: '2330',
        date: date,
        quantity: quantity,
        price: price,
        fee: 0,
        tax: 0,
      );

  Future<void> adjust(
    DateTime date,
    int sharesAfter, {
    double refund = 0,
    String? note,
  }) => repo.addAdjustTransaction(
    symbol: '2330',
    date: date,
    sharesAfter: sharesAfter,
    refund: refund,
    note: note,
  );

  Future<PortfolioPositionEntry> position() async =>
      (await db.getPortfolioPosition('2330'))!;

  Future<List<PortfolioTransactionEntry>> rows() =>
      db.getTransactionsForSymbol('2330');

  /// 某類型的唯一一筆交易（有多筆時用 [on] 指定日曆日）
  Future<PortfolioTransactionEntry> rowOf(
    String txType, {
    DateTime? on,
  }) async => (await rows()).singleWhere(
    (t) =>
        t.txType == txType &&
        (on == null || DateContext.normalize(t.date) == on),
  );

  Future<void> updateRow(
    PortfolioTransactionEntry tx, {
    DateTime? date,
    double? quantity,
    double? price,
    double? fee,
    double? tax,
    String? note,
  }) => repo.updateTransaction(
    txId: tx.id,
    symbol: tx.symbol,
    date: date ?? tx.date,
    quantity: quantity ?? tx.quantity,
    price: price ?? tx.price,
    fee: fee ?? tx.fee,
    tax: tax ?? tx.tax,
    note: note ?? tx.note,
  );

  group('編輯與刪除', () {
    late int sellId;

    setUp(() async {
      await repo.addBuyTransaction(
        symbol: '2330',
        date: DateTime(2026, 12, 1),
        quantity: 100,
        price: 500,
        fee: 0,
      );
      await repo.addSellTransaction(
        symbol: '2330',
        date: DateTime(2026, 12, 5),
        quantity: 50,
        price: 520,
        fee: 0,
        tax: 0,
      );
      final txs = await db.getTransactionsForSymbol('2330');
      sellId = txs.singleWhere((t) => t.txType == 'SELL').id;
    });

    Future<DateTime> sellDate() async {
      final txs = await db.getTransactionsForSymbol('2330');
      return DateContext.normalize(txs.singleWhere((t) => t.id == sellId).date);
    }

    test('改交易時傳別的股票：ArgumentError，資料不變', () async {
      await expectLater(
        () => repo.updateTransaction(
          txId: sellId,
          symbol: '2317',
          date: DateTime(2026, 11, 20),
          quantity: 50,
          price: 520,
        ),
        throwsA(isA<ArgumentError>()),
      );

      expect(await sellDate(), DateTime(2026, 12, 5));
      expect(await heldQuantity('2330'), 50);
      expect(await db.getTransactionsForSymbol('2317'), isEmpty);
    });

    test('刪除那筆賣出：重算原股票，持股回到 100', () async {
      await repo.deleteTransaction(sellId, '2330');

      expect(await heldQuantity('2330'), 100);
      expect((await db.getTransactionsForSymbol('2330')).map((t) => t.txType), [
        'BUY',
      ]);
    });

    test('改賣出的日期與股數：寫入並重算原股票', () async {
      await repo.updateTransaction(
        txId: sellId,
        symbol: '2330',
        date: DateTime(2026, 12, 3),
        quantity: 30,
        price: 520,
      );

      expect(await sellDate(), DateTime(2026, 12, 3));
      expect(await heldQuantity('2330'), 70);
    });

    test('改成早於買進的日期：被 FIFO 擋下並 rollback', () async {
      await expectLater(
        () => repo.updateTransaction(
          txId: sellId,
          symbol: '2330',
          date: DateTime(2026, 11, 20),
          quantity: 50,
          price: 520,
        ),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.messageKey,
            'messageKey',
            'portfolio.sellExceedsHolding',
          ),
        ),
      );

      expect(await sellDate(), DateTime(2026, 12, 5));
      expect(await heldQuantity('2330'), 50);
    });

    test('刪除時傳別的股票：ArgumentError，資料不變', () async {
      await expectLater(
        () => repo.deleteTransaction(sellId, '2317'),
        throwsA(isA<ArgumentError>()),
      );

      expect(await sellDate(), DateTime(2026, 12, 5));
      expect(await heldQuantity('2330'), 50);
    });

    test('修改買進：時刻、小數股、費用、備註原樣寫入', () async {
      final date = DateTime(2026, 12, 2, 14, 30);
      await updateRow(
        (await rows()).singleWhere((t) => t.txType == 'BUY'),
        date: date,
        quantity: 100.5,
        price: 501.5,
        fee: 20,
        tax: 3,
        note: '改過',
      );

      final tx = (await rows()).singleWhere((t) => t.txType == 'BUY');
      expect(
        [tx.date, tx.quantity, tx.price, tx.fee, tx.tax, tx.note],
        [date, 100.5, 501.5, 20, 3, '改過'],
      );
    });

    for (final (type, quantity, price, key) in [
      ('BUY', 0.0, 500.0, 'portfolio.quantityMustBePositive'),
      ('BUY', -1.0, 500.0, 'portfolio.quantityMustBePositive'),
      ('BUY', 100.0, 0.0, 'portfolio.priceMustBePositive'),
      ('BUY', 100.0, -1.0, 'portfolio.priceMustBePositive'),
      ('SELL', 0.0, 520.0, 'portfolio.quantityMustBePositive'),
      ('SELL', 50.0, 0.0, 'portfolio.priceMustBePositive'),
    ]) {
      test('$type 改成數量 $quantity、價格 $price：擋下，資料不變', () async {
        final before = await rowOf(type);
        await expectLater(
          () => updateRow(before, quantity: quantity, price: price),
          throwsValidation(key),
        );

        expect(await rowOf(type), before);
        expect(await heldQuantity('2330'), 50);
      });
    }

    for (final isCash in [true, false]) {
      test('股利（現金：$isCash）改成 0：擋下，資料不變；改成正數可以', () async {
        await repo.addDividendTransaction(
          symbol: '2330',
          date: DateTime(2026, 12, 3),
          amount: 10,
          isCash: isCash,
        );
        final type = isCash ? 'DIVIDEND_CASH' : 'DIVIDEND_STOCK';
        final before = await rowOf(type);
        await expectLater(
          () => updateRow(before, quantity: 0),
          throwsValidation('portfolio.amountMustBePositive'),
        );
        expect(await rowOf(type), before);

        await updateRow(before, quantity: 20);
        expect((await rowOf(type)).quantity, 20);
      });
    }

    test('同一天先記買進（日期帶時刻）、再記賣出（午夜）：不會被擋', () async {
      await buy(DateTime(2026, 12, 8, 14, 30), 1000);
      await sell(DateTime(2026, 12, 8), 1050);

      expect(await heldQuantity('2330'), 0);
    });

    test('交易不存在：修改與刪除都拋 ArgumentError（不是 DatabaseException）', () async {
      await expectLater(
        () => repo.updateTransaction(
          txId: 9999,
          symbol: '2330',
          date: DateTime(2026, 12, 6),
          quantity: 10,
          price: 520,
        ),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        () => repo.deleteTransaction(9999, '2330'),
        throwsA(isA<ArgumentError>()),
      );
      expect(await heldQuantity('2330'), 50);
    });
  });

  group('刪除後復原', () {
    final day = DateTime(2026, 12, 1);

    /// 同一天買兩批、賣一批，建立時間各差一小時
    setUp(() async {
      for (final (i, txType, price) in [
        (0, 'BUY', 10.0),
        (1, 'BUY', 20.0),
        (2, 'SELL', 30.0),
      ]) {
        await db.insertTransaction(
          PortfolioTransactionCompanion.insert(
            symbol: '2330',
            txType: txType,
            date: day,
            quantity: 100,
            price: price,
            note: const Value('備註'),
            createdAt: Value(DateTime(2026, 12, 1, 10 + i)),
          ),
        );
      }
      // 任改一筆，讓持股從交易重算出來
      await updateRow((await rows()).first);
    });

    for (final (i, name) in ['第一批買進', '第二批買進', '賣出'].indexed) {
      test('$name：交易與持股都跟刪除前一樣', () async {
        final before = await rows();
        final positionBefore = await position();
        expect(positionBefore.realizedPnl, 2000);

        await repo.deleteTransaction(before[i].id, '2330');
        expect(await rows(), hasLength(2));
        await repo.restoreTransaction(before[i]);

        expect(await rows(), before);
        final restored = await position();
        expect(restored.quantity, positionBefore.quantity);
        expect(restored.avgCost, positionBefore.avgCost);
        expect(restored.realizedPnl, positionBefore.realizedPnl);
      });
    }

    test('同一筆復原兩次：第二次失敗，不會多一筆', () async {
      final before = await rows();
      await repo.deleteTransaction(before.first.id, '2330');
      await repo.restoreTransaction(before.first);

      await expectLater(
        () => repo.restoreTransaction(before.first),
        throwsA(isA<DatabaseException>()),
      );
      expect(await rows(), before);
    });

    test('刪掉後這天又補記了股數調整：擋下，不留下兩筆', () async {
      await adjust(day.add(const Duration(days: 1)), 400);
      final deleted = await rowOf('ADJUST');
      await repo.deleteTransaction(deleted.id, '2330');
      await adjust(day.add(const Duration(days: 1)), 300);

      await expectLater(
        () => repo.restoreTransaction(deleted),
        throwsValidation('portfolio.adjustDuplicateDay'),
      );
      expect((await rowOf('ADJUST')).quantity, 300);
      expect((await position()).quantity, 300);
    });
  });

  group('股數調整：持股重算', () {
    test('1 拆 4：股數 ×4、均價 ÷4、已實現不變', () async {
      await buy(DateTime(2026, 10, 1), 1000, price: 100);
      await adjust(DateTime(2026, 11, 2), 4000);

      final p = await position();
      expect(p.quantity, 4000);
      expect(p.avgCost, closeTo(25, 1e-9));
      expect(p.realizedPnl, 0);
    });

    test('調整前已有已實現損益與現金股利：調整後都不變', () async {
      await buy(DateTime(2026, 10, 1), 1000, price: 100);
      await sell(DateTime(2026, 10, 10), 500, price: 120);
      await repo.addDividendTransaction(
        symbol: '2330',
        date: DateTime(2026, 10, 15),
        amount: 300,
        isCash: true,
      );
      await adjust(DateTime(2026, 11, 2), 2000);

      final p = await position();
      expect(p.quantity, 2000);
      expect(p.avgCost, closeTo(25, 1e-9));
      expect(p.realizedPnl, closeTo(10000, 1e-9));
      expect(p.totalDividendReceived, 300);
    });

    test('退款依各批的總成本比例扣（不是平均分、不是依股數）', () async {
      await buy(DateTime(2026, 10, 1), 100, price: 10);
      await buy(DateTime(2026, 10, 2), 300, price: 30);
      // 總成本 1000、9000，退 1000 → 扣 100、900
      await adjust(DateTime(2026, 11, 2), 400, refund: 1000);
      await sell(DateTime(2026, 11, 3), 100, price: 50);

      // 第一批成本剩 900：5000 − 900
      expect((await position()).realizedPnl, closeTo(4100, 1e-9));
    });

    test('減資退款：均價＝(總成本 − 退款) ÷ 新股數', () async {
      await buy(DateTime(2026, 10, 1), 1000, price: 50);
      await adjust(DateTime(2026, 11, 2), 900, refund: 1000);

      final p = await position();
      expect(p.quantity, 900);
      expect(p.avgCost, closeTo(49000 / 900, 1e-9));
      expect(p.realizedPnl, 0);
    });

    test('退款大於總成本：成本歸 0，多的記已實現', () async {
      await buy(DateTime(2026, 10, 1), 1000, price: 1);
      await adjust(DateTime(2026, 11, 2), 500, refund: 1500);

      final p = await position();
      expect(p.quantity, 500);
      expect(p.avgCost, 0);
      expect(p.realizedPnl, closeTo(500, 1e-9));
    });

    test('退款剛好等於含手續費的總成本：均價是 0，不留浮點殘量', () async {
      // 每股成本 10.55 + 15 / 1000，乘回 1000 股是 10565.000000000002
      await buy(DateTime(2026, 10, 1), 1000, price: 10.55, fee: 15);
      await adjust(DateTime(2026, 11, 2), 500, refund: 10565);

      final p = await position();
      expect(p.avgCost, 0);
      expect(p.realizedPnl, 0);
    });

    test('只剩股票股利的股數、沒有退款：股數照調整、均價是 0', () async {
      await buy(DateTime(2026, 10, 1), 1000);
      await repo.addDividendTransaction(
        symbol: '2330',
        date: DateTime(2026, 10, 5),
        amount: 100,
        isCash: false,
      );
      await sell(DateTime(2026, 10, 6), 1000);
      await adjust(DateTime(2026, 11, 2), 400);

      final p = await position();
      expect(p.quantity, 400);
      expect(p.avgCost, 0);
      expect(p.realizedPnl, 0);
    });

    test('只剩股票股利的股數時，退款全部記已實現', () async {
      await buy(DateTime(2026, 10, 1), 1000, price: 10);
      await repo.addDividendTransaction(
        symbol: '2330',
        date: DateTime(2026, 10, 5),
        amount: 100,
        isCash: false,
      );
      await sell(DateTime(2026, 10, 6), 1000, price: 10);
      await adjust(DateTime(2026, 11, 2), 50, refund: 200);

      final p = await position();
      expect(p.quantity, 50);
      expect(p.avgCost, 0);
      expect(p.realizedPnl, closeTo(200, 1e-9));
    });

    test('同餘數時較早的批次多分：[1,19,50] → [2,27,71]', () async {
      await buy(DateTime(2026, 10, 1), 1, price: 100);
      await buy(DateTime(2026, 10, 2), 19, price: 200);
      await buy(DateTime(2026, 10, 3), 50, price: 300);
      await adjust(DateTime(2026, 11, 2), 100);
      // 第一批分到 2 股、總成本 100 → 每股 50
      await sell(DateTime(2026, 11, 3), 2, price: 100);

      final p = await position();
      expect(p.quantity, 98);
      expect(p.realizedPnl, closeTo(100, 1e-9));
    });

    test('中間連續分到 0 股的批次，成本併進往後第一個有股數的批次', () async {
      await buy(DateTime(2026, 10, 1), 5, price: 10);
      await buy(DateTime(2026, 10, 2), 1, price: 20);
      await buy(DateTime(2026, 10, 3), 1, price: 30);
      await buy(DateTime(2026, 10, 4), 5, price: 40);
      // [5,1,1,5] 分 2 股 → [1,0,0,1]；第二、三批的成本併進第四批
      await adjust(DateTime(2026, 11, 2), 2);

      final p = await position();
      expect(p.avgCost * p.quantity, closeTo(300, 1e-9));

      // 第一批只剩自己的成本 50
      await sell(DateTime(2026, 11, 3), 1, price: 100);
      expect((await position()).realizedPnl, closeTo(50, 1e-9));
    });

    test('含最後一批分到 0 股：成本併進往前最近的批次，總成本不變', () async {
      for (var i = 0; i < 24; i++) {
        await buy(DateTime(2026, 1, 1 + i), 5, price: 100.0 + i);
      }
      // 24 批各 5 股分 12 股 → 前 12 批各 1 股、後 12 批 0 股
      await adjust(DateTime(2026, 11, 2), 12);

      final p = await position();
      expect(p.quantity, 12);
      expect(p.avgCost * 12, closeTo(13380, 1e-6));

      // 後 12 批的成本在第 12 批，前 11 批只有自己的：5 × (100 + … + 110)
      await sell(DateTime(2026, 11, 3), 11, price: 1000);
      expect((await position()).realizedPnl, closeTo(11000 - 5775, 1e-6));
    });

    test('賣光後持股剛好是 0', () async {
      await buy(DateTime(2026, 10, 1), 3000);
      await adjust(DateTime(2026, 11, 2), 190);
      // 浮點等比例算法是 3000 × (190 / 3000) ＝ 190.00000000000003，會留殘量
      await sell(DateTime(2026, 11, 3), 190);

      expect((await position()).quantity, 0);
    });

    test('同一天的調整排在買進之前，不論建立順序', () async {
      await buy(DateTime(2026, 10, 1), 1000);
      await buy(DateTime(2026, 11, 2), 100);
      await adjust(DateTime(2026, 11, 2), 2000);

      expect((await position()).quantity, 2100);
    });

    test('修改較早的買進股數：after 不變、均價跟著變', () async {
      await buy(DateTime(2026, 10, 1), 1000, price: 100);
      await adjust(DateTime(2026, 11, 2), 500);
      await updateRow(await rowOf('BUY'), quantity: 2000);

      final p = await position();
      expect(p.quantity, 500);
      expect(p.avgCost, closeTo(400, 1e-9));
    });

    test('調整後的賣出照新股數檢查', () async {
      await buy(DateTime(2026, 10, 1), 1000);
      await adjust(DateTime(2026, 11, 2), 500);

      await expectLater(
        () => sell(DateTime(2026, 11, 3), 600),
        throwsValidation('portfolio.sellExceedsHolding'),
      );
      await sell(DateTime(2026, 11, 3), 500);
      expect((await position()).quantity, 0);
    });

    test('買 → 賣 → 調整，刪掉賣出再復原：不被目前的持股數擋下', () async {
      await buy(DateTime(2026, 10, 1), 10000);
      await sell(DateTime(2026, 10, 10), 5000);
      await adjust(DateTime(2026, 11, 2), 2000);

      final sold = await rowOf('SELL');
      await repo.deleteTransaction(sold.id, '2330');
      await repo.restoreTransaction(sold);

      expect((await position()).quantity, 2000);
      expect((await rows()).map((t) => t.txType), ['BUY', 'SELL', 'ADJUST']);
    });

    test('小數股：買 10.1、10.2 可以賣 20.3', () async {
      await buy(DateTime(2026, 10, 1), 10.1);
      await buy(DateTime(2026, 10, 2), 10.2);
      await sell(DateTime(2026, 10, 3), 20.3);

      expect((await position()).quantity, closeTo(0, 1e-9));
    });
  });

  group('股數調整：擋下的情況', () {
    test('那天之前沒有持股', () async {
      await expectLater(
        () => adjust(DateTime(2026, 11, 2), 1000),
        throwsValidation('portfolio.adjustWithoutHolding'),
      );
      expect(await rows(), isEmpty);
    });

    test('那天之前只剩浮點殘量：視為沒有持股', () async {
      // 0.1、0.2 各自扣掉 0.3 的一部分，第二批留下約 2.8e-17 股
      await buy(DateTime(2026, 10, 1), 0.1);
      await buy(DateTime(2026, 10, 2), 0.2);
      await sell(DateTime(2026, 10, 3), 0.3);

      await expectLater(
        () => adjust(DateTime(2026, 11, 2), 1000),
        throwsValidation('portfolio.adjustWithoutHolding'),
      );
    });

    test('刪掉調整之前唯一的買進', () async {
      await buy(DateTime(2026, 10, 1), 1000);
      await adjust(DateTime(2026, 11, 2), 4000);

      await expectLater(
        () async => repo.deleteTransaction((await rowOf('BUY')).id, '2330'),
        throwsValidation('portfolio.adjustWithoutHolding'),
      );
      expect((await rows()).map((t) => t.txType), ['BUY', 'ADJUST']);
    });

    test('新增日期在調整之前、把當時持股賣光的賣出', () async {
      await buy(DateTime(2026, 10, 1), 1000);
      await adjust(DateTime(2026, 11, 2), 4000);

      await expectLater(
        () => sell(DateTime(2026, 10, 20), 1000),
        throwsValidation('portfolio.adjustWithoutHolding'),
      );
      expect((await rows()).map((t) => t.txType), ['BUY', 'ADJUST']);
      expect((await position()).quantity, 4000);
    });

    test('把調整改到第一筆買進之前（修改路徑）', () async {
      await buy(DateTime(2026, 10, 1), 1000);
      await adjust(DateTime(2026, 11, 2), 4000);

      await expectLater(
        () async =>
            updateRow(await rowOf('ADJUST'), date: DateTime(2026, 9, 1)),
        throwsValidation('portfolio.adjustWithoutHolding'),
      );
      expect(
        DateContext.normalize((await rowOf('ADJUST')).date),
        DateTime(2026, 11, 2),
      );
      expect((await position()).quantity, 4000);
    });

    test('刪掉調整、後面有照新股數的賣出', () async {
      await buy(DateTime(2026, 10, 1), 1000);
      await adjust(DateTime(2026, 11, 2), 4000);
      await sell(DateTime(2026, 11, 10), 3000);

      await expectLater(
        () async => repo.deleteTransaction((await rowOf('ADJUST')).id, '2330'),
        throwsValidation('portfolio.sellExceedsHolding'),
      );
      expect((await rows()).map((t) => t.txType), ['BUY', 'ADJUST', 'SELL']);
    });

    test('同一天第二筆調整：新增被擋', () async {
      await buy(DateTime(2026, 10, 1), 1000);
      await adjust(DateTime(2026, 11, 2), 2000);

      await expectLater(
        () => adjust(DateTime(2026, 11, 2, 14, 30), 4000),
        throwsValidation('portfolio.adjustDuplicateDay'),
      );
      expect((await rows()).where((t) => t.txType == 'ADJUST'), hasLength(1));
      expect((await position()).quantity, 2000);
    });

    test('把另一筆調整改到同一天：被擋', () async {
      await buy(DateTime(2026, 10, 1), 1000);
      await adjust(DateTime(2026, 11, 2), 2000);
      await adjust(DateTime(2026, 11, 9), 4000);

      await expectLater(
        () async => updateRow(
          await rowOf('ADJUST', on: DateTime(2026, 11, 9)),
          date: DateTime(2026, 11, 2),
        ),
        throwsValidation('portfolio.adjustDuplicateDay'),
      );
      expect(
        (await rows())
            .where((t) => t.txType == 'ADJUST')
            .map((t) => DateContext.normalize(t.date)),
        [DateTime(2026, 11, 2), DateTime(2026, 11, 9)],
      );
    });

    test('改這筆調整自己的股數（同一天只有它）：不被擋', () async {
      await buy(DateTime(2026, 10, 1), 1000);
      await adjust(DateTime(2026, 11, 2), 2000);

      await updateRow(await rowOf('ADJUST'), quantity: 3000);

      expect((await position()).quantity, 3000);
    });

    test('調整後股數不是正整數：新增（0）與修改（0、2.5、無限大、NaN）都被擋', () async {
      await expectLater(
        () => adjust(DateTime(2026, 11, 2), 0),
        throwsValidation('portfolio.adjustSharesInvalid'),
      );

      await buy(DateTime(2026, 10, 1), 1000);
      await adjust(DateTime(2026, 11, 2), 2000);
      for (final bad in [0.0, 2.5, double.infinity, double.nan]) {
        await expectLater(
          () async => updateRow(await rowOf('ADJUST'), quantity: bad),
          throwsValidation('portfolio.adjustSharesInvalid'),
          reason: '$bad',
        );
      }
      expect((await rowOf('ADJUST')).quantity, 2000);
    });

    test('退款 -1、NaN、infinity，新增與修改都被擋', () async {
      await buy(DateTime(2026, 10, 1), 1000);
      for (final bad in [-1.0, double.nan, double.infinity]) {
        await expectLater(
          () => adjust(DateTime(2026, 11, 2), 900, refund: bad),
          throwsValidation('portfolio.adjustRefundInvalid'),
          reason: 'add $bad',
        );
      }

      await adjust(DateTime(2026, 11, 2), 900, refund: 1000);
      for (final bad in [-1.0, double.nan, double.infinity]) {
        await expectLater(
          () async => updateRow(await rowOf('ADJUST'), price: bad),
          throwsValidation('portfolio.adjustRefundInvalid'),
          reason: 'update $bad',
        );
      }
      expect((await rowOf('ADJUST')).price, 1000);
    });

    test('寫入的日期是當天午夜（新增與修改）', () async {
      await buy(DateTime(2026, 10, 1), 1000);
      await adjust(DateTime(2026, 11, 2, 14, 30), 2000);

      var tx = await rowOf('ADJUST');
      expect(tx.date, DateContext.normalize(DateTime(2026, 11, 2)));
      expect([tx.date.hour, tx.date.minute, tx.date.second], [0, 0, 0]);

      await updateRow(tx, date: DateTime(2026, 11, 3, 9, 15));
      tx = await rowOf('ADJUST');
      expect(tx.date, DateContext.normalize(DateTime(2026, 11, 3)));
      expect([tx.date.hour, tx.date.minute, tx.date.second], [0, 0, 0]);
    });

    test('調整的備註：新增與修改都寫入', () async {
      await buy(DateTime(2026, 10, 1), 1000);
      await adjust(DateTime(2026, 11, 2), 2000, note: '1 拆 2');
      expect((await rowOf('ADJUST')).note, '1 拆 2');

      await updateRow(await rowOf('ADJUST'), note: '面額變更');
      expect((await rowOf('ADJUST')).note, '面額變更');
    });

    test('修改調整時手續費與交易稅一律存 0', () async {
      await buy(DateTime(2026, 10, 1), 1000);
      await adjust(DateTime(2026, 11, 2), 2000);

      await updateRow(await rowOf('ADJUST'), fee: 20, tax: 5);

      final tx = await rowOf('ADJUST');
      expect([tx.fee, tx.tax], [0, 0]);
    });
  });
}
