import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daredevil/presentation/screens/onboarding/onboarding_screen.dart';

import '../../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await setupTestLocalization();
  });

  void widenViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(5000, 8000);
    addTearDown(() => tester.view.resetPhysicalSize());
  }

  group('OnboardingScreen', () {
    testWidgets('renders 3-page PageView', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestApp(const OnboardingScreen()));
      await tester.pump();

      expect(find.byType(PageView), findsOneWidget);
    });

    testWidgets('第一頁是搜尋清單的圖示，不用 ✦（auto_awesome）', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestApp(const OnboardingScreen()));
      await tester.pump();

      expect(find.byIcon(Icons.manage_search), findsOneWidget);
      expect(find.byIcon(Icons.auto_awesome), findsNothing);
    });

    testWidgets('shows page indicators', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestApp(const OnboardingScreen()));
      await tester.pump();

      // 3 page indicators (AnimatedContainer)
      expect(find.byType(AnimatedContainer), findsNWidgets(3));
    });

    testWidgets('shows skip button', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestApp(const OnboardingScreen()));
      await tester.pump();

      expect(find.byType(TextButton), findsOneWidget);
    });

    testWidgets('shows tonal next button on first page', (tester) async {
      widenViewport(tester);
      await tester.pumpWidget(buildTestApp(const OnboardingScreen()));
      await tester.pump();

      // On first page, button is FilledButton.tonal (not FilledButton)
      expect(find.byType(FilledButton), findsOneWidget);
    });
  });
}
