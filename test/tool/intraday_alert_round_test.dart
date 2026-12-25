import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/rule_params_alert.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/models/twse/intraday_quote.dart';
import 'package:daredevil/data/remote/intraday_quote_client.dart';

import '../../tool/intraday_alert_check.dart';

class _MockClient extends Mock implements IntradayQuoteClient {}

class _CapturedStderr extends Fake implements Stdout {
  _CapturedStderr(this.lines);

  final List<Object?> lines;

  @override
  void writeln([Object? object = '']) => lines.add(object);
}

class _FlakyDb extends AppDatabase {
  _FlakyDb() : super.forTesting();

  /// 第幾次認領開始失敗（從 1 算）
  int failClaimFrom = 99;
  bool failConsume = false;
  var _claims = 0;

  @override
  Future<bool> claimAlertTrigger(int id, {DateTime? now}) =>
      ++_claims >= failClaimFrom
      ? Future.error(StateError('database is locked'))
      : super.claimAlertTrigger(id, now: now);

  @override
  Future<bool> consumeAlertClaim(int id, {required DateTime stamp}) =>
      failConsume
      ? Future.error(StateError('database is locked'))
      : super.consumeAlertClaim(id, stamp: stamp);
}

/// 排程的一輪：比價、發通知、留心跳、結束碼。
///
/// 比到的提醒當下就標成已觸發，兩個行程才不會重複通知。所以比完之後不論這
/// 一輪還有什麼問題，到價的都要通知出去：沒通知就結束的話，要等認領逾期才會
/// 重比，那時價格可能已經彈回去。
void main() {
  setUpAll(() => registerFallbackValue(<String, String>{}));

  final now = DateTime(2026, 10, 21, 10, 5);
  const symbols = ['1101', '1102', '1103', '1104', '1105'];

  late _FlakyDb db;
  late _MockClient client;
  late List<String> beats;
  late List<String> notified;

  setUp(() async {
    db = _FlakyDb();
    client = _MockClient();
    beats = [];
    notified = [];
    await db.upsertStocks([
      for (final s in symbols)
        StockMasterCompanion.insert(symbol: s, name: '測試$s', market: 'TWSE'),
    ]);
    for (final s in symbols) {
      await db.createPriceAlert(
        symbol: s,
        alertType: AlertParams.typeBelow,
        targetValue: 100,
      );
    }
  });

  tearDown(() => db.close());

  IntradayQuote quote(String symbol, double price, {DateTime? date}) =>
      IntradayQuote(
        symbol: symbol,
        name: '測試$symbol',
        price: price,
        previousClose: 105,
        priceSource: QuotePriceSource.trade,
        hasBid: true,
        hasAsk: true,
        date: date,
      );

  /// [prices] 是這一輪拿到的；沒列的是沒拿到。
  Future<int> round(
    Map<String, double> prices, {
    List<String> errors = const [],
    DateTime? date,
    bool undated = false,
    Future<bool> Function(String title)? notify,
  }) {
    when(() => client.fetchQuotes(any())).thenAnswer(
      (_) async => (
        quotes: {
          for (final MapEntry(:key, :value) in prices.entries)
            key: quote(key, value, date: undated ? null : date ?? now),
        },
        errors: errors,
      ),
    );
    return checkOnce(
      database: db,
      client: client,
      now: now,
      beat: beats.add,
      notify: ({required title, required body}) async {
        notified.add(title);
        return notify == null || await notify(title);
      },
    );
  }

  Future<PriceAlertEntry> alertOf(String symbol) async =>
      (await db.getAllAlerts()).singleWhere((a) => a.symbol == symbol);

  Map<String, double> all(double price) => {for (final s in symbols) s: price};

  test('都拿到、一檔到價 → 通知、用掉那筆提醒、結束碼 0', () async {
    final code = await round({...all(101), '1103': 99});

    expect(notified, [contains('1103')]);
    expect((await alertOf('1103')).isActive, isFalse);
    expect((await alertOf('1101')).isActive, isTrue);
    expect(beats, ['觸價 1 筆,osascript 接受 1 筆(未確認送達)']);
    expect(code, 0);
  });

  test('沒寫備註的提醒：通知標題的目標價寫兩位小數', () async {
    await db.createPriceAlert(
      symbol: '1101',
      alertType: AlertParams.typeAbove,
      targetValue: 123.5,
    );

    await round({...all(101), '1101': 124});

    expect(notified, ['1101 測試1101 突破 123.50']);
  });

  test('都拿到、沒有到價 → 不通知、結束碼 0', () async {
    final code = await round(all(101));

    expect(notified, isEmpty);
    expect(beats, ['ok(無觸價,報價 5/5)']);
    expect(code, 0);
  });

  group('覆蓋不足', () {
    test('🚨 拿到的裡面有到價 → 照樣通知，心跳寫明覆蓋不足、結束碼 1', () async {
      final code = await round(
        {'1101': 99, '1102': 101},
        errors: ['receiveTimeout'],
      );

      expect(notified, [contains('1101')]);
      final alert = await alertOf('1101');
      expect(alert.isActive, isFalse, reason: '通知過就用掉，不會再響');
      expect(
        beats.single,
        'PARTIAL: 觸價 1 筆,osascript 接受 1 筆(未確認送達)'
        ',報價僅 2/5,未達 80% 覆蓋: receiveTimeout',
      );
      expect(code, 1);
    });

    test('🚨 通知沒發出去 → 放回去，下一輪可以再比', () async {
      final code = await round({'1101': 99}, notify: (_) async => false);

      final alert = await alertOf('1101');
      expect(alert.isActive, isTrue);
      expect(alert.triggeredAt, isNull);
      expect(beats.single, startsWith('PARTIAL: 觸價 1 筆,osascript 接受 0 筆'));
      expect(code, 1);
    });

    test('沒有到價 → 不通知，心跳寫明覆蓋不足、結束碼 1', () async {
      final code = await round(
        {'1101': 101, '1102': 101},
        errors: ['receiveTimeout'],
      );

      expect(notified, isEmpty);
      expect(beats, ['PARTIAL(報價僅 2/5,未達 80% 覆蓋,本輪不可信: receiveTimeout)']);
      expect(code, 1);
    });

    test('剛好 80% → 不算覆蓋不足', () async {
      final code = await round({...all(101)}..remove('1105'));

      expect(beats, ['ok(無觸價,報價 4/5)']);
      expect(code, 0);
    });
  });

  test('🚨 一檔通知時拋例外 → 放回去，其他到價的照樣通知', () async {
    // 通知的先後不固定（同一秒建立的提醒才照順序），所以讓第一個失敗
    final code = await round(
      {...all(101), '1101': 99, '1104': 99},
      notify: (_) async =>
          notified.length == 1 ? throw StateError('osascript') : true,
    );

    expect(notified, hasLength(2));
    final alerts = [await alertOf('1101'), await alertOf('1104')];
    final failed = alerts.singleWhere((a) => notified[0].contains(a.symbol));
    final sent = alerts.singleWhere((a) => notified[1].contains(a.symbol));
    expect(failed.isActive, isTrue);
    expect(failed.triggeredAt, isNull);
    expect(sent.isActive, isFalse);
    expect(beats, ['PARTIAL: 觸價 2 筆,osascript 接受 1 筆(未確認送達)']);
    expect(code, 1);
  });

  test('有到價的沒通知出去 → 日誌寫是哪一檔', () async {
    final lines = <Object?>[];

    await IOOverrides.runZoned(
      () => round({...all(101), '1104': 99}, notify: (_) async => false),
      stderr: () => _CapturedStderr(lines),
    );

    expect(lines, ['[intraday_alert] 沒通知出去: 1104']);
  });

  test('🚨 認領到一半資料庫被鎖住 → 認領到的照樣通知，寫明中斷、結束碼 1', () async {
    db.failClaimFrom = 2;

    final code = await round({...all(101), '1101': 99, '1104': 99});

    expect(notified, hasLength(1));
    expect(
      beats.single,
      'PARTIAL: 觸價 1 筆,osascript 接受 1 筆(未確認送達),其餘到價的認領失敗、下一輪再比',
    );
    expect(code, 1);
  });

  test('🚨 通知出去但狀態寫不進去 → 冠 PARTIAL、結束碼 1', () async {
    db.failConsume = true;

    final code = await round({...all(101), '1101': 99});

    expect(notified, hasLength(1));
    expect(
      beats.single,
      'PARTIAL: 觸價 1 筆,osascript 接受 1 筆(未確認送達),1 筆的結果沒寫進資料庫',
    );
    expect(code, 1);
  });

  test('一檔都沒拿到 → FAIL，寫出原因', () async {
    final code = await round({}, errors: ['connectionError', 'receiveTimeout']);

    expect(beats, ['FAIL(報價全滅: connectionError | receiveTimeout)']);
    expect(code, 1);
  });

  test('🚨 拿到的都沒有日期 → FAIL，不寫成今天尚無報價', () async {
    final code = await round(all(99), undated: true);

    expect(notified, isEmpty);
    expect(beats, ['FAIL(報價全滅: 5 檔報價沒有日期,無法判斷是不是今天的)']);
    expect(code, 1);
  });

  test('🚨 拿到的都是前一個交易日的 → 不通知、不算故障', () async {
    final code = await round(all(99), date: DateTime(2026, 10, 20));

    expect(notified, isEmpty);
    expect((await alertOf('1101')).triggeredAt, isNull);
    expect(beats, ['ok(證交所今天尚無報價,報價 5/5,5 檔的報價不是今天的)']);
    expect(code, 0);
  });

  group('有檔不在主檔', () {
    setUp(() async {
      await db.upsertStocks([
        StockMasterCompanion.insert(
          symbol: '1105',
          name: '測試1105',
          market: 'TWSE',
          isActive: const Value(false),
        ),
      ]);
    });

    test('到價的照樣通知，冠 PARTIAL、結束碼 1', () async {
      final code = await round({
        '1101': 99,
        '1102': 101,
        '1103': 101,
        '1104': 101,
      });

      expect(notified, [contains('1101')]);
      expect(beats, ['PARTIAL: 觸價 1 筆,osascript 接受 1 筆(未確認送達),⚠️ 1 檔不在主檔無法監控']);
      expect(code, 1);
    });

    test('沒有到價 → PARTIAL、結束碼 1', () async {
      final code = await round({...all(101)}..remove('1105'));

      expect(notified, isEmpty);
      expect(beats, ['PARTIAL(無觸價,報價 4/4,⚠️ 1 檔不在主檔無法監控)']);
      expect(code, 1);
    });
  });
}
