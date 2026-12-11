// 投資組合 repository（真 in-memory DB）：編輯與刪除交易
//
// mock 版（portfolio_repository_test.dart）驗不到 transaction rollback 與
// 「寫進哪一筆、重算哪一檔」，這裡用真的 DB 量資料有沒有變。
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
}
