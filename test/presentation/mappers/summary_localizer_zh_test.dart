import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/presentation/mappers/summary_localizer.dart';

import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

/// 總評的每一行都翻譯過（載入真實翻譯；翻譯寫入全域，所以獨立一檔）。
/// 沒載翻譯時 `.tr()` 回 key，分不出「翻譯過」與「直接拿 key」
void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  final zhSummary =
      (json.decode(File('assets/translations/zh-TW.json').readAsStringSync())
              as Map<String, dynamic>)['summary']
          as Map<String, dynamic>;

  testWidgets('總評逐行翻譯，具名參數與巢狀片段都填進去', (tester) async {
    await tester.pumpWidget(
      buildProviderTestApp(const SizedBox.shrink(), zhTranslations: true),
    );
    await tester.pump();
    await tester.pump();

    final summary = const SummaryLocalizer().localize(
      const SummaryData(
        overallParts: [
          LocalizableString(
            'summary.confluenceOverall',
            {'close': '105.0', 'change': '+5.0'},
            {
              'confluence': LocalizableString(
                'summary.confluenceBottomReversal',
              ),
            },
          ),
          LocalizableString('summary.riskReward', {'ratio': '0.4'}),
        ],
        sentiment: SummarySentiment.bullish,
      ),
    );

    expect(summary.overallLines, hasLength(2));
    for (final line in summary.overallLines) {
      expect(line, isNot(contains('summary.')), reason: '不能是沒翻譯的 key');
      expect(line, isNot(contains('{')), reason: '佔位要填掉');
    }
    expect(summary.overallLines[0], contains('105.0'));
    expect(summary.overallLines[0], contains('+5.0'));
    final nested = zhSummary['confluenceBottomReversal'] as String;
    expect(nested, isNotEmpty);
    expect(summary.overallLines[0], contains(nested), reason: '巢狀片段翻譯後整句放進去');
    expect(summary.overallLines[1], contains('0.4'));
  });
}
