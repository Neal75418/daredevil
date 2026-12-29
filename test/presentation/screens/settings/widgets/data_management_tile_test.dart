import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/domain/services/update_service.dart';
import 'package:daredevil/presentation/providers/today_provider.dart';
import 'package:daredevil/presentation/screens/settings/widgets/data_management_tile.dart';

import '../../../../helpers/provider_test_helpers.dart';
import '../../../../helpers/widget_test_helpers.dart';

class _Today extends TodayNotifier {
  _Today(this._update);

  final UpdateResult Function() _update;

  @override
  TodayState build() => const TodayState();

  @override
  Future<UpdateResult> runUpdate({bool force = false}) async => _update();
}

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  const dialogTitle = 'API 流量限制';

  Future<void> forceSync(
    WidgetTester tester,
    UpdateResult Function() update,
  ) async {
    await tester.pumpWidget(
      buildProviderTestApp(
        const Scaffold(body: DataManagementTile()),
        overrides: [todayProvider.overrideWith(() => _Today(update))],
        zhTranslations: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
  }

  UpdateResult partial(void Function(UpdateResult) record) {
    final result = UpdateResult(date: DateTime(2026, 9, 18))..success = true;
    record(result);
    return result;
  }

  testWidgets('更新途中被限流 → 跳出說明', (tester) async {
    await forceSync(
      tester,
      () => partial(
        (r) => r.recordFailure('價格資料更新失敗', const RateLimitException()),
      ),
    );
    expect(find.text(dialogTitle), findsOneWidget);
  });

  testWidgets('其他失敗的訊息裡有「限制」字樣 → 不是限流，不跳', (tester) async {
    await forceSync(
      tester,
      () => partial((r) => r.recordError('漲跌幅限制的清單沒有資料')),
    );
    expect(find.text(dialogTitle), findsNothing);
    expect(find.textContaining('1 項警告'), findsOneWidget);
  });

  testWidgets('整輪拋出限流 → 跳出說明，並顯示看得懂的原因', (tester) async {
    await forceSync(
      tester,
      () => throw const RateLimitException('Redirect loop detected'),
    );
    expect(find.text(dialogTitle), findsOneWidget);
    expect(find.textContaining('短時間查詢太多次'), findsOneWidget);
    expect(find.textContaining('Redirect'), findsNothing);
  });

  testWidgets('整輪拋出別的錯誤 → 不跳', (tester) async {
    await forceSync(
      tester,
      () => throw const NetworkException('TWSE network error'),
    );
    expect(find.text(dialogTitle), findsNothing);
    expect(find.textContaining('網路連線失敗'), findsOneWidget);
  });
}
