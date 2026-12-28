import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/market_index_names.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/domain/services/update/market_index_syncer.dart';
import 'package:daredevil/presentation/widgets/api_rate_limit_dialog.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockAppDatabase extends Mock implements AppDatabase {}

class MockTwseClient extends Mock implements TwseClient {}

class _FixedClock implements AppClock {
  _FixedClock(this._now);
  final DateTime _now;
  @override
  DateTime now() => _now;
}

/// 可變的假指數資料表，供跨輪次（run）測試模擬真實 DB 累積狀態
/// （mocktail 的 mock 本身不持久化，需手動接線 upsert/query 才能驗證
/// 「第二輪不重打第一輪已寫入的日期」這類跨呼叫行為）。
class _FakeIndexStore {
  final List<MarketIndexEntry> rows = [];

  void upsert(List<MarketIndexCompanion> companions) {
    for (final c in companions) {
      final date = c.date.value;
      final name = c.name.value;
      rows.removeWhere((r) => r.date == date && r.name == name);
      rows.add(
        MarketIndexEntry(
          id: rows.length + 1,
          date: date,
          name: name,
          close: c.close.value,
          change: c.change.value,
          changePercent: c.changePercent.value,
          createdAt: date,
        ),
      );
    }
  }

  List<MarketIndexEntry> historyFor(String name) {
    final filtered = rows.where((r) => r.name == name).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    return filtered;
  }
}

void main() {
  late MockAppDatabase mockDb;
  late MockTwseClient mockTwse;
  late MarketIndexSyncer syncer;

  // 固定「現在」=2026-06-15（週一），使 2026-12-18 髒資料偏移 ~186 天必被拒
  final fixedNow = DateTime(2026, 6, 15);

  MarketIndexEntry entryAt(
    DateTime date, {
    String name = MarketIndexNames.taiex,
  }) {
    return MarketIndexEntry(
      id: 1,
      date: date,
      name: name,
      close: 22000.0,
      change: 0.0,
      changePercent: 0.0,
      createdAt: fixedNow,
    );
  }

  /// 智慧型 getIndexHistoryBatch stub：依 `days` 參數區分呼叫來源。
  ///
  /// - `days` 達深度回補目標門檻（[ApiConfig.indexBackfillTargetCalendarDays]）
  ///   → 視為 [MarketIndexSyncer.backfillDeepHistory] 的查詢，回傳
  ///   [deepHistory]（預設空，即「尚無既有資料」）。
  /// - 其餘（`_backfillIfNeeded` / `backfill` 的近期查詢）→ 固定回傳 30 筆
  ///   fixedNow 資料，確保近期回補門檻永遠滿足、不干擾深度回補測試。
  void stubHistoryBatch({List<MarketIndexEntry> deepHistory = const []}) {
    when(
      () => mockDb.getIndexHistoryBatch(
        any(),
        days: any(named: 'days'),
        now: any(named: 'now'),
      ),
    ).thenAnswer((invocation) async {
      final days = invocation.namedArguments[#days] as int;
      if (days >= ApiConfig.indexBackfillTargetCalendarDays) {
        return {MarketIndexNames.taiex: deepHistory};
      }
      return {MarketIndexNames.taiex: List.filled(30, entryAt(fixedNow))};
    });
  }

  setUpAll(() {
    registerFallbackValue(<MarketIndexCompanion>[]);
    registerFallbackValue(<String>[]);
    registerFallbackValue(DateTime(2020));
  });

  setUp(() {
    mockDb = MockAppDatabase();
    mockTwse = MockTwseClient();
    syncer = MarketIndexSyncer(
      database: mockDb,
      twseClient: mockTwse,
      clock: _FixedClock(fixedNow),
      requestDelay: Duration.zero, // 測試不需節流等待
    );

    // 寫入捕捉
    when(() => mockDb.upsertMarketIndices(any())).thenAnswer((_) async {});
    // 預設給兩天：最舊那天不寫，所以每次 sync 固定多寫一筆含息報酬指數
    when(() => mockTwse.getTotalReturnIndex(any())).thenAnswer(
      (_) async => {DateTime(2026, 6, 11): 50000, DateTime(2026, 6, 12): 50100},
    );

    // 預設：近期回補門檻永遠滿足（30 筆）、深度回補視為尚無資料（略過）。
    // 個別測試視需要覆寫 stubHistoryBatch(deepHistory: ...)。
    stubHistoryBatch();
  });

  group('sync (既有行為)', () {
    test('skips implausible future-dated index row at write time', () async {
      // API 回傳一筆正常 + 一筆髒未來日期（固定 12-18 模式）
      when(() => mockTwse.getMarketIndices()).thenAnswer(
        (_) async => [
          TwseMarketIndex(
            date: fixedNow, // 正常：等於請求日期
            name: '發行量加權股價指數',
            close: 22000.0,
            change: 10.0,
            changePercent: 0.05,
          ),
          TwseMarketIndex(
            date: DateTime(2026, 12, 18), // 髒資料：偏移過大
            name: '電子工業類指數',
            close: 99999.0,
            change: 0.0,
            changePercent: 0.0,
          ),
        ],
      );

      await syncer.sync();

      // 捕捉實際寫入的 companions
      final captured = verify(
        () => mockDb.upsertMarketIndices(captureAny()),
      ).captured;

      // 攤平所有 upsert 呼叫的 companion
      final allCompanions = captured
          .expand((c) => c as List<MarketIndexCompanion>)
          .where((c) => c.name.value != MarketIndexNames.totalReturnIndex)
          .toList();

      // 只有正常那筆被寫入，髒未來日期被跳過
      expect(allCompanions.length, 1);
      expect(allCompanions.first.name, const Value('發行量加權股價指數'));
      expect(allCompanions.first.date, Value(fixedNow));
    });

    test('keeps all rows when dates are plausible', () async {
      when(() => mockTwse.getMarketIndices()).thenAnswer(
        (_) async => [
          TwseMarketIndex(
            date: fixedNow,
            name: '發行量加權股價指數',
            close: 22000.0,
            change: 10.0,
            changePercent: 0.05,
          ),
          TwseMarketIndex(
            date: fixedNow,
            name: '電子工業類指數',
            close: 800.0,
            change: 5.0,
            changePercent: 0.6,
          ),
        ],
      );

      await syncer.sync();

      final captured = verify(
        () => mockDb.upsertMarketIndices(captureAny()),
      ).captured;
      final allCompanions = captured
          .expand((c) => c as List<MarketIndexCompanion>)
          .where((c) => c.name.value != MarketIndexNames.totalReturnIndex)
          .toList();

      expect(allCompanions.length, 2);
    });
  });

  group('sync 的含息報酬指數', () {
    setUp(() {
      when(() => mockTwse.getMarketIndices()).thenAnswer((_) async => []);
    });

    Future<List<DateTime>> requestedMonths(DateTime now) async {
      await MarketIndexSyncer(
        database: mockDb,
        twseClient: mockTwse,
        clock: _FixedClock(now),
        requestDelay: Duration.zero,
      ).sync();
      return verify(
        () => mockTwse.getTotalReturnIndex(captureAny()),
      ).captured.cast<DateTime>();
    }

    test('抓往前 40 天涵蓋到的每個月，由舊到新', () async {
      // 往前 40 天＝5/6
      expect(await requestedMonths(DateTime(2026, 6, 15, 15, 30)), [
        DateTime(2026, 5),
        DateTime(2026, 6),
      ]);
    });

    test('月初往前 40 天跨三個月，也跨年', () async {
      // 往前 40 天＝2026/11/25
      expect(await requestedMonths(DateTime(2027, 1, 4, 15, 30)), [
        DateTime(2026, 11),
        DateTime(2026, 12),
        DateTime(2027),
      ]);
    });

    test('每個月之間照 requestDelay 間隔', () async {
      const delay = Duration(milliseconds: 60);
      final requestedAt = <Duration>[];
      final watch = Stopwatch()..start();
      when(() => mockTwse.getTotalReturnIndex(any())).thenAnswer((_) async {
        requestedAt.add(watch.elapsed);
        return {DateTime(2026, 6, 11): 50000, DateTime(2026, 6, 12): 50100};
      });

      await MarketIndexSyncer(
        database: mockDb,
        twseClient: mockTwse,
        clock: _FixedClock(fixedNow),
        requestDelay: delay,
      ).sync();

      expect(requestedAt, hasLength(2));
      expect(requestedAt[1] - requestedAt[0], greaterThanOrEqualTo(delay));
    });

    test('漲跌跨月接著算（不看回應的順序）；最舊一天沒有前一天可比、不寫', () async {
      when(() => mockTwse.getTotalReturnIndex(DateTime(2026, 5))).thenAnswer(
        (_) async => {
          DateTime(2026, 5, 29): 50500.0,
          DateTime(2026, 5, 28): 50000.0,
        },
      );
      when(
        () => mockTwse.getTotalReturnIndex(DateTime(2026, 6)),
      ).thenAnswer((_) async => {DateTime(2026, 6): 50000.0});

      expect(await syncer.sync(), 2);

      final written =
          verify(() => mockDb.upsertMarketIndices(captureAny())).captured.single
              as List<MarketIndexCompanion>;
      expect(written.map((c) => c.name.value).toSet(), {
        MarketIndexNames.totalReturnIndex,
      });
      expect(written.map((c) => (c.date.value, c.close.value)), [
        (DateTime(2026, 5, 29), 50500.0),
        (DateTime(2026, 6), 50000.0),
      ]);
      expect(written[0].change.value, closeTo(500, 1e-9));
      expect(written[0].changePercent.value, closeTo(1, 1e-9));
      expect(written[1].change.value, closeTo(-500, 1e-9));
      expect(written[1].changePercent.value, closeTo(-500 / 50500 * 100, 1e-9));
    });

    test('當月還沒有資料：照寫前面的月份', () async {
      when(() => mockTwse.getTotalReturnIndex(DateTime(2026, 5))).thenAnswer(
        (_) async => {
          DateTime(2026, 5, 28): 50000.0,
          DateTime(2026, 5, 29): 50500.0,
        },
      );
      when(
        () => mockTwse.getTotalReturnIndex(DateTime(2026, 6)),
      ).thenAnswer((_) async => {});

      expect(await syncer.sync(), 1);
    });

    final failsNamingTheIndex = throwsA(
      isA<NetworkException>().having(
        (e) => '$e',
        '訊息',
        allOf(
          contains('含息報酬指數'),
          // 設定頁用訊息文字判斷是不是限流
          predicate<String>((m) => !isRateLimitError(m), '不像限流'),
        ),
      ),
    );

    test('一筆都沒有：算失敗，不寫', () async {
      when(
        () => mockTwse.getTotalReturnIndex(any()),
      ).thenAnswer((_) async => {});

      await expectLater(syncer.sync(), failsNamingTheIndex);
      verifyNever(() => mockDb.upsertMarketIndices(any()));
    });

    test('抓不到：一律當網路錯誤往上拋，不讓呼叫端當成限流中止整輪', () async {
      for (final error in const [
        RateLimitException('API 回傳 HTML 而非 JSON，疑似限流'),
        NetworkException('down'),
        ApiException('server error', 500),
      ]) {
        when(() => mockTwse.getTotalReturnIndex(any())).thenThrow(error);
        await expectLater(syncer.sync(), failsNamingTheIndex);
      }
    });

    test('加權指數非網路的失敗：其餘照跑，最後拋出帶原因的錯誤', () async {
      when(
        () => mockTwse.getMarketIndices(),
      ).thenAnswer((_) async => throw const ApiException('資料來源的網址已失效', 404));
      await expectLater(
        syncer.sync(),
        throwsA(
          isA<NetworkException>().having(
            (e) => '$e',
            '訊息',
            allOf(contains('加權指數同步失敗'), contains('資料來源的網址已失效')),
          ),
        ),
      );
      verify(() => mockDb.upsertMarketIndices(any())).called(1);

      // 含息報酬指數也失敗：兩個都列；它的原因可能是限流，不放進訊息
      when(
        () => mockTwse.getTotalReturnIndex(any()),
      ).thenAnswer((_) async => throw const RateLimitException('疑似限流'));
      await expectLater(
        syncer.sync(),
        throwsA(
          isA<NetworkException>().having(
            (e) => '$e',
            '訊息',
            allOf(
              contains('加權指數、含息報酬指數同步失敗'),
              contains('資料來源的網址已失效'),
              predicate<String>((m) => !isRateLimitError(m), '不像限流'),
            ),
          ),
        ),
      );
    });

    test('程式錯誤原樣往上拋', () async {
      const error = FormatException('bad');
      when(() => mockTwse.getTotalReturnIndex(any())).thenThrow(error);

      await expectLater(syncer.sync(), throwsA(same(error)));
    });

    test('在歷史回補之前抓（回補容易撞到限流），失敗也照樣回補', () async {
      stubHistoryBatch(deepHistory: [entryAt(DateTime(2026, 6, 10))]);
      final calls = <String>[];
      when(() => mockTwse.getMarketIndices()).thenAnswer((_) async {
        calls.add('當日指數');
        return [];
      });
      when(
        () => mockTwse.getMarketIndices(
          date: any(named: 'date', that: isNotNull),
        ),
      ).thenAnswer((_) async {
        calls.add('歷史回補');
        return [];
      });
      when(() => mockTwse.getTotalReturnIndex(any())).thenAnswer((_) async {
        calls.add('含息報酬指數');
        throw const RateLimitException('limit');
      });

      await expectLater(syncer.sync(), throwsA(isA<NetworkException>()));

      // 每一種第一次出現的順序
      expect(calls.toSet().toList(), ['當日指數', '含息報酬指數', '歷史回補']);
    });
  });

  group('backfillDeepHistory（指數深度回補）', () {
    test('尚無既有資料時略過、不呼叫 API', () async {
      stubHistoryBatch(); // 預設空

      final inserted = await syncer.backfillDeepHistory();

      expect(inserted, 0);
      verifyNever(() => mockTwse.getMarketIndices(date: any(named: 'date')));
    });

    test('已達目標深度時略過、不呼叫 API', () async {
      final alreadyDeepEnough = fixedNow.subtract(
        const Duration(days: ApiConfig.indexBackfillTargetCalendarDays),
      );
      stubHistoryBatch(deepHistory: [entryAt(alreadyDeepEnough)]);

      final inserted = await syncer.backfillDeepHistory();

      expect(inserted, 0);
      verifyNever(() => mockTwse.getMarketIndices(date: any(named: 'date')));
    });

    test('從既有最早一筆資料的前一天開始往回走', () async {
      final earliestExisting = DateTime(2026, 6, 10); // 週三，交易日
      stubHistoryBatch(deepHistory: [entryAt(earliestExisting)]);
      when(
        () => mockTwse.getMarketIndices(date: captureAny(named: 'date')),
      ).thenAnswer((_) async => <TwseMarketIndex>[]);

      await syncer.backfillDeepHistory();

      final captured = verify(
        () => mockTwse.getMarketIndices(date: captureAny(named: 'date')),
      ).captured.cast<DateTime>();

      expect(captured, isNotEmpty);
      // earliest 前一天（2026-06-09，週二）為第一個被請求的日期
      expect(captured.first, DateTime(2026, 6, 9));
      // 從未請求 earliest 當天本身或更晚的日期
      expect(captured.any((d) => !d.isBefore(earliestExisting)), isFalse);
    });

    test('單次呼叫數不超過每輪上限（即使缺口遠超過一年）', () async {
      final earliestExisting = DateTime(2026, 6, 10);
      stubHistoryBatch(deepHistory: [entryAt(earliestExisting)]);
      when(
        () => mockTwse.getMarketIndices(date: captureAny(named: 'date')),
      ).thenAnswer((_) async => <TwseMarketIndex>[]);

      await syncer.backfillDeepHistory();

      final captured = verify(
        () => mockTwse.getMarketIndices(date: captureAny(named: 'date')),
      ).captured;

      expect(captured.length, ApiConfig.indexBackfillMaxDaysPerRun);
    });

    test('跳過已知休市日、不呼叫 API（2026 元旦）', () async {
      final earliestExisting = DateTime(2026, 1, 5); // 週一
      stubHistoryBatch(deepHistory: [entryAt(earliestExisting)]);
      when(
        () => mockTwse.getMarketIndices(date: captureAny(named: 'date')),
      ).thenAnswer((_) async => <TwseMarketIndex>[]);

      await syncer.backfillDeepHistory();

      final captured = verify(
        () => mockTwse.getMarketIndices(date: captureAny(named: 'date')),
      ).captured.cast<DateTime>();

      // 元旦（休市日）從未被請求
      expect(captured.contains(DateTime(2026, 1, 1)), isFalse);
      // 前後相鄰的交易日則有被請求（正對照組，證明並非整批被誤擋）
      expect(captured.contains(DateTime(2026, 1, 2)), isTrue);
      expect(captured.contains(DateTime(2025, 12, 31)), isTrue);
    });

    test('第二輪不重打第一輪已寫入的日期、且持續往更早推進', () async {
      final store = _FakeIndexStore()
        ..upsert([
          MarketIndexCompanion.insert(
            date: DateTime(2026, 6, 10),
            name: MarketIndexNames.taiex,
            close: 22000,
            change: 0,
            changePercent: 0,
          ),
        ]);

      when(
        () => mockDb.getIndexHistoryBatch(
          any(),
          days: any(named: 'days'),
          now: any(named: 'now'),
        ),
      ).thenAnswer((invocation) async {
        final days = invocation.namedArguments[#days] as int;
        if (days >= ApiConfig.indexBackfillTargetCalendarDays) {
          return {
            MarketIndexNames.taiex: store.historyFor(MarketIndexNames.taiex),
          };
        }
        return {MarketIndexNames.taiex: List.filled(30, entryAt(fixedNow))};
      });

      when(() => mockDb.upsertMarketIndices(any())).thenAnswer((
        invocation,
      ) async {
        store.upsert(
          invocation.positionalArguments[0] as List<MarketIndexCompanion>,
        );
      });

      when(
        () => mockTwse.getMarketIndices(date: any(named: 'date')),
      ).thenAnswer((invocation) async {
        final date = invocation.namedArguments[#date] as DateTime;
        return [
          TwseMarketIndex(
            date: date,
            name: MarketIndexNames.taiex,
            close: 21000,
            change: 1,
            changePercent: 0.01,
          ),
        ];
      });

      final firstRunInserted = await syncer.backfillDeepHistory();
      expect(firstRunInserted, greaterThan(0));

      final datesAfterFirstRun = store
          .historyFor(MarketIndexNames.taiex)
          .map((e) => e.date)
          .toSet();
      final earliestAfterFirstRun = datesAfterFirstRun.reduce(
        (a, b) => a.isBefore(b) ? a : b,
      );
      // 第一輪應已往更早推進（超越原本的 2026-06-10）
      expect(earliestAfterFirstRun.isBefore(DateTime(2026, 6, 10)), isTrue);

      clearInteractions(mockTwse);

      final secondRunInserted = await syncer.backfillDeepHistory();
      expect(secondRunInserted, greaterThan(0));

      final capturedSecondRun = verify(
        () => mockTwse.getMarketIndices(date: captureAny(named: 'date')),
      ).captured.cast<DateTime>();

      // 第二輪請求的日期全部早於第一輪寫入後的最早日期（不重打）
      expect(
        capturedSecondRun.every((d) => d.isBefore(earliestAfterFirstRun)),
        isTrue,
      );
      expect(
        capturedSecondRun.toSet().intersection(datesAfterFirstRun),
        isEmpty,
      );
    });

    test('重跑（相同既有資料、未真正持久化）不出錯且結果一致', () async {
      final earliestExisting = DateTime(2026, 6, 10);
      stubHistoryBatch(deepHistory: [entryAt(earliestExisting)]);
      when(
        () => mockTwse.getMarketIndices(date: any(named: 'date')),
      ).thenAnswer((invocation) async {
        final date = invocation.namedArguments[#date] as DateTime;
        return [
          TwseMarketIndex(
            date: date,
            name: MarketIndexNames.taiex,
            close: 21000,
            change: 1,
            changePercent: 0.01,
          ),
        ];
      });

      final firstResult = await syncer.backfillDeepHistory();
      final secondResult = await syncer.backfillDeepHistory();

      expect(secondResult, firstResult);
      expect(firstResult, greaterThan(0));
    });

    test('RateLimitException 中途觸發時提前中止，已完成呼叫的資料仍正確寫入'
        '（2026-07-16 活體驗證重現：60 天排隊、真撞 TWSE 限流於第 50 次）', () async {
      final earliestExisting = DateTime(2026, 6, 10);
      stubHistoryBatch(deepHistory: [entryAt(earliestExisting)]);

      var callCount = 0;
      const succeedBeforeLimit = 5;
      when(
        () => mockTwse.getMarketIndices(date: any(named: 'date')),
      ).thenAnswer((invocation) async {
        callCount++;
        if (callCount > succeedBeforeLimit) {
          throw const RateLimitException();
        }
        final date = invocation.namedArguments[#date] as DateTime;
        return [
          TwseMarketIndex(
            date: date,
            name: MarketIndexNames.taiex,
            close: 21000,
            change: 1,
            changePercent: 0.01,
          ),
        ];
      });

      await expectLater(
        syncer.backfillDeepHistory(),
        throwsA(isA<RateLimitException>()),
      );

      verify(
        () => mockDb.upsertMarketIndices(any()),
      ).called(succeedBeforeLimit);
      expect(callCount, succeedBeforeLimit + 1); // 含觸發限流的那次呼叫
    });

    test('每日更新（sync）裡被限流：不中斷、不算失敗，下一輪接著補', () async {
      stubHistoryBatch(deepHistory: [entryAt(DateTime(2026, 6, 10))]);
      when(() => mockTwse.getMarketIndices()).thenAnswer((_) async => []);
      when(() => mockTwse.getTotalReturnIndex(any())).thenAnswer(
        (_) async => {
          DateTime(2026, 6, 11): 50000,
          DateTime(2026, 6, 12): 50100,
        },
      );
      var limited = 0;
      when(
        () => mockTwse.getMarketIndices(
          date: any(named: 'date', that: isNotNull),
        ),
      ).thenAnswer((_) async {
        limited++;
        throw const RateLimitException();
      });

      // 含息報酬指數的那一筆照寫
      expect(await syncer.sync(), 1);
      expect(limited, 1);
    });

    test('不照每輪上限、逐天回報，喊停就不再打', () async {
      stubHistoryBatch(deepHistory: [entryAt(fixedNow)]);
      when(
        () => mockTwse.getMarketIndices(date: any(named: 'date')),
      ).thenAnswer((_) async => <TwseMarketIndex>[]);
      final total = (await syncer.deepHistoryCoverage()).missing;
      expect(total, greaterThan(ApiConfig.indexBackfillMaxDaysPerRun));

      final reported = <(int, int)>[];
      await syncer.backfillDeepHistory(
        maxDays: total,
        onProgress: (done, total) => reported.add((done, total)),
      );
      expect(reported, [for (var i = 1; i <= total; i++) (i, total)]);
      verify(
        () => mockTwse.getMarketIndices(date: any(named: 'date')),
      ).called(total);

      reported.clear();
      await syncer.backfillDeepHistory(
        shouldStop: () => reported.length == 3,
        onProgress: (done, total) => reported.add((done, total)),
      );
      verify(
        () => mockTwse.getMarketIndices(date: any(named: 'date')),
      ).called(3);
    });

    test('還缺幾天：最早一筆之前、目標窗之內的交易日', () async {
      stubHistoryBatch();
      final empty = await syncer.deepHistoryCoverage();
      expect(empty.missing, empty.total);
      expect(empty.total, greaterThan(200));

      // 6/10（三）～6/12（五）三個交易日不用再補
      stubHistoryBatch(deepHistory: [entryAt(DateTime(2026, 6, 10))]);
      final partial = await syncer.deepHistoryCoverage();
      expect(partial, (missing: empty.total - 3, total: empty.total));

      stubHistoryBatch(
        deepHistory: [
          entryAt(
            fixedNow.subtract(
              const Duration(days: ApiConfig.indexBackfillTargetCalendarDays),
            ),
          ),
        ],
      );
      expect((await syncer.deepHistoryCoverage()).missing, 0);
    });

    for (final (error, calls) in const [
      (ApiException('資料來源的網址已失效', 404), 1),
      (ApiException('單日故障', 500), ApiConfig.indexBackfillMaxDaysPerRun),
    ]) {
      test('$error：打 $calls 次', () async {
        stubHistoryBatch(deepHistory: [entryAt(fixedNow)]);
        var count = 0;
        when(
          () => mockTwse.getMarketIndices(date: any(named: 'date')),
        ).thenAnswer((_) async {
          count++;
          throw error;
        });

        expect(await syncer.backfillDeepHistory(), 0);
        expect(count, calls);
      });
    }

    test('失敗的日子一樣隔 requestDelay 才打下一天', () async {
      // 逐次比間隔：只比總耗時的話，機器忙的時候沒有間隔也會超過
      const delay = Duration(milliseconds: 5);
      final requestedAt = <Duration>[];
      final watch = Stopwatch()..start();
      stubHistoryBatch(deepHistory: [entryAt(fixedNow)]);
      when(
        () => mockTwse.getMarketIndices(date: any(named: 'date')),
      ).thenAnswer((_) async {
        requestedAt.add(watch.elapsed);
        throw const ApiException('單日故障', 500);
      });

      await MarketIndexSyncer(
        database: mockDb,
        twseClient: mockTwse,
        clock: _FixedClock(fixedNow),
        requestDelay: delay,
      ).backfillDeepHistory();

      expect(requestedAt, hasLength(ApiConfig.indexBackfillMaxDaysPerRun));
      final gaps = [
        for (final (i, at) in requestedAt.skip(1).indexed) at - requestedAt[i],
      ];
      expect(gaps, everyElement(greaterThanOrEqualTo(delay * 0.8)));
    });

    test('fail-soft：TWSE client 拋例外時不影響 sync() 當日同步結果', () async {
      final earliestExisting = DateTime(2026, 6, 10);
      stubHistoryBatch(deepHistory: [entryAt(earliestExisting)]);

      // 當日主同步：正常寫入 1 筆
      when(() => mockTwse.getMarketIndices()).thenAnswer(
        (_) async => [
          TwseMarketIndex(
            date: fixedNow,
            name: MarketIndexNames.taiex,
            close: 22000.0,
            change: 10.0,
            changePercent: 0.05,
          ),
        ],
      );

      // 深度回補用到的逐日查詢一律拋 NetworkException
      // （專案慣例中 NetworkException 通常必須 rethrow，此處驗證深度回補
      // 刻意 fail-soft、不遵循該慣例，因其屬於背景 best-effort 步驟）
      //
      // `that: isNotNull` 是必要條件，而非防禦性寫法：`any(named: 'date')`
      // 預設也匹配 null，會連帶攔截上面 getMarketIndices()（隱式
      // date: null）的當日主同步 stub，讓兩個 when() 互相打架。
      when(
        () => mockTwse.getMarketIndices(
          date: any(named: 'date', that: isNotNull),
        ),
      ).thenThrow(const NetworkException('boom'));

      final synced = await syncer.sync();

      // 當日同步不受影響：加權 1 筆＋含息報酬指數 1 筆、sync() 未拋出例外
      expect(synced, 2);
    });
  });
}
