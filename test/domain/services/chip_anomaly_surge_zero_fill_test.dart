// 籌碼異常「法人集中買賣」照「沒有列＝三方都是 0」算：有成交、所屬市場當天
// 有法人資料、這檔沒有列的日子補一列 0，再取最近 30 列當基準。
//
// SQL 版與 Dart 參考算法（surge_reference.dart，呼叫共用的補零函式）比對閘門
// 前候選的倍率；其餘測試直接寫出幾個情境的期望倍率（補出的 0 讓平均變低、
// 淨額含自營），以及參考算法不處理的部分（處置股、排序）。
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/chip_anomaly_service.dart';

import 'surge_reference.dart';

void main() {
  late AppDatabase db;
  late ChipAnomalyService service;

  final t = DateTime(2026, 7, 24);
  DateTime at(int offset, [int hour = 0]) =>
      DateTime(t.year, t.month, t.day + offset, hour);
  Iterable<int> range(int from, int to) => [for (var o = from; o <= to; o++) o];

  setUp(() {
    db = AppDatabase.forTesting();
    service = ChipAnomalyService(database: db);
  });

  tearDown(() async => db.close());

  Future<void> stock(String symbol, {String market = 'TWSE'}) =>
      db.upsertStocks([
        StockMasterCompanion.insert(
          symbol: symbol,
          name: symbol,
          market: market,
        ),
      ]);

  Future<void> inst(
    String symbol,
    Iterable<int> offsets, {
    double foreign = 100,
    double? trust,
    double? dealer,
  }) => db.insertInstitutionalData([
    for (final o in offsets)
      DailyInstitutionalCompanion.insert(
        symbol: symbol,
        date: at(o),
        foreignNet: Value(foreign),
        investmentTrustNet: Value(trust),
        dealerNet: Value(dealer),
      ),
  ]);

  Future<void> price(
    String symbol,
    Iterable<int> offsets, {
    double? close = 100,
    int hour = 0,
  }) => db.insertPrices([
    for (final o in offsets)
      DailyPriceCompanion.insert(
        symbol: symbol,
        date: at(o, hour),
        close: Value(close),
        volume: const Value(1000),
      ),
  ]);

  /// 上市（S008）、上櫃（S009）每天都有小額法人列；S009 在 T−5 沒有列，
  /// 所以 T−5 只有上市有法人資料。兩檔每天淨額相同，自己不會是候選。
  Future<void> seedCoverage() async {
    await stock('S008');
    await stock('S009', market: 'TPEx');
    await inst('S008', range(-60, 0));
    await inst('S009', range(-60, 0).where((o) => o != -5));
  }

  Future<Map<String, double>> sqlRatios() async => {
    for (final c in await service.institutionalSurgeCandidates(t))
      c.symbol: c.ratio,
  };

  test('等價測試：SQL 與參考算法的閘門前候選相同', () async {
    await seedCoverage();
    for (final s in ['S001', 'S002', 'S004', 'S005', 'S006', 'S007']) {
      await stock(s);
    }
    await stock('S003', market: 'TPEx');

    // S001：9 列真實列（一列剛好在 T−60）加 T−3 補一列，基準剛好 10 列；
    // T−61 那列在窗外
    await inst('S001', [-61, -60, -50, -40, -30, -20, -15, -10, -5, -2]);
    await price('S001', [-3]);
    // S002：25 列舊的真實列加最近 10 個補零日，最舊的 5 列被擠出 30 列基準
    await inst('S002', range(-35, -31), foreign: 300);
    await inst('S002', range(-30, -11));
    await price('S002', range(-10, -1));
    // S003（上櫃）：T−5 有價格、沒有法人列，那天上櫃沒有法人資料 → 不補
    await inst('S003', range(-25, -1).where((o) => o != -5));
    await price('S003', [-5]);
    // S004：T−7 兩筆價格列（午夜、9 點）、沒有法人列 → 只補一列
    await inst('S004', range(-25, -1).where((o) => o != -7));
    await price('S004', [-7]);
    await price('S004', [-7], hour: 9);
    // S005：T−4、T−3 法人列在午夜、價格列在 9 點，是同一天 → 不補
    await inst('S005', range(-25, -1));
    await price('S005', [-4, -3], hour: 9);
    // S006：T−12～T−10 收盤價空值、沒有法人列 → 不補
    await inst('S006', range(-25, -1).where((o) => o < -12 || o > -10));
    await price('S006', range(-12, -10), close: null);
    // S007：T+1 有一列，在窗外
    await inst('S007', [...range(-25, -1), 1]);
    // S010：只有今天一列真實列，基準 15 列全是補出的 0 → 平均 0，不是候選
    await stock('S010');
    await price('S010', range(-15, -1));
    await inst('S010', [0], foreign: 1000);

    for (final s in ['S001', 'S002', 'S003', 'S004', 'S005', 'S006', 'S007']) {
      await inst(s, [0], foreign: 1000);
    }

    final sql = await sqlRatios();
    final ref = await surgeReferenceRatios(db, t);

    expect(sql.keys.toSet(), {
      'S001',
      'S002',
      'S003',
      'S004',
      'S005',
      'S006',
      'S007',
    });
    expect(ref.keys.toSet(), sql.keys.toSet());
    for (final MapEntry(key: symbol, value: ratio) in ref.entries) {
      expect(sql[symbol], closeTo(ratio, 1e-9), reason: symbol);
    }
  });

  test('基準有補出的 0 時平均變低', () async {
    await seedCoverage();
    await stock('S010');
    await inst('S010', range(-15, -6));
    await price('S010', range(-5, -1));
    await inst('S010', [0], foreign: 600);

    // 不補時 10 列平均 100、6 倍也是候選，所以要看倍率
    expect((await sqlRatios())['S010'], closeTo(600 / (1000 / 15), 1e-9));
  });

  test('淨額含自營', () async {
    await seedCoverage();
    await stock('S010');
    await inst('S010', range(-15, -1));
    await inst('S010', [0], foreign: 0, trust: 0, dealer: 1000);

    expect((await sqlRatios())['S010'], closeTo(10, 1e-9));
  });

  test('處置股照樣排除', () async {
    await seedCoverage();
    await stock('S010');
    await stock('S011');
    for (final s in ['S010', 'S011']) {
      await inst(s, range(-15, -1));
      await inst(s, [0], foreign: 1000);
    }
    await db.insertWarningData([
      TradingWarningCompanion.insert(
        symbol: 'S010',
        date: at(-10),
        warningType: 'DISPOSAL',
      ),
    ]);

    final ratios = await sqlRatios();
    expect(ratios.containsKey('S010'), isFalse);
    expect(ratios.containsKey('S011'), isTrue);
  });

  test('依倍率由大到小', () async {
    await seedCoverage();
    await stock('S010');
    await stock('S011');
    await inst('S010', range(-15, -1));
    await inst('S010', [0], foreign: 1000);
    await inst('S011', range(-15, -1));
    await inst('S011', [0], foreign: 2000);

    final candidates = await service.institutionalSurgeCandidates(t);
    expect(candidates.map((c) => c.symbol), ['S011', 'S010']);
  });
}
