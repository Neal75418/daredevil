import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/constants/rule_params_alert.dart';
import 'package:daredevil/core/utils/taiwan_time.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/models/twse/intraday_quote.dart';
import 'package:daredevil/data/remote/intraday_quote_client.dart';
import 'package:daredevil/domain/services/update_service.dart';
import 'package:daredevil/presentation/providers/intraday_monitor_provider.dart';
import 'package:daredevil/presentation/providers/market_overview_provider.dart';
import 'package:daredevil/presentation/providers/notification_provider.dart';
import 'package:daredevil/presentation/providers/price_alert_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/today_provider.dart';

class _MockClient extends Mock implements IntradayQuoteClient {}

class _MockUpdateService extends Mock implements UpdateService {}

class _FlakyDb extends AppDatabase {
  _FlakyDb() : super.forTesting();

  /// 第幾次認領開始失敗（從 1 算）
  int failClaimFrom = 99;
  var _claims = 0;

  @override
  Future<bool> claimAlertTrigger(int id, {DateTime? now}) =>
      ++_claims >= failClaimFrom
      ? Future.error(StateError('database is locked'))
      : super.claimAlertTrigger(id, now: now);
}

/// 1101 通知得出去、1102 拋例外、1103 沒送出（設定關掉）
class _FakeNotifications extends NotificationNotifier {
  final attempts = <(String, double?)>[];
  final updateComplete = <int>[];

  @override
  NotificationState build() =>
      const NotificationState(isInitialized: true, hasPermission: true);

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> showPriceAlertNotification(
    PriceAlertEntry alert, {
    double? currentPrice,
  }) async {
    attempts.add((alert.symbol, currentPrice));
    if (alert.symbol == '1102') throw StateError('plugin');
    return alert.symbol == '1101';
  }

  @override
  Future<void> showUpdateCompleteNotification({
    required int alertsTriggered,
  }) async => updateComplete.add(alertsTriggered);
}

class _Today extends TodayNotifier {
  @override
  Future<void> loadData() async {}
}

class _MarketOverview extends MarketOverviewNotifier {
  @override
  MarketOverviewState build() => const MarketOverviewState();

  @override
  Future<void> loadData() async {}
}

/// App 的兩條比價路徑（盤中輪詢、每日更新之後）比到的提醒都要結案：
/// 通知得出去的用掉，其餘的放回去，一筆失敗不擋後面的。
void main() {
  setUpAll(() => registerFallbackValue(<String, String>{}));

  const symbols = ['1101', '1102', '1103'];
  const prices = {'1101': 91.0, '1102': 92.0, '1103': 93.0};
  final now = DateTime(2026, 10, 21, 10, 5);

  late _FlakyDb db;
  late _FakeNotifications notifications;
  late _MockClient client;
  late _MockUpdateService updateService;
  late ProviderContainer container;

  setUp(() async {
    db = _FlakyDb();
    notifications = _FakeNotifications();
    client = _MockClient();
    updateService = _MockUpdateService();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        updateServiceProvider.overrideWithValue(updateService),
        notificationProvider.overrideWith(() => notifications),
        intradayMonitorClientProvider.overrideWithValue(client),
        todayProvider.overrideWith(_Today.new),
        marketOverviewProvider.overrideWith(_MarketOverview.new),
      ],
    );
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

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> expectSettled() async {
    expect(
      notifications.attempts,
      unorderedEquals(prices.entries.map((e) => (e.key, e.value))),
    );
    final stored = {for (final a in await db.getAllAlerts()) a.symbol: a};
    expect(stored['1101']!.isActive, isFalse);
    expect(stored['1101']!.triggeredAt, isNotNull);
    for (final s in ['1102', '1103']) {
      expect(stored[s]!.isActive, isTrue, reason: s);
      expect(stored[s]!.triggeredAt, isNull, reason: s);
    }
  }

  Future<void> pollOnce() async {
    TaiwanTime.debugNowOverride = () => now;
    addTearDown(() => TaiwanTime.debugNowOverride = null);
    when(() => client.fetchQuotes(any())).thenAnswer(
      (_) async => (
        quotes: {
          for (final MapEntry(:key, :value) in prices.entries)
            key: IntradayQuote(
              symbol: key,
              name: '測試$key',
              price: value,
              previousClose: 105,
              priceSource: QuotePriceSource.trade,
              hasBid: true,
              hasAsk: true,
              date: now,
            ),
        },
        errors: <String>[],
      ),
    );

    container.read(intradayMonitorProvider.notifier)
      ..start()
      ..stop();
    // 重載清單是這一輪的最後一步
    for (
      var i = 0;
      i < 50 && container.read(priceAlertProvider).alerts.isEmpty;
      i++
    ) {
      await pumpEventQueue();
    }
  }

  test('盤中輪詢：每一筆都試過，沒通知出去的放回去', () async {
    await pollOnce();

    await expectSettled();
    expect(container.read(intradayMonitorProvider), now, reason: '下一輪照間隔');
    expect(
      container
          .read(priceAlertProvider)
          .alerts
          .where((a) => a.isActive)
          .map((a) => a.symbol),
      unorderedEquals(['1102', '1103']),
    );
  });

  test('🚨 盤中輪詢認領到一半資料庫被鎖住 → 認領到的照樣通知，下一分鐘就重試', () async {
    db.failClaimFrom = 2;

    await pollOnce();

    expect(notifications.attempts, hasLength(1));
    expect(
      container.read(intradayMonitorProvider),
      isNull,
      reason: '記成檢查過的話，其餘到價的要等下一個間隔',
    );
  });

  test('每日更新之後：每一筆都試過，更新完成的通知只算通知出去的', () async {
    when(
      () => updateService.runDailyUpdate(
        force: any(named: 'force'),
        onProgress: any(named: 'onProgress'),
      ),
    ).thenAnswer(
      (_) async => UpdateResult(date: now)
        ..success = true
        ..currentPrices = prices,
    );

    await container.read(todayProvider.notifier).runUpdate();
    await pumpEventQueue();

    await expectSettled();
    expect(notifications.updateComplete, [1]);
  });
}
