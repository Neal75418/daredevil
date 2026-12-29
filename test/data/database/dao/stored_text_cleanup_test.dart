import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';

/// 已經存進去、還帶著 &#…; 的舊列：新聞存了就不重寫，轉讓申報的姓名是主鍵的
/// 一部分，都不會因為之後抓到的是乾淨的字就自己變好。
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting();
    await db.upsertStocks([
      StockMasterCompanion.insert(symbol: '6488', name: '環球晶', market: 'TPEx'),
    ]);
  });

  tearDown(() async {
    await db.close();
  });

  group('cleanInsiderTransferNames', () {
    final reportDate = DateTime(2026, 12, 1);

    InsiderTransferCompanion row(String name, {int shares = 1000}) =>
        InsiderTransferCompanion.insert(
          symbol: '6488',
          reportDate: reportDate,
          identity: '董事',
          name: name,
          transferMethod: '一般交易',
          transferShares: shares,
          currentHolding: 5000,
          validPeriodStart: Value(DateTime(2026, 12, 4)),
          validPeriodEnd: Value(DateTime(2027, 1, 3)),
        );

    Future<List<InsiderTransferEntry>> rows() =>
        db.select(db.insiderTransfer).get();

    test('姓名裡的 &#…; 解開，其他欄不變', () async {
      await db.insertInsiderTransfers([row('王&#29319;&#12070;')]);

      expect(await db.cleanInsiderTransferNames(), 1);

      final entry = (await rows()).single;
      expect(entry.name, '王犇子');
      expect(entry.identity, '董事');
      expect(entry.transferMethod, '一般交易');
      expect(entry.transferShares, 1000);
      expect(entry.currentHolding, 5000);
      expect(entry.reportDate, reportDate);
      expect(entry.validPeriodStart, DateTime(2026, 12, 4));
      expect(entry.validPeriodEnd, DateTime(2027, 1, 3));
    });

    test('解開後的那一列已經在了：留已有的，舊列刪掉', () async {
      await db.insertInsiderTransfers([
        row('王&#29319;&#12070;'),
        row('王犇子', shares: 2000),
      ]);

      expect(await db.cleanInsiderTransferNames(), 1);

      final entry = (await rows()).single;
      expect(entry.name, '王犇子');
      expect(entry.transferShares, 2000);
    });

    test('沒有 &#…; 的列不動', () async {
      await db.insertInsiderTransfers([row('王小明'), row('A&B; 投資有限公司')]);

      expect(await db.cleanInsiderTransferNames(), 0);

      expect((await rows()).map((e) => e.name).toSet(), {'王小明', 'A&B; 投資有限公司'});
    });

    test('寫解開後的那一列失敗時，舊列還在', () async {
      await db.insertInsiderTransfers([row('王&#29319;&#12070;')]);
      await db.customStatement(
        'CREATE TRIGGER block_insert BEFORE INSERT ON insider_transfer '
        "BEGIN SELECT RAISE(ABORT, 'blocked'); END",
      );

      await expectLater(db.cleanInsiderTransferNames(), throwsA(anything));

      expect((await rows()).single.name, '王&#29319;&#12070;');
    });

    test('改過一次，再跑不會再改', () async {
      await db.insertInsiderTransfers([row('王&#29319;&#12070;')]);

      expect(await db.cleanInsiderTransferNames(), 1);
      expect(await db.cleanInsiderTransferNames(), 0);
      expect((await rows()).single.name, '王犇子');
    });
  });

  group('cleanNewsText', () {
    NewsItemCompanion news(String id, String title, {String? content}) =>
        NewsItemCompanion.insert(
          id: id,
          source: '測試來源',
          title: title,
          content: Value(content),
          url: 'https://news.example.tw/$id',
          category: 'OTHER',
          publishedAt: DateTime.utc(2026, 12, 29, 7),
        );

    Future<NewsItemEntry> read(String id) =>
        (db.select(db.newsItem)..where((n) => n.id.equals(id))).getSingle();

    test('標題與內文的字元參照解開，股票關聯還在', () async {
      await db.insertNewsWithMappings(
        [
          news(
            'a',
            '6488 環球晶｜公告本公司&#12070;公司取得設備',
            content: '交易對&#12101;：A&amp;B公司',
          ),
        ],
        [NewsStockMapCompanion.insert(newsId: 'a', symbol: '6488')],
      );
      final before = await read('a');

      expect(await db.cleanNewsText(), 1);

      final after = await read('a');
      expect(after.title, '6488 環球晶｜公告本公司子公司取得設備');
      expect(after.content, '交易對方：A&B公司');
      expect(after.url, before.url);
      expect(after.publishedAt, before.publishedAt);
      expect(after.fetchedAt, before.fetchedAt);
      expect(await db.select(db.newsStockMap).get(), hasLength(1));
    });

    test('只有標題或只有內文要改的也改得到；沒有內文的不出錯', () async {
      await db.insertNewsWithMappings([
        news('t', '期元大S&amp;amp;P黃金正2'),
        news('c', '標題沒事', content: 'Moody&#039;s 授予評等'),
      ], const []);

      expect(await db.cleanNewsText(), 2);

      expect((await read('t')).title, '期元大S&P黃金正2');
      expect((await read('t')).content, isNull);
      expect((await read('c')).title, '標題沒事');
      expect((await read('c')).content, "Moody's 授予評等");
    });

    test('沒有字元參照的列不算在內，再跑一次是 0', () async {
      await db.insertNewsWithMappings([
        news('x', 'AT&T; 財報優於預期', content: 'A & B; C'),
        news('y', '台積電營收創高'),
        news('z', 'FSK L&amp;S'),
      ], const []);

      expect(await db.cleanNewsText(), 1);
      expect(await db.cleanNewsText(), 0);

      expect((await read('x')).title, 'AT&T; 財報優於預期');
      expect((await read('x')).content, 'A & B; C');
      expect((await read('z')).title, 'FSK L&S');
    });
  });
}
