// 櫃買指數歷史回補（櫃買中心月查詢，一個月一個請求）
//
// 每日同步的 OpenAPI 只給近月，櫃買指數位階（MA60）要靠這裡補歷史。
// 資料夠的月份不打；失敗由 sync() 吸收，與 backfillDeepHistory 同慣例。
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/market_index_names.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/domain/services/update/market_index_syncer.dart';

class MockAppDatabase extends Mock implements AppDatabase {}

class MockTwseClient extends Mock implements TwseClient {}

class MockTpexClient extends Mock implements TpexClient {}

class _FixedClock implements AppClock {
  _FixedClock(this._now);
  final DateTime _now;
  @override
  DateTime now() => _now;
}

void main() {
  setUpAll(() => registerFallbackValue(DateTime(2020)));

  final now = DateTime(2026, 7, 22, 15, 30);
  // 370 個日曆天前
  final target = DateTime(2025, 7, 17);
  // 新到舊
  final windowMonths = [for (var i = 0; i <= 12; i++) DateTime(2026, 7 - i)];
  late MockAppDatabase mockDb;
  late MockTwseClient mockTwse;
  late MockTpexClient mockTpex;
  late MarketIndexSyncer syncer;

  MarketIndexEntry entry(String name, DateTime date, {double close = 380}) {
    return MarketIndexEntry(
      id: 1,
      date: date,
      name: name,
      close: close,
      change: 0,
      changePercent: 0,
      createdAt: date,
    );
  }

  TwseMarketIndex index(DateTime date) => TwseMarketIndex(
    date: date,
    name: MarketIndexNames.tpexIndex,
    close: 102,
    change: 2,
    changePercent: 2,
  );

  /// [month] 在回補窗內（到昨天為止）的交易日
  List<DateTime> tradingDays(DateTime month) => [
    for (
      var d = DateTime(month.year, month.month);
      d.month == month.month;
      d = DateTime(d.year, d.month, d.day + 1)
    )
      if (!d.isBefore(target) &&
          d.isBefore(DateTime(2026, 7, 22)) &&
          TaiwanCalendar.isTradingDay(d))
        d,
  ];

  setUp(() {
    mockDb = MockAppDatabase();
    mockTwse = MockTwseClient();
    mockTpex = MockTpexClient();
    syncer = MarketIndexSyncer(
      database: mockDb,
      twseClient: mockTwse,
      tpexClient: mockTpex,
      clock: _FixedClock(now),
      requestDelay: Duration.zero,
    );
    when(() => mockDb.upsertMarketIndices(any())).thenAnswer((_) async {});
    when(() => mockTwse.getTotalReturnIndex(any())).thenAnswer(
      (_) async => {DateTime(2026, 7, 20): 50000, DateTime(2026, 7, 21): 50100},
    );
    when(() => mockTpex.getTpexIndexMonth(any())).thenAnswer(
      (inv) async => [index(inv.positionalArguments.single as DateTime)],
    );
  });

  void stubStored(Iterable<DateTime> days) {
    when(
      () => mockDb.getIndexHistoryBatch(
        [MarketIndexNames.tpexIndex],
        days: any(named: 'days'),
        now: any(named: 'now'),
      ),
    ).thenAnswer(
      (_) async => {
        MarketIndexNames.tpexIndex: [
          for (final d in days) entry(MarketIndexNames.tpexIndex, d),
        ],
      },
    );
  }

  List<DateTime> requested() => [
    ...verify(
      () => mockTpex.getTpexIndexMonth(captureAny()),
    ).captured.cast<DateTime>(),
  ];

  group('backfillTpexIndexHistory', () {
    test('每個月都有資料 → 不發請求', () async {
      stubStored(windowMonths.expand(tradingDays));

      expect(await syncer.backfillTpexIndexHistory(), 0);
      verifyNever(() => mockTpex.getTpexIndexMonth(any()));
    });

    test('DB 全空 → 由新到舊一個月一次，寫入官方的收盤與漲跌', () async {
      stubStored(const []);

      expect(await syncer.backfillTpexIndexHistory(), 13);
      expect(requested(), windowMonths);
      final written = verify(
        () => mockDb.upsertMarketIndices(captureAny()),
      ).captured.cast<List<MarketIndexCompanion>>().expand((c) => c).toList();
      expect(written.map((c) => c.date.value), windowMonths);
      expect(written.first.name.value, MarketIndexNames.tpexIndex);
      expect(written.first.close.value, 102);
      expect(written.first.change.value, 2);
    });

    test('只補資料不足的月份：上次中斷的地方與中間的洞', () async {
      stubStored(
        windowMonths
            .where(
              (m) =>
                  m != DateTime(2026, 2) &&
                  m != DateTime(2025, 7) &&
                  m != DateTime(2025, 8),
            )
            .expand(tradingDays),
      );

      await syncer.backfillTpexIndexHistory();

      expect(requested(), [
        DateTime(2026, 2),
        DateTime(2025, 8),
        DateTime(2025, 7),
      ]);
    });

    test('一個月缺 3 天以上才補', () async {
      final march = tradingDays(DateTime(2026, 3));
      expect(march, hasLength(22));
      final others = windowMonths
          .where((m) => m != DateTime(2026, 3))
          .expand(tradingDays);

      stubStored([...others, ...march.take(20)]);
      expect(await syncer.backfillTpexIndexHistory(), 0);
      verifyNever(() => mockTpex.getTpexIndexMonth(any()));

      stubStored([...others, ...march.take(19)]);
      await syncer.backfillTpexIndexHistory();
      expect(requested(), [DateTime(2026, 3)]);
    });

    test('補完再跑一次不發請求（真的資料庫）', () async {
      final db = AppDatabase.forTesting();
      addTearDown(db.close);
      when(() => mockTpex.getTpexIndexMonth(any())).thenAnswer(
        (inv) async => [
          for (final d in tradingDays(
            inv.positionalArguments.single as DateTime,
          ))
            index(d),
        ],
      );
      final real = MarketIndexSyncer(
        database: db,
        twseClient: mockTwse,
        tpexClient: mockTpex,
        clock: _FixedClock(now),
        requestDelay: Duration.zero,
      );

      expect(
        await real.backfillTpexIndexHistory(),
        windowMonths.expand(tradingDays).length,
      );
      expect(requested(), windowMonths);

      expect(await real.backfillTpexIndexHistory(), 0);
      verifyNever(() => mockTpex.getTpexIndexMonth(any()));
    });

    test('每個月之間照 requestDelay 間隔', () async {
      const delay = Duration(milliseconds: 60);
      final requestedAt = <Duration>[];
      final watch = Stopwatch()..start();
      stubStored(windowMonths.skip(2).expand(tradingDays));
      when(() => mockTpex.getTpexIndexMonth(any())).thenAnswer((_) async {
        requestedAt.add(watch.elapsed);
        return const [];
      });

      await MarketIndexSyncer(
        database: mockDb,
        twseClient: mockTwse,
        tpexClient: mockTpex,
        clock: _FixedClock(now),
        requestDelay: delay,
      ).backfillTpexIndexHistory();

      expect(requestedAt, hasLength(2));
      expect(requestedAt[1] - requestedAt[0], greaterThanOrEqualTo(delay));
    });

    test('今天還沒公布，不算缺', () async {
      expect(TaiwanCalendar.isTradingDay(now), isTrue);
      stubStored([
        ...windowMonths.skip(1).expand(tradingDays),
        ...tradingDays(DateTime(2026, 7)).skip(2),
      ]);

      expect(await syncer.backfillTpexIndexHistory(), 0);
      verifyNever(() => mockTpex.getTpexIndexMonth(any()));
    });

    test('一個月的內容不對 → 跳過、其餘照補', () async {
      stubStored(const []);
      when(
        () => mockTpex.getTpexIndexMonth(DateTime(2026, 5)),
      ).thenAnswer((_) async => throw const ApiException('回應不可信', 200));

      expect(await syncer.backfillTpexIndexHistory(), 12);
      expect(requested(), windowMonths);
    });

    test('網址不存在 → 打一次就停，已抓到的留著', () async {
      stubStored(const []);
      when(
        () => mockTpex.getTpexIndexMonth(DateTime(2026, 5)),
      ).thenAnswer((_) async => throw const ApiException('資料來源的網址已失效', 404));

      expect(await syncer.backfillTpexIndexHistory(), 2);
      expect(requested(), windowMonths.take(3));
    });

    test('沒有資料的月份不寫入', () async {
      stubStored(const []);
      when(
        () => mockTpex.getTpexIndexMonth(any()),
      ).thenAnswer((_) async => const []);

      expect(await syncer.backfillTpexIndexHistory(), 0);
      verifyNever(() => mockDb.upsertMarketIndices(any()));
    });

    for (final error in const [
      NetworkException('斷線'),
      RateLimitException('限流'),
    ]) {
      test('${error.runtimeType} → 立刻停並往上拋，已抓到的留著', () async {
        stubStored(const []);
        when(
          () => mockTpex.getTpexIndexMonth(DateTime(2026, 5)),
        ).thenAnswer((_) async => throw error);

        await expectLater(
          syncer.backfillTpexIndexHistory(),
          throwsA(same(error)),
        );
        expect(requested(), windowMonths.take(3));
        verify(() => mockDb.upsertMarketIndices(any())).called(2);
      });
    }

    test('沒有注入櫃買 client → 0、不炸', () async {
      final bare = MarketIndexSyncer(
        database: mockDb,
        twseClient: mockTwse,
        clock: _FixedClock(now),
        requestDelay: Duration.zero,
      );
      expect(await bare.backfillTpexIndexHistory(), 0);
    });
  });

  group('sync() 接線（fail-soft）', () {
    test('櫃買指數非網路的失敗：回補照跑，最後拋出帶原因的錯誤', () async {
      when(() => mockTwse.getMarketIndices()).thenAnswer((_) async => []);
      when(
        () => mockDb.getIndexHistoryBatch(
          any(),
          days: any(named: 'days'),
          now: any(named: 'now'),
        ),
      ).thenAnswer((_) async => {});
      when(
        () => mockTpex.getTpexIndex(),
      ).thenAnswer((_) async => throw const ApiException('資料來源的網址已失效', 404));

      await expectLater(
        syncer.sync(),
        throwsA(
          isA<NetworkException>().having(
            (e) => '$e',
            '訊息',
            allOf(contains('櫃買指數同步失敗'), contains('資料來源的網址已失效')),
          ),
        ),
      );
      verify(() => mockTpex.getTpexIndexMonth(any())).called(13);
    });

    test('櫃買回補丟 RateLimitException → sync 不中止、正常回傳', () async {
      when(() => mockTwse.getMarketIndices()).thenAnswer((_) async => []);
      // 通用 stub：dashboard 檢查給足量深歷史（跳過近期/深度回補）、
      // 櫃買給空（觸發櫃買回補）
      when(
        () => mockDb.getIndexHistoryBatch(
          any(),
          days: any(named: 'days'),
          now: any(named: 'now'),
        ),
      ).thenAnswer((inv) async {
        final names = inv.positionalArguments.first as List<String>;
        return {
          for (final n in names)
            n: n == MarketIndexNames.tpexIndex
                ? <MarketIndexEntry>[]
                : [
                    for (var i = 0; i < 25; i++)
                      entry(n, now.subtract(Duration(days: 385 - i * 15))),
                  ],
        };
      });
      when(() => mockTpex.getTpexIndex()).thenAnswer((_) async => []);
      when(
        () => mockTpex.getTpexIndexMonth(any()),
      ).thenAnswer((_) async => throw const RateLimitException('限流'));

      // 不應丟出例外（fail-soft）；1 筆是回補之前寫入的含息報酬指數
      final synced = await syncer.sync();
      expect(synced, 1);
      verify(() => mockTpex.getTpexIndexMonth(any())).called(1);
    });
  });
}
