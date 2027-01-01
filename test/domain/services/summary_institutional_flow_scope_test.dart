// 「近期法人動向」顯示的是單日，不是一段期間
//
// AnalysisSummaryService._buildSupportingData 的法人段：
//   // DAO 回傳 ascending order，.last 才是最新一天
//   final latest = institutionalHistory.last;
//   final foreign = _formatNetLocalizable(latest.foreignNet);
// 載入的是 institutionalLookbackDays（10 日）的歷史，但只取**最後一天**，
// 文案卻是「近期法人動向：外資 {foreign}、投信 {trust}。」
//
// 實測 2026-07-27 截圖（資料日 07-24），緯創 3231：
//   畫面「近期法人動向：外資 買超 32435 張、投信 買超 10843 張。」
//   DB：32,435 張是 **07-24 單日**；同期 10 日合計是 **167,055 張**（5.1 倍）
//   07-23 單日更高達 79,017 張。
// 也就是說「近期」這兩個字讓使用者把單日誤讀成一段期間的累積，而在法人
// 大量進出的個股上，兩者差一個量級。
//
// 這與本輪 chip anomaly 面板那條（標題宣稱「今日」、實際混合三種時間窗）
// 是同一個病：**文案宣稱的時間範圍與資料的時間範圍不符**。
//
// 修法只動文案不動行為——個股頁顯示「最新交易日法人買賣超」本來就合理，
// 錯的是把它叫成「近期」。下方行為測試把「單日」這件事釘住：日後若真要
// 改成區間加總，該測試會紅，屆時文案必須一起改回去。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/calibrated_scores/horizon.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/models/stock_summary.dart';
import 'package:daredevil/domain/services/analysis_summary_service.dart';

import '../../helpers/analysis_data_generators.dart';
import 'package:daredevil/core/constants/rule_params.dart';

void main() {
  const service = AnalysisSummaryService();

  test('🚨 文案不得把單日值說成「近期」', () {
    // 直接讀 i18n 實檔，避免「改了 key 但文案照舊」的假綠
    const periodWords = <String, List<String>>{
      'zh-TW': ['近期', '近日', '累計'],
      'en': ['recent', 'cumulative'],
    };
    for (final entry in periodWords.entries) {
      for (final key in ['institutionalFlow', 'institutionalFlowDated']) {
        final copy = summaryCopyFor(entry.key)[key] as String;
        final hits = [
          for (final w in entry.value)
            if (copy.toLowerCase().contains(w.toLowerCase())) w,
        ];
        expect(
          hits,
          isEmpty,
          reason:
              '${entry.key} 的 $key「$copy」宣稱期間，但值取自 '
              'institutionalHistory.last（單日）。實測緯創 3231：單日 32,435 張 '
              'vs 10 日合計 167,055 張',
        );
      }
    }
  });

  test('行為：值確實取自最新一天，不是區間加總（文案據此而定）', () {
    // 10 天遞增的假資料；若改成加總，foreign 會是 5500 而非最後一天的 1000
    final history = [
      for (var i = 0; i < 10; i++)
        createTestInstitutional(
          date: DateTime(2026, 7, 10).add(Duration(days: i)),
          foreignNet: (i + 1) * 100000, // 100~1000 張
          investmentTrustNet: -(i + 1) * 200000,
        ),
    ];

    final result = service.generate(
      analysis: createTestAnalysis(trendState: 'UP', score: 40),
      reasons: [createTestReason(reasonType: 'ROE_EXCELLENT', ruleScore: 12)],
      latestPrice: null,
      priceChange: 1.0,
      institutionalHistory: history,
      revenueHistory: [],
      latestPER: null,
      horizon: Horizon.short,
    );

    final flow = result.supportingData.firstWhere(
      (d) => d.key == 'summary.institutionalFlow',
    );

    expect(
      flow.nestedArgs['foreign']!.namedArgs['lots'],
      '1,000',
      reason: '最後一天是 1,000 張；若為 10 日加總會是 5,500 張',
    );
    expect(flow.nestedArgs['trust']!.key, 'summary.netSell');
    expect(flow.nestedArgs['trust']!.namedArgs['lots'], '2,000');
  });

  // 上市法人比收盤價晚公布：15:30 那輪之後，摘要的收盤價是今天、法人還是前一天。
  // 「最新交易日」會被讀成跟收盤價同一天，所以不同天時行首改寫法人那天的日期
  group('法人那天與摘要的收盤價不同天', () {
    LocalizableString flowLine({
      required DateTime? priceDate,
      required DateTime instDate,
    }) {
      final result = service.generate(
        analysis: createTestAnalysis(trendState: 'UP', score: 40),
        reasons: [createTestReason(reasonType: 'ROE_EXCELLENT', ruleScore: 12)],
        latestPrice: priceDate == null
            ? null
            : DailyPriceEntry(
                symbol: 'TEST',
                date: priceDate,
                close: 100,
                volume: 1000,
              ),
        priceChange: 1.0,
        institutionalHistory: [
          createTestInstitutional(
            date: instDate,
            foreignNet: 100000,
            investmentTrustNet: -1000,
          ),
        ],
        revenueHistory: [],
        latestPER: null,
        horizon: Horizon.short,
      );
      return result.supportingData.first;
    }

    test('🚨 法人比收盤價舊 → 行首寫法人那天的日期（M/D，不寫年份）', () {
      final line = flowLine(
        priceDate: DateTime(2026, 7, 20),
        instDate: DateTime(2026, 7, 17),
      );

      expect(line.key, 'summary.institutionalFlowDated');
      expect(line.namedArgs, {'date': '7/17'});
      expect(line.nestedArgs['foreign']!.namedArgs['lots'], '100');
      expect(line.nestedArgs['trust']!.key, 'summary.netSell');
    });

    test('法人比收盤價新也寫日期（只要不是同一天）', () {
      final line = flowLine(
        priceDate: DateTime(2026, 7, 17),
        instDate: DateTime(2026, 7, 20),
      );

      expect(line.key, 'summary.institutionalFlowDated');
      expect(line.namedArgs, {'date': '7/20'});
    });

    test('同一天（時刻不同也算）→ 不寫日期', () {
      final line = flowLine(
        priceDate: DateTime(2026, 7, 20),
        instDate: DateTime(2026, 7, 20, 14, 30),
      );

      expect(line.key, 'summary.institutionalFlow');
      expect(line.namedArgs, isEmpty);
    });

    test('沒有收盤價可比 → 不寫日期', () {
      final line = flowLine(priceDate: null, instDate: DateTime(2026, 7, 17));

      expect(line.key, 'summary.institutionalFlow');
    });

    test('帶日期的文案：中英都有 {date}、{foreign}、{trust}，不再寫「最新交易日」', () {
      for (final locale in ['zh-TW', 'en']) {
        final copy =
            summaryCopyFor(locale)['institutionalFlowDated'] as String?;
        expect(copy, isNotNull, reason: '$locale 缺 institutionalFlowDated');
        for (final placeholder in ['{date}', '{foreign}', '{trust}']) {
          expect(copy, contains(placeholder), reason: '$locale：$copy');
        }
        expect(
          copy!.toLowerCase(),
          isNot(anyOf(contains('最新'), contains('latest'))),
          reason: '$locale：日期已經寫明是哪一天，再寫「最新」會被讀成收盤價那天',
        );
      }
    });
  });

  test('對照組：載入窗確實是多日（否則「單日」是巧合而非設計）', () {
    expect(
      InstitutionalParams.institutionalLookbackDays,
      greaterThan(1),
      reason: '若窗本來就是 1 天，「近期」只是措辭問題；窗有 10 天才凸顯落差',
    );
  });
}

/// 讀 i18n 實檔的 summary 區塊。
Map<String, dynamic> summaryCopyFor(String locale) {
  final file = File('assets/translations/$locale.json');
  return (json.decode(file.readAsStringSync())
          as Map<String, dynamic>)['summary']
      as Map<String, dynamic>;
}
