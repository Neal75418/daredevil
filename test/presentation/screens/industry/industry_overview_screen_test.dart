import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/repositories/stock_repository.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/screens/industry/industry_overview_screen.dart';
import 'package:daredevil/presentation/widgets/empty_state.dart';

import '../../../helpers/phone_layout_helpers.dart';
import '../../../helpers/provider_test_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

class _MockStockRepository extends Mock implements StockRepository {}

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  testWidgets('🚨 740 寬排兩欄：這一頁沒有導覽列，不扣它的寬度', (tester) async {
    tester.view.physicalSize = const Size(740, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // 測試字型每個字都是方塊，加上翻譯 key 比中文長，原本的字級一格放不下
    tester.platformDispatcher.textScaleFactorTestValue = 0.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final repo = _MockStockRepository();
    when(
      () => repo.getIndustryStockCounts(),
    ).thenAnswer((_) async => {'半導體業': 3, '光電業': 2});
    await tester.pumpWidget(
      buildProviderTestApp(
        const IndustryOverviewScreen(),
        overrides: [stockRepositoryProvider.overrideWithValue(repo)],
      ),
    );
    await tester.pump(const Duration(seconds: 1));

    expect(
      tester.getTopLeft(find.text('半導體業')).dy,
      tester.getTopLeft(find.text('光電業')).dy,
    );
  });

  group('錯誤頁在手機上（小螢幕、放大字級）', () {
    final errors = <String, AppException>{
      'Database error': const DatabaseException('Database error'),
      'Network error': const NetworkException('Network error'),
    };

    for (final entry in errors.entries) {
      for (final scenario in phoneScenarios) {
        testWidgets('${entry.key}：$scenario 不溢位', (tester) async {
          applyPhoneScenario(tester, scenario);
          final repo = _MockStockRepository();
          when(() => repo.getIndustryStockCounts()).thenThrow(entry.value);
          await tester.pumpWidget(
            buildProviderTestApp(
              const IndustryOverviewScreen(),
              overrides: [stockRepositoryProvider.overrideWithValue(repo)],
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));

          expect(tester.takeException(), isNull);
          expect(find.byType(EmptyState), findsOneWidget);
        });
      }
    }
  });
}
