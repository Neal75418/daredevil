import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/providers/notification_provider.dart';
import 'package:daredevil/presentation/providers/price_alert_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';

class _Ready extends NotificationNotifier {
  @override
  NotificationState build() =>
      const NotificationState(isInitialized: true, hasPermission: true);
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    EasyLocalization.logger.enableLevels = [];
  });

  PriceAlertEntry createAlert({
    String symbol = '2330',
    String alertType = 'ABOVE',
    double targetValue = 900.0,
  }) {
    return PriceAlertEntry(
      id: 1,
      symbol: symbol,
      alertType: alertType,
      targetValue: targetValue,
      isActive: true,
      createdAt: DateTime(2026, 2, 13),
    );
  }

  group('NotificationState', () {
    test('default values', () {
      const state = NotificationState();
      expect(state.isInitialized, isFalse);
      expect(state.hasPermission, isFalse);
      expect(state.error, isNull);
    });

    test('copyWith updates isInitialized', () {
      const state = NotificationState();
      final updated = state.copyWith(isInitialized: true);
      expect(updated.isInitialized, isTrue);
      expect(updated.hasPermission, isFalse);
      expect(updated.error, isNull);
    });

    test('copyWith updates hasPermission', () {
      const state = NotificationState();
      final updated = state.copyWith(hasPermission: true);
      expect(updated.isInitialized, isFalse);
      expect(updated.hasPermission, isTrue);
    });

    test('copyWith updates error', () {
      const state = NotificationState();
      final updated = state.copyWith(error: 'Permission denied');
      expect(updated.error, 'Permission denied');
    });

    test('copyWith preserves error when not provided', () {
      final state = const NotificationState().copyWith(error: 'Some error');
      // copyWith without error preserves existing error (sentinel pattern)
      final preserved = state.copyWith(isInitialized: true);
      expect(preserved.error, 'Some error');
      expect(preserved.isInitialized, isTrue);
    });

    test('copyWith clears error when explicitly set to null', () {
      final state = const NotificationState().copyWith(error: 'Some error');
      final cleared = state.copyWith(error: null);
      expect(cleared.error, isNull);
    });

    test('copyWith preserves other fields', () {
      final state = const NotificationState().copyWith(
        isInitialized: true,
        hasPermission: true,
      );
      final updated = state.copyWith(error: 'Test error');
      expect(updated.isInitialized, isTrue);
      expect(updated.hasPermission, isTrue);
      expect(updated.error, 'Test error');
    });

    test('multiple copyWith chains', () {
      final state = const NotificationState()
          .copyWith(isInitialized: true)
          .copyWith(hasPermission: true)
          .copyWith(error: 'Network error');
      expect(state.isInitialized, isTrue);
      expect(state.hasPermission, isTrue);
      expect(state.error, 'Network error');
    });
  });

  group('設定頁的通知開關', () {
    /// 被開關擋下的種類。測試環境沒有通知外掛，沒被擋下的會拋例外。
    Future<Set<AlertType>> blocked({
      required bool insider,
      required bool disposalUrgent,
    }) async {
      SharedPreferences.setMockInitialValues({
        'settings_insider_notifications': insider,
        'settings_disposal_urgent_alerts': disposalUrgent,
      });
      final container = ProviderContainer(
        overrides: [notificationProvider.overrideWith(_Ready.new)],
      );
      addTearDown(container.dispose);
      container.read(settingsProvider);
      await pumpEventQueue(); // 設定是建立後才非同步載入
      final notifier = container.read(notificationProvider.notifier);

      final result = <AlertType>{};
      for (final type in AlertType.values) {
        try {
          final sent = await notifier.showPriceAlertNotification(
            createAlert(alertType: type.value),
          );
          if (!sent) result.add(type);
        } catch (_) {
          // 走到外掛才會拋＝沒有被開關擋下
        }
      }
      return result;
    }

    test('🚨 關掉哪個就擋下哪幾種，其他的不被開關擋下', () async {
      expect(await blocked(insider: true, disposalUrgent: true), isEmpty);
      expect(await blocked(insider: false, disposalUrgent: true), {
        AlertType.insiderSelling,
        AlertType.insiderBuying,
        AlertType.highPledgeRatio,
      });
      expect(await blocked(insider: true, disposalUrgent: false), {
        AlertType.tradingWarning,
        AlertType.tradingDisposal,
      });
    });
  });

  group('NotificationNotifier.getAlertTitle', () {
    for (final alertType in AlertType.values) {
      test('returns non-empty title for ${alertType.name}', () {
        final title = NotificationNotifier.getAlertTitle('2330', alertType);
        expect(title, isNotEmpty);
      });
    }
  });

  group('NotificationNotifier.getAlertBody', () {
    for (final alertType in AlertType.values) {
      test('returns non-empty body for ${alertType.name}', () {
        final alert = createAlert(alertType: alertType.value);
        final body = NotificationNotifier.getAlertBody(alert, alertType, null);
        expect(body, isNotEmpty);
      });
    }

    test('appends current price suffix when provided', () {
      final alert = createAlert();
      final bodyWithPrice = NotificationNotifier.getAlertBody(
        alert,
        AlertType.above,
        950.0,
      );
      final bodyWithout = NotificationNotifier.getAlertBody(
        alert,
        AlertType.above,
        null,
      );
      // With currentPrice, body should be longer (has price suffix)
      expect(bodyWithPrice.length, greaterThan(bodyWithout.length));
    });

    test('no price suffix when currentPrice is null', () {
      final alert = createAlert();
      final body = NotificationNotifier.getAlertBody(
        alert,
        AlertType.above,
        null,
      );
      expect(body, isNotEmpty);
    });
  });
}
