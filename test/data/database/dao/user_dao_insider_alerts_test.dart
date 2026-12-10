// 董監提醒（checkAlerts 的 INSIDER_SELLING／INSIDER_BUYING／HIGH_PLEDGE_RATIO）：
// 連續減持與顯著增持用 computeInsiderStatus 判斷（跟今日頁兩條規則同一套），
// 不是看最新一列增減的正負號——每月只少 1 股不該響。
//
// 資料月份從「現在」往回推：最新資料月＝現在月份 − 2（資料太舊的上限內），
// 出表日期用資料月的下個月 1 號，保證不晚於現在。
import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/core/utils/insider_shares.dart';
import 'package:daredevil/data/database/app_database.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting();
    await db.upsertStocks([
      StockMasterCompanion.insert(
        symbol: '2330',
        name: 'S2330',
        market: 'TWSE',
      ),
      StockMasterCompanion.insert(
        symbol: '2331',
        name: 'S2331',
        market: 'TWSE',
      ),
    ]);
  });

  tearDown(() => db.close());

  /// 寫入 [changes].length 個連續資料月，最後一個是現在月份 − 2
  ///
  /// [pledgeRatios] 給了就逐月使用（長度同 [changes]），否則每月都是
  /// [pledgeRatio]。
  Future<void> seedMonths(
    String symbol,
    List<double> changes, {
    double pledgeRatio = 1.0,
    List<double>? pledgeRatios,
  }) async {
    final now = DeviceTime.now();
    final latest = insiderMonthIndex(now.year, now.month) - 2;
    for (var i = 0; i < changes.length; i++) {
      final index = latest - (changes.length - 1 - i);
      final year = index ~/ 12;
      final month = index % 12 + 1;
      await db
          .into(db.insiderHolding)
          .insert(
            InsiderHoldingCompanion.insert(
              symbol: symbol,
              dataYear: year,
              dataMonth: month,
              date: DateTime(year, month + 1, 1),
              insiderRatio: const Value(10.0),
              pledgeRatio: Value(pledgeRatios?[i] ?? pledgeRatio),
              sharesChange: Value(changes[i]),
              sharesIssued: const Value(1000000),
            ),
          );
    }
  }

  Future<List<PriceAlertEntry>> check(String symbol) =>
      db.checkAlerts({symbol: 500.0}, {symbol: 0.0});

  test('INSIDER_SELLING：最近三個資料月合計 ≤ −0.2 個百分點 → 觸發', () async {
    await seedMonths('2330', [-1000, -1000, -1000]);
    await db.createPriceAlert(
      symbol: '2330',
      alertType: AlertParams.typeInsiderSelling,
      targetValue: 0,
    );

    expect(await check('2330'), hasLength(1));
  });

  test('INSIDER_SELLING：每月只少 1 股 → 不觸發', () async {
    await seedMonths('2331', [-1, -1, -1]);
    await db.createPriceAlert(
      symbol: '2331',
      alertType: AlertParams.typeInsiderSelling,
      targetValue: 0,
    );

    expect(await check('2331'), isEmpty);
  });

  test('INSIDER_BUYING：最新增減 ≥ 5 個百分點 → 觸發', () async {
    await seedMonths('2330', [50000]);
    await db.createPriceAlert(
      symbol: '2330',
      alertType: AlertParams.typeInsiderBuying,
      targetValue: 0,
    );

    expect(await check('2330'), hasLength(1));
  });

  test('INSIDER_BUYING：+1 股 → 不觸發', () async {
    await seedMonths('2331', [1]);
    await db.createPriceAlert(
      symbol: '2331',
      alertType: AlertParams.typeInsiderBuying,
      targetValue: 0,
    );

    expect(await check('2331'), isEmpty);
  });

  test('HIGH_PLEDGE_RATIO 讀最新一列的質押比：上個月低、這個月達標 → 觸發', () async {
    await seedMonths(
      '2330',
      [-1, -1],
      pledgeRatios: [1.0, AlertParams.highPledgeRatioPct],
    );
    await db.createPriceAlert(
      symbol: '2330',
      alertType: AlertParams.typeHighPledgeRatio,
      targetValue: 0,
    );

    expect(await check('2330'), hasLength(1));
  });

  test('HIGH_PLEDGE_RATIO 讀最新一列的質押比：上個月達標、這個月低 → 不觸發', () async {
    await seedMonths(
      '2331',
      [-1, -1],
      pledgeRatios: [AlertParams.highPledgeRatioPct, 1.0],
    );
    await db.createPriceAlert(
      symbol: '2331',
      alertType: AlertParams.typeHighPledgeRatio,
      targetValue: 0,
    );

    expect(await check('2331'), isEmpty);
  });
}
