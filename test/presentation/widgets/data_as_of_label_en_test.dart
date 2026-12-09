import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/widgets/data_as_of_label.dart';

import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

/// 區塊資料時間標籤的英文全文（載入真實翻譯；翻譯寫入全域，所以獨立一檔）
void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  Future<void> pumpLabel(WidgetTester tester, DataAsOf asOf) async {
    await tester.pumpWidget(
      buildProviderTestApp(DataAsOfLabel(asOf), enTranslations: true),
    );
    await tester.pump();
    await tester.pump();
  }

  final cases = <(DataAsOf, String)>[
    (const DataAsOf(DataAsOfKind.daily, '12/8'), 'As of 12/8'),
    (const DataAsOf(DataAsOfKind.weekly, '12/4'), 'As of 12/4 · weekly'),
    (
      const DataAsOf(DataAsOfKind.monthlyPublished, '11/20'),
      'Published 11/20 · monthly',
    ),
    (const DataAsOf(DataAsOfKind.quarterly, '2026 Q3'), '2026 Q3'),
  ];
  for (final (asOf, expected) in cases) {
    testWidgets('${asOf.kind.name}：$expected', (tester) async {
      await pumpLabel(tester, asOf);
      expect(find.text(expected), findsOneWidget);
    });
  }

  testWidgets('小字、次要文字色（不用警示色或紅綠）', (tester) async {
    await pumpLabel(tester, const DataAsOf(DataAsOfKind.daily, '12/8'));
    final text = tester.widget<Text>(find.text('As of 12/8'));
    final theme = Theme.of(tester.element(find.text('As of 12/8')));
    expect(text.style?.color, theme.colorScheme.onSurfaceVariant);
    expect(text.style?.fontSize, theme.textTheme.labelSmall?.fontSize);
  });
}
