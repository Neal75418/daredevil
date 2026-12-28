import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/theme/color_contrast.dart';
import 'package:daredevil/presentation/screens/portfolio/widgets/allocation_pie_chart.dart';

import '../../../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  void widenViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(3000, 2400);
    addTearDown(() => tester.view.resetPhysicalSize());
  }

  group('AllocationPieChart', () {
    testWidgets('returns SizedBox.shrink when map is empty', (tester) async {
      await tester.pumpWidget(
        buildTestApp(const AllocationPieChart(allocationMap: {})),
      );

      expect(find.byType(SizedBox), findsOneWidget);
    });

    testWidgets('displays legend entries', (tester) async {
      widenViewport(tester);
      final map = {'2330': 50.0, '2317': 30.0, '0050': 20.0};

      await tester.pumpWidget(
        buildTestApp(AllocationPieChart(allocationMap: map)),
      );

      expect(find.textContaining('2330'), findsOneWidget);
      expect(find.textContaining('2317'), findsOneWidget);
      expect(find.textContaining('0050'), findsOneWidget);
    });

    for (final brightness in Brightness.values) {
      testWidgets('圖上的百分比在每一塊顏色上都看得清楚（${brightness.name}）', (tester) async {
        await tester.pumpWidget(
          buildTestApp(
            AllocationPieChart(
              allocationMap: {for (var i = 0; i < 8; i++) '$i': 12.5},
            ),
            brightness: brightness,
          ),
        );

        final sections = tester
            .widget<PieChart>(find.byType(PieChart))
            .data
            .sections;
        expect(sections.map((s) => s.color).toSet(), hasLength(greaterThan(5)));
        for (final section in sections) {
          expect(section.showTitle, isTrue);
          expect(
            ColorContrast.ratio(section.titleStyle!.color!, section.color),
            greaterThanOrEqualTo(4.5),
          );
        }
      });
    }

    testWidgets('limits legend to 6 entries', (tester) async {
      widenViewport(tester);
      final map = {
        'A': 20.0,
        'B': 18.0,
        'C': 16.0,
        'D': 14.0,
        'E': 12.0,
        'F': 10.0,
        'G': 5.0,
        'H': 5.0,
      };

      await tester.pumpWidget(
        buildTestApp(AllocationPieChart(allocationMap: map)),
      );

      // G and H should not appear in legend (only first 6)
      expect(find.textContaining('G'), findsNothing);
      expect(find.textContaining('H'), findsNothing);
    });
  });
}
