import 'dart:math' as math;

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/portfolio_annualized_return.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/portfolio_data_builders.dart';

void main() {
  /// 第 [n] 天（第 0 天是 2025-01-01）
  DateTime d(int n) => DateTime(2025, 1, 1 + n);

  var nextId = 0;
  PortfolioTransactionEntry tx(
    String symbol,
    String type,
    int day, {
    required double quantity,
    double price = 0,
    double fee = 0,
    double tax = 0,
    int createdMinute = 0,
  }) => createTestPortfolioTransaction(
    id: ++nextId,
    symbol: symbol,
    txType: type,
    date: d(day),
    quantity: quantity,
    price: price,
    fee: fee,
    tax: tax,
    createdAt: DateTime(2025, 1, 1, 0, createdMinute),
  );

  PortfolioTransactionEntry buy(
    String symbol,
    int day, {
    double quantity = 1000,
    double price = 100,
    int createdMinute = 0,
  }) => tx(
    symbol,
    'BUY',
    day,
    quantity: quantity,
    price: price,
    createdMinute: createdMinute,
  );

  PortfolioTransactionEntry sell(
    String symbol,
    int day, {
    double quantity = 1000,
    double price = 100,
    int createdMinute = 0,
  }) => tx(
    symbol,
    'SELL',
    day,
    quantity: quantity,
    price: price,
    createdMinute: createdMinute,
  );

  InvestedCapital capital(
    List<PortfolioTransactionEntry> transactions, {
    required int end,
  }) => InvestedCapital(transactions, end: d(end));

  group('annualReturn', () {
    test('只買一次：兩年 +21% → 每年 10%', () {
      expect(
        capital([buy('A', 0)], end: 730).annualReturn(121000),
        closeTo(0.1, 1e-12),
      );
    });

    test('分批加碼：每筆錢只算投入後的天數', () {
      // 10 萬 × g^(730/365) ＋ 10 萬 × g^(102/365) ＝ 24.2 萬
      expect(
        capital([buy('A', 0), buy('A', 628)], end: 730).annualReturn(242000),
        closeTo(0.1724107845514, 1e-11),
      );
    });

    test('大漲：366 天漲 20 倍', () {
      expect(
        capital([buy('A', 0)], end: 366).annualReturn(2000000),
        closeTo(math.pow(20, 365 / 366) - 1, 1e-9),
      );
    });

    test('虧損：兩年剩 64% → 每年 -20%', () {
      expect(
        capital([buy('A', 0)], end: 730).annualReturn(64000),
        closeTo(-0.2, 1e-12),
      );
    });

    test('全部虧光：-1，剛好放一年也是', () {
      expect(capital([buy('A', 0)], end: 365).annualReturn(0), -1);
      expect(
        capital([buy('A', 0), buy('B', 700)], end: 730).annualReturn(0),
        -1,
      );
    });

    test('全部虧光，賣出的費用還大於收入：-1', () {
      expect(
        capital([
          buy('A', 0),
          tx('A', 'SELL', 730, quantity: 1000, price: 0.001, fee: 2000),
        ], end: 730).annualReturn(0),
        -1,
      );
    });

    test('不賺不賠：0', () {
      expect(capital([buy('A', 0)], end: 730).annualReturn(100000), 0);
    });

    test('手續費與稅算進獲利', () {
      // 成本 100000、一年後拿回 111000 − 500 − 500 ＝ 110000
      expect(
        capital([
          tx('A', 'BUY', 0, quantity: 1000, price: 99, fee: 1000),
          tx('A', 'SELL', 365, quantity: 1000, price: 111, fee: 500, tax: 500),
        ], end: 365).annualReturn(0),
        closeTo(0.1, 1e-12),
      );
    });

    test('現金股利是領到那天拿回的錢', () {
      // (10 萬 × 1.1 − 5000) × 1.1
      expect(
        capital([
          buy('A', 0),
          tx('A', 'DIVIDEND_CASH', 365, quantity: 5000),
        ], end: 730).annualReturn(115500),
        closeTo(0.1, 1e-12),
      );
    });

    test('拿現金股利再買：不算新投入', () {
      // 每年 5%：第一年領 5000 全部再買，第二年底 110250
      expect(
        capital([
          buy('A', 0),
          tx('A', 'DIVIDEND_CASH', 365, quantity: 5000),
          buy('A', 365, quantity: 50),
        ], end: 730).annualReturn(110250),
        closeTo(0.05, 1e-12),
      );
    });

    test('退還股款是調整那天拿回的錢', () {
      // (10 萬 × 1.1 − 1 萬) × 1.1
      expect(
        capital([
          buy('A', 0),
          tx('A', 'ADJUST', 365, quantity: 900, price: 10000),
        ], end: 730).annualReturn(110000),
        closeTo(0.1, 1e-12),
      );
    });

    for (final idleDays in [0, 730, 1095]) {
      test('30 天 +20% 賣光，空手 $idleDays 天再買：多拿回來的錢不滾利息', () {
        // XIRR 在空手 730 天時有三個解（+24.9%、+144%、+685%），1095 天是 +807%
        expect(
          capital([
            buy('A', 0),
            sell('A', 30, price: 120),
            buy('B', 30 + idleDays),
          ], end: 577 + idleDays).annualReturn(100000),
          closeTo(0.1495357270502, 1e-11),
        );
      });
    }

    test('空手期間留著一點零股：結果差不多，不會暴衝', () {
      expect(
        capital([
          buy('A', 0),
          buy('C', 0, quantity: 10),
          sell('A', 30, price: 120),
          buy('B', 760),
        ], end: 1307).annualReturn(101000),
        closeTo(0.1477869811293, 1e-11),
      );
    });

    for (final idleDays in [0, 1095]) {
      test('30 天賠一半賣光，空手 $idleDays 天再買：空手不算時間', () {
        // XIRR 讓沒拿回來的錢在空手時也算時間，空手 1095 天是 -22.1%
        expect(
          capital([
            buy('A', 0),
            sell('A', 30, price: 50),
            buy('B', 30 + idleDays, quantity: 500),
          ], end: 577 + idleDays).annualReturn(50000),
          closeTo(-0.3549791603761, 1e-11),
        );
      });
    }

    test('小數股賣光：加總留下的浮點殘量不算持股，空手不算時間', () {
      // 1.1 + 2.2 - 3.3 是 4.4e-16，不是 0。跟上一條一樣是賠一半、空手 1095 天
      expect(
        capital([
          buy('A', 0, quantity: 1.1, price: 30000, createdMinute: 1),
          buy('A', 0, quantity: 2.2, price: 30000, createdMinute: 2),
          sell('A', 30, quantity: 3.3, price: 15000),
          buy('B', 1125, quantity: 495),
        ], end: 1672).annualReturn(49500),
        closeTo(-0.3549791603761, 1e-11),
      );
    });

    test('總損益剛跨過 0：年化也只動一點點', () {
      double? rateAt(double marketValue) => capital([
        buy('A', 0),
        sell('A', 30, price: 120),
        buy('B', 1125),
      ], end: 1672).annualReturn(marketValue);

      expect(rateAt(79999), allOf(lessThan(0), closeTo(0, 1e-4)));
      expect(rateAt(80000), 0);
      expect(rateAt(80001), allOf(greaterThan(0), closeTo(0, 1e-4)));
    });

    for (final gap in [0, 60]) {
      test('5 年 5 倍，隔 $gap 天換股，再 5 年沒漲：跟抱同一檔一樣', () {
        expect(
          capital([
            buy('A', 0),
            sell('A', 1825, price: 500),
            buy('B', 1825 + gap, quantity: 5000),
          ], end: 3650 + gap).annualReturn(500000),
          closeTo(math.pow(5, 0.1) - 1, 1e-12),
        );
      });
    }

    for (final (late, expected) in [
      (1, 0.1745032305683),
      (5, 0.1740424125278),
      (20, 0.1723427506403),
    ]) {
      test('換股先買新的，晚 $late 天才賣舊的：跟同一天換（17.46%）差不多', () {
        expect(
          capital([
            buy('A', 0),
            buy('B', 1825, quantity: 5000),
            sell('A', 1825 + late, price: 500),
          ], end: 3650).annualReturn(500000),
          closeTo(expected, 1e-11),
        );
      });
    }

    test('用當沖獲利買的股票：原股票賣掉後，年化不會暴衝', () {
      // 早一天賣 A 是 +33.9%
      expect(
        capital([
          buy('A', 0),
          buy('D', 100, quantity: 10000, createdMinute: 1),
          sell('D', 100, quantity: 10000, price: 110, createdMinute: 2),
          buy('B', 400),
          sell('A', 430),
        ], end: 4080).annualReturn(200000),
        closeTo(0.3199069445731, 1e-11),
      );
    });

    for (final (name, symbol, price, buyFirst) in [
      ('別檔', 'D', 100.0, true),
      ('同一檔、先買後賣', 'A', 100.0, true),
      ('同一檔、先賣後買', 'A', 100.0, false),
    ]) {
      test('當天買賣賺 6000（$name）：結果相同', () {
        expect(
          capital([
            buy('A', 0),
            buy(symbol, 300, price: price, createdMinute: buyFirst ? 1 : 2),
            sell(
              symbol,
              300,
              price: price + 6,
              createdMinute: buyFirst ? 2 : 1,
            ),
          ], end: 730).annualReturn(115000),
          closeTo(0.1033450685434, 1e-11),
        );
      });
    }

    test('當天買賣賠掉的超過留著的股票：賠的算那天補的錢，不是 -1', () {
      // 10 萬放兩年、15 萬放 430 天，剩 10 萬
      expect(
        capital([
          buy('A', 0),
          buy('B', 300, quantity: 10000),
          sell('B', 300, quantity: 10000, price: 85),
        ], end: 730).annualReturn(100000),
        closeTo(-0.4665608394510, 1e-11),
      );
    });

    test('賠掉一半後補錢：只有補的錢算新投入', () {
      // 10 萬放兩年、5 萬放一年，剩 10 萬
      expect(
        capital([
          buy('A', 0),
          sell('A', 365, price: 50),
          buy('B', 365),
        ], end: 730).annualReturn(100000),
        closeTo(-0.2192235935956, 1e-11),
      );
    });

    test('每 30 天固定投入 10 萬、每次賠 3%：換算成年，不是 -100%', () {
      // 總虧損 10.8 萬超過任一時點投入的 10 萬
      expect(
        capital([
          for (var i = 0; i < 36; i++) ...[
            buy('S$i', i * 30),
            sell('S$i', (i + 1) * 30, price: 97),
          ],
        ], end: 1080).annualReturn(0),
        closeTo(math.pow(0.97, 365 / 30) - 1, 1e-10),
      );
    });

    test('晚於資料日的交易當成在資料日', () {
      // 資料日之後買的 10 萬沒有天數，市值也含它
      expect(
        capital([buy('A', 0), buy('B', 735)], end: 730).annualReturn(221000),
        closeTo(0.1, 1e-12),
      );
    });

    test('晚於資料日、分散在幾天的換股：全部算在資料日，不算多拿出來的錢', () {
      expect(
        capital([
          buy('A', 0),
          buy('B', 401, quantity: 1100),
          sell('A', 408, price: 110),
        ], end: 400).annualReturn(110000),
        closeTo(0.0908645413626, 1e-11),
      );
    });

    test('交易沒有照日期排：結果相同', () {
      expect(
        capital([
          buy('B', 365, quantity: 500),
          sell('A', 365, price: 110),
          buy('A', 0),
        ], end: 730).annualReturn(55000),
        closeTo(0.1, 1e-12),
      );
    });

    test('賺很多倍的股票換成別檔：新的成本變大，年化還是接著算', () {
      // 2 年 8 倍，換股後第 30 天
      for (final (late, expected) in [
        (0, 1.7146937872033),
        (1, 1.7108296524630),
        (20, 1.6404330751494),
      ]) {
        expect(
          capital([
            buy('A', 0),
            buy('B', 730, quantity: 8000),
            sell('A', 730 + late, price: 800),
          ], end: 760).annualReturn(800000),
          closeTo(expected, 1e-11),
          reason: '晚 $late 天賣',
        );
      }
    });

    test('滿一年 3 倍，賣出隔天才買別檔：年化接著算', () {
      expect(
        capital([
          buy('A', 0),
          sell('A', 366, price: 300),
          buy('B', 367, quantity: 3000),
        ], end: 397).annualReturn(300000),
        closeTo(1.7527758746319, 1e-11),
      );
    });

    test('翻倍後賣一半、拿回本金，剩下放 5 年沒漲', () {
      expect(
        capital([
          buy('A', 0),
          sell('A', 365, quantity: 500, price: 200),
        ], end: 2190).annualReturn(100000),
        closeTo(0.2851990332453, 1e-11),
      );
    });

    test('資料日當天買賣賠掉的超過全部市值：沒有報酬率能解，null', () {
      expect(
        capital([
          buy('A', 0),
          buy('B', 730, quantity: 10000),
          sell('B', 730, quantity: 10000, price: 94),
        ], end: 730).annualReturn(50000),
        isNull,
      );
    });

    group('本金平均放滿一年才換算', () {
      test('364 天：null，市值是 0 也不是 -1', () {
        final held364 = capital([buy('A', 0)], end: 364);
        expect(held364.annualReturn(150000), isNull);
        expect(held364.annualReturn(0), isNull);
      });

      for (final marketValue in [150000.0, 113000.0, 42000.0, 10.0]) {
        test('剛好 365 天、剩 $marketValue：年化就是總報酬', () {
          expect(
            capital([buy('A', 0)], end: 365).annualReturn(marketValue),
            closeTo(marketValue / 100000 - 1, 1e-12),
          );
        });
      }

      test('剛好 365 天，浮點誤差把天數算成 364.99999999999994：照算', () {
        final invested = capital([
          tx('A', 'BUY', 0, quantity: 1, price: 11.3, fee: 20),
        ], end: 365);
        expect(invested.investedDays(1.5).average, lessThan(365));
        expect(invested.annualReturn(46.95), closeTo(0.5, 1e-12));
      });

      test('每月等額買進：滿 16 個月才有', () {
        double? after(int months) => capital([
          for (var i = 0; i < months; i++)
            buy('A', (i * 30.4).round(), quantity: 100),
        ], end: (months * 30.4).round()).annualReturn(months * 10000);

        expect(after(15), isNull);
        expect(after(16), 0);
      });

      test('先大賺一筆，之後只放小部位：null', () {
        // 10 萬放 30 天 +20% 賣光，再放 1 萬 3 年沒漲，換算成每年 +229%
        expect(
          capital([
            buy('A', 0),
            sell('A', 30, price: 120),
            buy('B', 30, quantity: 100),
          ], end: 1125).annualReturn(10000),
          isNull,
        );
      });

      test('停損後只放小部位：沒拿回來的錢不算還在投入，null', () {
        // 100 萬放 30 天 -20%，留 3 萬放 4 年沒漲，換算成每年 -37%
        expect(
          capital([
            buy('A', 0, quantity: 10000),
            sell('A', 30, quantity: 10000, price: 80),
            buy('B', 30, quantity: 300),
          ], end: 1500).annualReturn(30000),
          isNull,
        );
      });

      test('停損後空手很久再進場：空手的日子不算，null', () {
        // 有持股的只有 50 天
        expect(
          capital([
            buy('A', 0, quantity: 10000),
            sell('A', 30, quantity: 10000, price: 80),
            buy('B', 1125, quantity: 2000),
          ], end: 1145).annualReturn(230000),
          isNull,
        );
      });
    });

    group('本金最多的時候，也要平均放滿半年才換算', () {
      test('小額放很久、後來大筆加碼：幾天的跌幅不會換算成一年，null', () {
        // 10 萬 3 年 +30%，加碼 90 萬、10 天 -15%，換算成每年 -50%
        expect(
          capital([
            buy('A', 0),
            buy('B', 1095, quantity: 9000),
          ], end: 1105).annualReturn(895000),
          isNull,
        );
      });

      test('加碼的大筆錢停損賣掉後：一年內還是 null，之後才有', () {
        double? after(int days) => capital([
          buy('A', 0),
          buy('B', 1095, quantity: 9000),
          sell('B', 1105, quantity: 9000, price: 85),
        ], end: 1105 + days).annualReturn(130000);

        expect(after(1), isNull);
        expect(after(90), isNull);
        expect(after(365), isNull);
        expect(after(600), closeTo(-0.1880720786627, 1e-11));
      });

      test('兩年前買 1 萬、30 天前加碼 100 萬，加碼的漲 30%：null', () {
        // 換算成每年 +328%
        expect(
          capital([
            buy('A', 0, quantity: 100),
            buy('B', 700, quantity: 10000),
          ], end: 730).annualReturn(1310000),
          isNull,
        );
      });

      test('放兩年後加碼 3 倍：剛好半年，照算；再多就是 null', () {
        double? topUp(double quantity) => capital([
          buy('A', 0),
          buy('B', 730, quantity: quantity),
        ], end: 730).annualReturn(100000 + quantity * 100);

        expect(topUp(3000), 0);
        expect(topUp(3001), isNull);
      });

      test('賣光後空手超過一年：最近一年沒有本金，照算', () {
        expect(
          capital([
            buy('A', 0),
            sell('A', 400, price: 110),
          ], end: 800).annualReturn(0),
          closeTo(math.pow(1.1, 365 / 400) - 1, 1e-12),
        );
      });

      test('長抱 20 萬，另外用 100 萬做 6 天短線：賣掉後一年內是 null', () {
        double? at(int day) => capital([
          buy('A', 0, quantity: 2000),
          buy('B', 400, quantity: 10000),
          sell('B', 406, quantity: 10000),
        ], end: day).annualReturn(200000);

        expect(at(771), isNull);
        expect(at(772), 0);
      });
    });

    group('沒有自己拿出來的錢：null', () {
      test('沒有交易、只有股票股利', () {
        expect(capital([], end: 400).annualReturn(0), isNull);
        final stockDividend = capital([
          tx('A', 'DIVIDEND_STOCK', 0, quantity: 100),
        ], end: 400);
        expect(stockDividend.annualReturn(5000), isNull);
        expect(stockDividend.annualReturn(0), isNull);
      });

      test('配來的股票賣掉，費用大於收入', () {
        expect(
          capital([
            tx('A', 'DIVIDEND_STOCK', 0, quantity: 100),
            tx('A', 'SELL', 10, quantity: 100, price: 0.1, fee: 20),
          ], end: 400).annualReturn(0),
          isNull,
        );
      });

      for (final price in [99.0, 101.0]) {
        test('只做過當沖，沒有錢放過夜（100 買、$price 賣）', () {
          expect(
            capital([
              buy('A', 0, createdMinute: 1),
              sell('A', 0, price: price, createdMinute: 2),
            ], end: 400).annualReturn(0),
            isNull,
          );
        });
      }

      test('小數股當沖：加總留下的浮點殘量不算放過夜的錢', () {
        // 20.54 + 27.91 + 3.95 + 14.18 比 66.58 多 1.4e-14
        final dayTrade = [
          for (final quantity in [20.54, 27.91, 3.95, 14.18])
            buy('A', 0, quantity: quantity, createdMinute: 1),
          sell('A', 0, quantity: 66.58, price: 99, createdMinute: 2),
        ];
        expect(capital(dayTrade, end: 400).annualReturn(0), isNull);
        expect(
          capital([
            ...dayTrade,
            tx('F', 'DIVIDEND_STOCK', 0, quantity: 100),
          ], end: 400).annualReturn(5000),
          isNull,
        );
      });

      test('賣掉配來的股票再買別檔，漲了或跌到 0', () {
        final fromDividend = capital([
          tx('F', 'DIVIDEND_STOCK', 0, quantity: 1000),
          sell('F', 10),
          buy('B', 10),
        ], end: 800);
        expect(fromDividend.annualReturn(150000), isNull);
        expect(fromDividend.annualReturn(0), isNull);
      });

      test('賣掉配來的股票再買別檔，資料日才第一次拿錢出來', () {
        expect(
          capital([
            tx('F', 'DIVIDEND_STOCK', 0, quantity: 1000),
            sell('F', 10),
            buy('B', 10),
            buy('C', 800, quantity: 500),
          ], end: 800).annualReturn(200000),
          isNull,
        );
      });
    });
  });

  // 大多用 growth 1（不賺不賠）：本金就是還沒拿回來的錢，最多算到持股的成本
  group('investedDays', () {
    test('只買一次：持有天數', () {
      expect(
        capital([buy('A', 0)], end: 400).investedDays(1).average,
        closeTo(400, 1e-9),
      );
    });

    test('加碼：(Σ 成本 × 天數)² ÷ Σ(成本² × 天數)', () {
      // 10 萬放 200 天、40 萬放 200 天
      expect(
        capital([
          buy('A', 0),
          buy('A', 200, quantity: 3000),
        ], end: 400).investedDays(1).average,
        closeTo(1000 * 1000 / (200 + 16 * 200), 1e-9),
      );
    });

    test('同一天分兩筆買同一檔：兩筆都算', () {
      // 10 萬放 200 天、30 萬放 200 天
      expect(
        capital([
          buy('B', 0),
          buy('A', 200, createdMinute: 1),
          buy('A', 200, createdMinute: 2),
        ], end: 400).investedDays(1).average,
        closeTo(320, 1e-9),
      );
    });

    test('買進的手續費也是成本', () {
      // 10 萬放 200 天、30 萬放 200 天；第二筆有一半是手續費
      expect(
        capital([
          buy('A', 0),
          tx('A', 'BUY', 200, quantity: 1000, price: 100, fee: 100000),
        ], end: 400).investedDays(1).average,
        closeTo(320, 1e-9),
      );
    });

    test('兩年前買 1 萬、30 天前加碼 100 萬：約 45 天', () {
      expect(
        capital([
          buy('A', 0, quantity: 100),
          buy('A', 700, quantity: 10000),
        ], end: 730).investedDays(1).average,
        closeTo(37300000 * 37300000 / (700 * 1e8 + 30 * 1.0201e12), 1e-9),
      );
    });

    test('大額短進短出、小額長抱：約 45 天', () {
      // 101 萬放 30 天、1 萬放 700 天
      expect(
        capital([
          buy('A', 0, quantity: 10000),
          buy('B', 0, quantity: 100),
          sell('A', 30, quantity: 10000),
        ], end: 730).investedDays(1).average,
        closeTo(45.35878459883285, 1e-9),
      );
    });

    test('賣掉一部分：成本依比例減少，不是先賣先買的', () {
      // 3 萬放 100 天、1.5 萬放 300 天；先賣先買的會剩 2 萬
      expect(
        capital([
          buy('A', 0, quantity: 100, createdMinute: 1),
          buy('A', 0, quantity: 100, price: 200, createdMinute: 2),
          sell('A', 100, quantity: 100, price: 150),
        ], end: 400).investedDays(1).average,
        closeTo(2500 / 7, 1e-9),
      );
    });

    test('分兩次賣：第二次照剩下的股數算比例', () {
      // 10 萬放 100 天、5 萬放 100 天、2.5 萬放 200 天
      expect(
        capital([
          buy('A', 0),
          sell('A', 100, quantity: 500),
          sell('A', 200, quantity: 250),
        ], end: 400).investedDays(1).average,
        closeTo(3200 / 11, 1e-9),
      );
    });

    test('同一天分兩筆賣：兩筆都算', () {
      // 10 萬放 100 天、5 萬放 300 天
      expect(
        capital([
          buy('A', 0),
          sell('A', 100, quantity: 300, price: 80, createdMinute: 1),
          sell('A', 100, quantity: 200, price: 80, createdMinute: 2),
        ], end: 400).investedDays(1).average,
        closeTo(2500 / 7, 1e-9),
      );
    });

    test('股票股利加股數：之後的賣出照新股數算比例', () {
      // 10 萬放 100 天、5 萬放 300 天
      expect(
        capital([
          buy('A', 0),
          tx('A', 'DIVIDEND_STOCK', 50, quantity: 1000),
          sell('A', 100, price: 50),
        ], end: 400).investedDays(1).average,
        closeTo(2500 / 7, 1e-9),
      );
    });

    test('現金股利：拿回的錢不再算本金，不影響股數與成本', () {
      // 10 萬放 100 天、9 萬放 100 天；之後賣一半只拿回 3.5 萬，剩 5.5 萬沒
      // 拿回來，但留下的股票成本是 5 萬，5 萬放 200 天
      expect(
        capital([
          buy('A', 0),
          tx('A', 'DIVIDEND_CASH', 100, quantity: 10000),
          sell('A', 200, quantity: 500, price: 70),
        ], end: 400).investedDays(1).average,
        closeTo(2900 * 2900 / (100 * 100 + 100 * 81 + 200 * 25), 1e-9),
      );
    });

    test('股數調整把股數設成調整後股數：之後的賣出照新股數算比例', () {
      // 10 萬放 100 天、5 萬放 300 天
      expect(
        capital([
          buy('A', 0),
          tx('A', 'ADJUST', 50, quantity: 4000),
          sell('A', 100, quantity: 2000, price: 25),
        ], end: 400).investedDays(1).average,
        closeTo(2500 / 7, 1e-9),
      );
    });

    test('同一天先記買進、後記股數調整：照調整排在前面算', () {
      // 調整成 2000 股，再買 1000 股 → 3000 股；之後賣一半。10 萬放 100 天、
      // 20 萬放 100 天、10 萬放 200 天
      expect(
        capital([
          buy('A', 0),
          buy('A', 100, createdMinute: 1),
          tx('A', 'ADJUST', 100, quantity: 2000, createdMinute: 2),
          sell('A', 200, quantity: 1500, price: 60),
        ], end: 400).investedDays(1).average,
        closeTo(2500 / 7, 1e-9),
      );
    });

    test('退還股款：成本減少', () {
      // 10 萬放 100 天、9 萬放 300 天
      expect(
        capital([
          buy('A', 0),
          tx('A', 'ADJUST', 100, quantity: 900, price: 10000),
        ], end: 400).investedDays(1).average,
        closeTo(3700 * 3700 / (100 * 100 + 300 * 81), 1e-9),
      );
    });

    test('退還股款後同一檔再賣：退款只扣一次', () {
      // 10 萬、9 萬、4.5 萬、3.6 萬各放 100 天
      final days = capital([
        buy('A', 0),
        tx('A', 'ADJUST', 100, quantity: 900, price: 10000),
        sell('A', 200, quantity: 450),
        sell('A', 300, quantity: 90),
      ], end: 400).investedDays(1);
      expect(days.average, closeTo(271 * 271 / 214.21, 1e-9));
      expect(days.atPeak, closeTo(271, 1e-9));
    });

    test('退還股款大於成本：那檔成本是 0，不影響別檔', () {
      // 30 萬放 100 天；D 賠掉 9 萬，沒拿回來的還有 14 萬，但留下的成本只有 B
      // 的 10 萬，放 300 天
      expect(
        capital([
          buy('A', 0),
          buy('B', 0),
          buy('D', 0),
          tx('A', 'ADJUST', 100, quantity: 900, price: 150000),
          sell('D', 100, price: 10),
        ], end: 400).investedDays(1).average,
        closeTo(300, 1e-9),
      );
    });

    test('賣出超過持有：當成賣光，不影響別檔', () {
      // 20 萬放 100 天、10 萬放 300 天
      expect(
        capital([
          buy('A', 0),
          buy('B', 0),
          sell('A', 100, quantity: 1500, price: 50),
        ], end: 400).investedDays(1).average,
        closeTo(2500 / 7, 1e-9),
      );
    });

    test('沒有持股的賣出：成本是 0，不影響別檔', () {
      expect(
        capital([
          buy('A', 0),
          sell('B', 100, price: 0),
        ], end: 400).investedDays(1).average,
        closeTo(400, 1e-9),
      );
    });

    test('賣出超過持有後再買：股數從 0 算起', () {
      // 10 萬放 100 天、空手 100 天、10 萬放 100 天、5 萬放 100 天
      expect(
        capital([
          buy('A', 0),
          sell('A', 100, quantity: 2000, price: 50),
          buy('A', 200),
          sell('A', 300, quantity: 500),
        ], end: 400).investedDays(1).average,
        closeTo(2500 / 9, 1e-9),
      );
    });

    test('空手的天數不算', () {
      expect(
        capital([
          buy('A', 0),
          sell('A', 100),
          buy('A', 300),
        ], end: 400).investedDays(1).average,
        closeTo(200, 1e-9),
      );
    });

    for (final buyFirst in [true, false]) {
      test('同一天換股，${buyFirst ? '先記買進' : '先記賣出'}：天數接著算', () {
        expect(
          capital([
            buy('A', 0),
            sell('A', 100, createdMinute: buyFirst ? 2 : 1),
            buy('B', 100, createdMinute: buyFirst ? 1 : 2),
          ], end: 400).investedDays(1).average,
          closeTo(400, 1e-9),
        );
      });
    }

    test('換股晚一天賣：只有重疊那天不同', () {
      // 10 萬放 399 天、20 萬放 1 天
      expect(
        capital([
          buy('A', 0),
          buy('B', 100),
          sell('A', 101),
        ], end: 400).investedDays(1).average,
        closeTo(401 * 401 / (399 + 4), 1e-9),
      );
    });

    for (final (name, symbol, buyFirst) in [
      ('別檔', 'D', true),
      ('同一檔、先買後賣', 'A', true),
      ('同一檔、先賣後買', 'A', false),
    ]) {
      test('長期持有中做過一次大額當沖（$name）：不變', () {
        expect(
          capital([
            buy('A', 0, quantity: 10000),
            buy(
              symbol,
              500,
              quantity: 10000,
              price: 150,
              createdMinute: buyFirst ? 1 : 2,
            ),
            sell(
              symbol,
              500,
              quantity: 10000,
              price: 150,
              createdMinute: buyFirst ? 2 : 1,
            ),
          ], end: 1095).investedDays(1).average,
          closeTo(1095, 1e-9),
        );
      });
    }

    test('同一檔同一天買得比賣得多：只有多出來的算買進', () {
      // 10 萬放 200 天；買 3000 股、賣 1000 股 → 加 2000 股 × 200 元，50 萬放
      // 200 天
      expect(
        capital([
          buy('A', 0),
          buy('A', 200, quantity: 3000, price: 200, createdMinute: 1),
          sell('A', 200, createdMinute: 2),
        ], end: 400).investedDays(1).average,
        closeTo(3600 / 13, 1e-9),
      );
    });

    test('同一檔同一天賣得比買得多：只有多出來的算賣出', () {
      // 40 萬放 200 天；賣 3000 股、買 1000 股 → 減 2000 股，20 萬放 200 天
      expect(
        capital([
          buy('A', 0, quantity: 4000),
          sell('A', 200, quantity: 3000, price: 50, createdMinute: 1),
          buy('A', 200, price: 50, createdMinute: 2),
        ], end: 400).investedDays(1).average,
        closeTo(360, 1e-9),
      );
    });

    test('資料日當天與之後的交易：沒有天數', () {
      expect(
        capital([
          buy('A', 0),
          buy('A', 400, quantity: 3000),
          sell('A', 402, quantity: 4000),
        ], end: 400).investedDays(1).average,
        closeTo(400, 1e-9),
      );
    });

    test('交易沒有照日期排：結果相同', () {
      // 10 萬放 100 天；照傳入的順序走會先賣再買
      expect(
        capital([
          sell('A', 100),
          buy('A', 0),
        ], end: 400).investedDays(1).average,
        closeTo(100, 1e-9),
      );
    });

    test('停損賣光再買小部位：沒拿回來的錢不算還在投入', () {
      // 100 萬放 1 天、1 萬放 730 天
      expect(
        capital([
          buy('A', 0, quantity: 10000),
          sell('A', 1, quantity: 10000, price: 93),
          buy('B', 1, quantity: 100),
        ], end: 731).investedDays(1).average,
        closeTo(830 * 830 / (10000 + 730), 1e-9),
      );
    });

    test('拿回的錢比拿出來的多：還有持股也沒有本金', () {
      // 10 萬放 200 天，賣一半就拿回 10 萬
      expect(
        capital([
          buy('A', 0),
          sell('A', 200, quantity: 500, price: 200),
        ], end: 400).investedDays(1).average,
        closeTo(200, 1e-9),
      );
    });

    test('拿回一部分獲利：剩下的餘額扣掉之前的獲利才是本金', () {
      // 每年 2 倍。一年後 20 萬，賣一半拿回 15 萬，剩 5 萬等於一開始的 2.5 萬
      expect(
        capital([
          buy('A', 0),
          sell('A', 365, quantity: 500, price: 300),
        ], end: 730).investedDays(2).average,
        closeTo(12.5 * 12.5 / (100 + 2.5 * 2.5) * 365, 1e-9),
      );
    });

    test('拿回的錢比拿出來的多：到再買之前，多拿的部分與累計倍數都不變', () {
      // 每年 2 倍。一年後 20 萬，賣一半拿回 25 萬（多 5 萬）；再一年買 20 萬，
      // 餘額 15 萬，等於一開始的 7.5 萬
      expect(
        capital([
          buy('A', 0),
          sell('A', 365, quantity: 500, price: 500),
          buy('B', 730, quantity: 2000),
        ], end: 1095).investedDays(2).average,
        closeTo(17.5 * 17.5 / (100 + 7.5 * 7.5) * 365, 1e-9),
      );
    });

    test('空手的期間：累計倍數不變', () {
      // 每年剩一半。一年後剩 5 萬，賣掉只拿回 4 萬；空手一年後買 3 萬，等於
      // 一開始的 6 萬
      expect(
        capital([
          buy('A', 0),
          sell('A', 365, price: 40),
          buy('B', 730, quantity: 300),
        ], end: 1095).investedDays(0.5).average,
        closeTo(16 * 16 / (100 + 36) * 365, 1e-9),
      );
    });

    test('沒拿回來的錢比成本多：算成本，也先扣掉之前的獲利', () {
      // 每年 2 倍。一年後 20 萬，A 只賣了 5 萬，另外買 20 萬的 B：沒拿回來的有
      // 35 萬，但成本只有 B 的 20 萬，等於一開始的 10 萬
      expect(
        capital([
          buy('A', 0),
          sell('A', 365, price: 50),
          buy('B', 365, quantity: 2000),
        ], end: 730).investedDays(2).average,
        closeTo(730, 1e-9),
      );
    });

    test('換股：新股票的成本先扣掉之前的獲利', () {
      // 每年變成 √8 倍，兩年 8 倍換股：本金還是 10 萬
      final days = capital([
        buy('A', 0),
        sell('A', 730, price: 800),
        buy('B', 730, quantity: 8000),
      ], end: 820).investedDays(math.sqrt(8));
      expect(days.average, closeTo(820, 1e-9));
      expect(days.atPeak, closeTo(820, 1e-9));
    });

    test('退還股款：減掉的成本也先扣掉之前的獲利', () {
      // 每年 2 倍。A 一年後退 20 萬，等於一開始的 10 萬，成本剩 10 萬；D 賣掉
      // 拿回 10 萬，賺錢時應該有 20 萬，所以沒拿回來的比成本多
      expect(
        capital([
          buy('A', 0, quantity: 2000),
          buy('D', 0),
          tx('A', 'ADJUST', 365, quantity: 1000, price: 200000),
          sell('D', 365),
        ], end: 730).investedDays(2).average,
        closeTo(40 * 40 / (30 * 30 + 10 * 10) * 365, 1e-9),
      );
    });

    group('atPeak', () {
      test('只買一次：持有天數', () {
        expect(
          capital([buy('A', 0)], end: 400).investedDays(1).atPeak,
          closeTo(400, 1e-9),
        );
      });

      test('資料日當天才加碼：算進最多的本金', () {
        // 10 萬放 1095 天 ÷ 100 萬
        expect(
          capital([
            buy('A', 0),
            buy('B', 1095, quantity: 9000),
          ], end: 1095).investedDays(1).atPeak,
          closeTo(109.5, 1e-9),
        );
      });

      test('一年以前的大筆短線：不算進最多的本金', () {
        double atPeak(int end) => capital([
          buy('A', 0, quantity: 2000),
          buy('B', 400, quantity: 10000),
          sell('B', 406, quantity: 10000),
        ], end: end).investedDays(1).atPeak;

        // (20 萬 × 771 ＋ 100 萬 × 6) ÷ 120 萬
        expect(atPeak(771), closeTo(133.5, 1e-9));
        // (20 萬 × 772 ＋ 100 萬 × 6) ÷ 20 萬
        expect(atPeak(772), closeTo(802, 1e-9));
      });
    });
  });
}
