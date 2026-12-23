import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/models/twse/intraday_quote.dart';
import 'package:daredevil/data/remote/intraday_quote_client.dart';
import 'package:daredevil/domain/services/alert/intraday_alert_monitor.dart';

class MockDb extends Mock implements AppDatabase {}

class MockClient extends Mock implements IntradayQuoteClient {}

/// 盤中提醒監控(2026-08-08)。
///
/// 觸價的語意是「**開始觀察**」不是下單,所以:
/// - 同一筆提醒只叫一次(標記已觸發後不再重複叫)
/// - 觸發後回報觸價快照供 UI/通知使用
/// - 停用中的提醒不參與
/// - 只比今天的報價
void main() {
  setUpAll(() => registerFallbackValue(<String, String>{}));

  final now = DateTime(2026, 10, 23, 10, 5);
  final today = DateTime(2026, 10, 23);
  final previousTradingDay = DateTime(2026, 10, 22);

  late MockDb db;
  late MockClient client;
  late IntradayAlertMonitor monitor;

  PriceAlertEntry alert({
    int id = 1,
    String symbol = '3231',
    String type = 'BELOW',
    double target = 179.95,
    String? note = '跌破10MA',
  }) => PriceAlertEntry(
    id: id,
    symbol: symbol,
    alertType: type,
    targetValue: target,
    isActive: true,
    triggeredAt: null,
    note: note,
    createdAt: DateTime(2026, 8, 8),
  );

  StockMasterEntry stock(String s, String market) => StockMasterEntry(
    symbol: s,
    name: '測試$s',
    market: market,
    industry: 'x',
    isActive: true,
    updatedAt: DateTime(2026, 8, 8),
  );

  IntradayQuote quoteOn(DateTime? date, String s, double price) =>
      IntradayQuote(
        symbol: s,
        name: '測試$s',
        price: price,
        previousClose: 183.5,
        priceSource: QuotePriceSource.trade,
        hasBid: true,
        hasAsk: true,
        date: date,
      );

  IntradayQuote quote(String s, double price) => quoteOn(today, s, price);

  void stubQuotes(List<IntradayQuote> quotes) {
    when(() => client.fetchQuotes(any())).thenAnswer(
      (_) async => (
        quotes: {for (final q in quotes) q.symbol: q},
        errors: const <String>[],
      ),
    );
  }

  setUp(() {
    db = MockDb();
    client = MockClient();
    monitor = IntradayAlertMonitor(database: db, client: client);
    // 原子認領:預設搶到(跨 process 去重的行為另有專測)
    when(
      () => db.claimAlertTrigger(any(), now: any(named: 'now')),
    ).thenAnswer((_) async => true);
    when(
      () => db.getAllActiveStocks(),
    ).thenAnswer((_) async => [stock('3231', 'TWSE')]);
  });

  test('🚨 跌破目標 → 觸發、標記、回報快照', () async {
    when(() => db.getActiveAlerts()).thenAnswer((_) async => [alert()]);
    when(() => client.fetchQuotes(any())).thenAnswer(
      (_) async =>
          (quotes: {'3231': quote('3231', 179.5)}, errors: const <String>[]),
    );

    final fired = (await monitor.check(now: now)).fired;

    expect(fired.length, 1);
    expect(fired.single.alert.id, 1);
    expect(fired.single.quote.price, 179.5);
    verify(() => db.claimAlertTrigger(1, now: any(named: 'now'))).called(1);
  });

  test('未達目標 → 不觸發、不寫 DB', () async {
    when(() => db.getActiveAlerts()).thenAnswer((_) async => [alert()]);
    when(() => client.fetchQuotes(any())).thenAnswer(
      (_) async =>
          (quotes: {'3231': quote('3231', 181.0)}, errors: const <String>[]),
    );

    expect((await monitor.check(now: now)).fired, isEmpty);
    verifyNever(() => db.claimAlertTrigger(any(), now: any(named: 'now')));
  });

  test('🚨 鎖跌停、當輪沒有成交 → 跌破照常觸發(修正前拿不到價格)', () async {
    // 2026-10-05 實測:漲停鎖住且當輪沒有成交時 z、pz 都是 '-'、買方五檔
    // 首格 0(市價委託);跌停鎖住是鏡像。修正前解析把這類列整檔丟掉,
    // 鎖住期間只有剛好碰到成交的那幾輪拿得到價格——偏偏是最需要提醒的
    // 時候。下面這列是合成資料(鏡像實測漲停列),報價走真的
    // parseResponse,不手刻 IntradayQuote
    when(
      () => db.getActiveAlerts(),
    ).thenAnswer((_) async => [alert(target: 340.0)]);
    final parsed = IntradayQuote.parseResponse({
      'rtcode': '0000',
      'msgArray': [
        {
          'c': '3231',
          'n': '測試3231',
          'd': '20261023',
          'z': '-',
          'pz': '-',
          'y': '372.5',
          'u': '409.5',
          'w': '335.5',
          'b': '-',
          'a': '0.0000_335.5000_336.0000_',
        },
      ],
    });
    when(
      () => client.fetchQuotes(any()),
    ).thenAnswer((_) async => (quotes: parsed, errors: const <String>[]));

    final fired = (await monitor.check(now: now)).fired;

    expect(fired.single.quote.price, 335.5);
  });

  test('🚨 向上型:突破才觸發', () async {
    when(
      () => db.getActiveAlerts(),
    ).thenAnswer((_) async => [alert(type: 'ABOVE', target: 202.5)]);
    when(() => client.fetchQuotes(any())).thenAnswer(
      (_) async =>
          (quotes: {'3231': quote('3231', 203.0)}, errors: const <String>[]),
    );

    expect((await monitor.check(now: now)).fired.length, 1);
  });

  test('🚨 已觸發過的不重複叫(語意是開始觀察,不是持續嗶)', () async {
    final done = PriceAlertEntry(
      id: 2,
      symbol: '3231',
      alertType: 'BELOW',
      targetValue: 179.95,
      isActive: true,
      triggeredAt: DateTime(2026, 8, 8, 10),
      note: null,
      createdAt: DateTime(2026, 8, 8),
    );
    when(() => db.getActiveAlerts()).thenAnswer((_) async => [done]);
    when(() => client.fetchQuotes(any())).thenAnswer(
      (_) async =>
          (quotes: {'3231': quote('3231', 170.0)}, errors: const <String>[]),
    );

    expect((await monitor.check(now: now)).fired, isEmpty);
    verifyNever(() => db.claimAlertTrigger(any(), now: any(named: 'now')));
  });

  test('🚨 診斷數字誠實回報(CLI 唯一的故障偵測依據)', () async {
    // 2026-08-08 變異測試:把 quotesFetched 改成 wanted.length(永遠健康)
    // 全部測試照樣綠——而 CLI 的 exit-1 分支完全靠這兩個數字,等於故障
    // 偵測被靜默停用。
    when(() => db.getActiveAlerts()).thenAnswer((_) async => [alert()]);
    when(() => client.fetchQuotes(any())).thenAnswer(
      (_) async =>
          (quotes: const <String, IntradayQuote>{}, errors: const <String>[]),
    );

    final r = await monitor.check(now: now);

    expect(r.symbolsWanted, 1, reason: '有一檔要查');
    expect(r.quotesFetched, 0, reason: '報價全滅必須誠實回報 0,不可回報 wanted');
  });

  test('報價成功時 quotesFetched 反映實際筆數', () async {
    when(() => db.getActiveAlerts()).thenAnswer((_) async => [alert()]);
    when(() => client.fetchQuotes(any())).thenAnswer(
      (_) async =>
          (quotes: {'3231': quote('3231', 181.0)}, errors: const <String>[]),
    );

    final r = await monitor.check(now: now);
    expect(r.quotesFetched, 1);
    expect(r.symbolsWanted, 1);
  });

  test('沒有待監控提醒 → 完全不打 API(省流量也省被限流)', () async {
    when(() => db.getActiveAlerts()).thenAnswer((_) async => []);

    expect((await monitor.check(now: now)).fired, isEmpty);
    verifyNever(() => client.fetchQuotes(any()));
  });

  test('🚨 報價缺該檔(停牌/API 漏) → 略過,不當成觸發', () async {
    when(() => db.getActiveAlerts()).thenAnswer((_) async => [alert()]);
    when(() => client.fetchQuotes(any())).thenAnswer(
      (_) async =>
          (quotes: const <String, IntradayQuote>{}, errors: const <String>[]),
    );

    expect((await monitor.check(now: now)).fired, isEmpty);
    verifyNever(() => db.claimAlertTrigger(any(), now: any(named: 'now')));
  });

  group('只比今天的報價', () {
    // 停市日(日曆沒標的,例如颱風)與剛開盤的幾秒,證交所回的是前一個
    // 交易日的報價。每筆提醒只響一次,拿舊價格比到了就白白用掉
    test('🚨 前一個交易日的報價已到價 → 不觸發、不認領', () async {
      when(() => db.getActiveAlerts()).thenAnswer(
        (_) async => [alert(), alert(id: 2, type: 'ABOVE', target: 170)],
      );
      stubQuotes([quoteOn(previousTradingDay, '3231', 179.5)]);

      final r = await monitor.check(now: now);

      expect(r.fired, isEmpty);
      verifyNever(() => db.claimAlertTrigger(any(), now: any(named: 'now')));
      expect(r.quotesToday, 0);
      expect(r.quotesFetched, 1, reason: '有拿到報價,不是抓取失敗');
      expect(r.quoteErrors, isEmpty);
    });

    test('🚨 報價沒有日期 → 不觸發,而且算抓取失敗', () async {
      // 證交所改了日期欄位的話每檔都會沒有日期。當成「今天尚無報價」的
      // 話,提醒整天不響、日誌卻一切正常
      when(() => db.getActiveAlerts()).thenAnswer((_) async => [alert()]);
      when(() => client.fetchQuotes(any())).thenAnswer(
        (_) async => (
          quotes: {'3231': quoteOn(null, '3231', 179.5)},
          errors: const ['某一批逾時'],
        ),
      );
      // App 只拿 fired,這件事在 App 只剩日誌看得到
      final warnings = <String>[];
      AppLogger.setSentryDelegates(
        breadcrumb: (message, _, level, _) {
          if (level == 'warning') warnings.add(message);
        },
      );
      addTearDown(AppLogger.setSentryDelegates);

      final r = await monitor.check(now: now);

      expect(warnings.single, contains('1 檔報價沒有日期'));

      expect(r.fired, isEmpty);
      verifyNever(() => db.claimAlertTrigger(any(), now: any(named: 'now')));
      expect(r.quotesFetched, 0);
      expect(r.quotesToday, 0);
      expect(r.quoteErrors, ['某一批逾時', '1 檔報價沒有日期,無法判斷是不是今天的']);
    });

    test('一檔是今天的、一檔還是前一天的 → 只比今天的那檔', () async {
      when(
        () => db.getActiveAlerts(),
      ).thenAnswer((_) async => [alert(symbol: '6538'), alert(id: 2)]);
      when(
        () => db.getAllActiveStocks(),
      ).thenAnswer((_) async => [stock('3231', 'TWSE'), stock('6538', 'TPEx')]);
      stubQuotes([
        quoteOn(previousTradingDay, '6538', 179.5),
        quote('3231', 179.5),
      ]);

      final r = await monitor.check(now: now);

      expect(r.fired.map((f) => f.alert.id), [2]);
      expect(r.quotesToday, 1);
      expect(r.quotesFetched, 2);
    });
  });

  test('市場別由 stock_master 決定,不從代號猜', () async {
    when(
      () => db.getActiveAlerts(),
    ).thenAnswer((_) async => [alert(symbol: '6538')]);
    when(
      () => db.getAllActiveStocks(),
    ).thenAnswer((_) async => [stock('6538', 'TPEx')]);
    when(() => client.fetchQuotes(any())).thenAnswer(
      (_) async =>
          (quotes: const <String, IntradayQuote>{}, errors: const <String>[]),
    );

    await monitor.check(now: now);

    final captured =
        verify(() => client.fetchQuotes(captureAny())).captured.single
            as Map<String, String>;
    expect(captured['6538'], 'TPEx');
  });

  test('🚨 認領失敗(別的 process 先觸發)→ 不列入 fired,不重複通知', () async {
    when(() => db.getActiveAlerts()).thenAnswer((_) async => [alert()]);
    when(() => client.fetchQuotes(any())).thenAnswer(
      (_) async =>
          (quotes: {'3231': quote('3231', 179.5)}, errors: const <String>[]),
    );
    when(
      () => db.claimAlertTrigger(any(), now: any(named: 'now')),
    ).thenAnswer((_) async => false);

    final r = await monitor.check(now: now);

    expect(r.fired, isEmpty, reason: 'launchd CLI 已經叫過了,app 不要再叫一次');
  });

  test('🚨 認領到一半資料庫被鎖住 → 前面認領到的照樣回傳，並標明中斷', () async {
    // 往外拋的話，前面那筆已經標成觸發，卻沒有人會通知
    when(
      () => db.getActiveAlerts(),
    ).thenAnswer((_) async => [alert(), alert(id: 2), alert(id: 3)]);
    stubQuotes([quote('3231', 179.5)]);
    when(
      () => db.claimAlertTrigger(2, now: any(named: 'now')),
    ).thenAnswer((_) async => throw StateError('database is locked'));

    final r = await monitor.check(now: now);

    expect(r.fired.map((f) => f.alert.id), [1]);
    expect(r.claimInterrupted, isTrue);
    verifyNever(() => db.claimAlertTrigger(3, now: any(named: 'now')));
  });

  test('第一筆就認領失敗 → 往外拋（沒有人在等通知）', () async {
    when(() => db.getActiveAlerts()).thenAnswer((_) async => [alert()]);
    stubQuotes([quote('3231', 179.5)]);
    when(
      () => db.claimAlertTrigger(1, now: any(named: 'now')),
    ).thenAnswer((_) async => throw StateError('database is locked'));

    await expectLater(monitor.check(now: now), throwsStateError);
  });

  test('🚨 報價批次錯誤要浮到 MonitorResult(AOT CLI 的日誌靠它)', () async {
    when(() => db.getActiveAlerts()).thenAnswer((_) async => [alert()]);
    when(() => client.fetchQuotes(any())).thenAnswer(
      (_) async => (
        quotes: const <String, IntradayQuote>{},
        errors: const ['DioException.connectionTimeout: MIS 沒回'],
      ),
    );

    final r = await monitor.check(now: now);

    expect(r.quotesFetched, 0);
    expect(r.quoteErrors, const ['DioException.connectionTimeout: MIS 沒回']);
  });

  test('🚨 symbol 不在主檔 → 必須計入 symbolsUnresolvable,不得靜默消失', () async {
    // 全面稽核發現:pending 提醒的 symbol 若不在 getAllActiveStocks
    // (下市/isActive=false/主檔同步異常),它連分母都進不去——CLI 覆蓋率
    // 閘門算出 100%、heartbeat 印 ok,該提醒永遠掛著且無任何可見症狀。
    // 「觸價=開始觀察」的紀律整個落空。
    when(() => db.getActiveAlerts()).thenAnswer(
      (_) async => [alert(id: 1, symbol: '3231'), alert(id: 2, symbol: '9999')],
    );
    when(() => client.fetchQuotes(any())).thenAnswer(
      (_) async =>
          (quotes: {'3231': quote('3231', 181.0)}, errors: const <String>[]),
    );

    final result = await monitor.check(now: now);

    expect(result.symbolsUnresolvable, 1, reason: '9999 不在主檔');
    expect(result.symbolsWanted, 1, reason: '3231 照常監控,不受牽連');
  });

  test('🚨 全部 symbol 都查不到 → unresolvable=全數,不得回「空場一切正常」', () async {
    when(() => db.getActiveAlerts()).thenAnswer(
      (_) async => [alert(id: 1, symbol: '9998'), alert(id: 2, symbol: '9999')],
    );

    final result = await monitor.check(now: now);

    expect(result.symbolsUnresolvable, 2);
    expect(result.symbolsWanted, 0);
    verifyNever(() => client.fetchQuotes(any()));
  });
}
