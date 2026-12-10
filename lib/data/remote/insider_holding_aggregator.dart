import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/insider_shares.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/core/utils/tw_parse_utils.dart';
import 'package:daredevil/data/models/tpex/insider_aggregation.dart';

/// 董監持股比例的共用中間結果（各 client 自行 map 回自家 model）
typedef InsiderHoldingRatios = ({
  DateTime date,
  String code,
  int dataYear,
  int dataMonth,
  double insiderRatio,
  double pledgeRatio,
  double sharesIssued,
});

/// TWSE / TPEx 董監持股彙總共用邏輯
///
/// 兩市場的上游是同一份政府 OpenData schema（t187ap11 系列），
/// 「誰算董監」「怎麼算比例」是業務規則——過去兩個 client 各持一份
/// 逐字複製，改一邊忘另一邊會造成上市/上櫃董監持股口徑靜默分歧
/// （這是質押警示的資料源頭）。集中一處，差異只留 code filter。
abstract final class InsiderHoldingAggregator {
  /// 從 stock info payload 解析 code → 已發行股數
  ///
  /// 兩市場欄位名不同（TWSE 中文 / TPEx 英文），由 caller 指定 key。
  static Map<String, double> parseIssuedShares(
    dynamic data, {
    required String codeKey,
    required String sharesKey,
  }) {
    final issuedSharesMap = <String, double>{};
    if (data is! List) return issuedSharesMap;
    for (final item in data) {
      if (item is! Map<String, dynamic>) continue;
      final code = item[codeKey]?.toString().trim() ?? '';
      final shares = item[sharesKey]?.toString().replaceAll(',', '');
      if (code.isNotEmpty && shares != null) {
        final sharesNum = double.tryParse(shares);
        if (sharesNum != null && sharesNum > 0) {
          issuedSharesMap[code] = sharesNum;
        }
      }
    }
    return issuedSharesMap;
  }

  /// 彙總個別董監持股記錄為 per-company 統計
  ///
  /// 業務規則（兩市場共用）：
  /// - 只計「董事/監察人」且職稱以「本人」結尾的記錄——排除
  ///   「法人代表人」（法人持股已在法人本人記錄中，重複計算會灌水）、
  ///   總經理/副總/財務會計主管等非董監職稱
  /// - 以姓名去重（同一人可能有多個職稱但持股相同）
  /// - 會被計入的列要解析得到「出表日期」與「資料年月」，且資料年月早於出表
  ///   日期所在月份；一家公司只要有一列不符、或各列資料年月不一致，**整家跳過**
  ///   ——只跳過那幾列會讓合計股數變少，這個月假減持、下個月假增持
  ///
  /// 有會被計入的列、但每一家都被跳過（例如官方改了欄位名稱）時丟
  /// [ParseException]：回空結果會讓呼叫端以為這個市場沒有資料。
  static Map<String, InsiderAggregation> aggregateRecords(
    List<dynamic> data, {
    required bool Function(String code) codeFilter,
  }) {
    final companyData = <String, InsiderAggregation>{};
    final skippedCodes = <String>{};
    var countedRows = 0;

    for (final item in data) {
      if (item is! Map<String, dynamic>) continue;

      final code = item['公司代號']?.toString().trim() ?? '';
      if (code.isEmpty || !codeFilter(code)) continue;

      final companyName = item['公司名稱']?.toString().trim() ?? '';
      final position = item['職稱']?.toString() ?? '';
      final personName = item['姓名']?.toString().trim() ?? '';

      final isDirectorOrSupervisor =
          (position.contains('董事') || position.contains('監察人')) &&
          position.endsWith('本人');
      if (!isDirectorOrSupervisor) continue;

      countedRows++;
      if (skippedCodes.contains(code)) continue;

      final date = TwParseUtils.parseCompactRocDate(item['出表日期']?.toString());
      final dataMonth = TwParseUtils.parseCompactRocYearMonth(
        item['資料年月']?.toString(),
      );
      final existing = companyData[code];
      final isValid =
          date != null &&
          dataMonth != null &&
          insiderMonthIndex(dataMonth.year, dataMonth.month) <
              insiderMonthIndex(date.year, date.month) &&
          (existing == null ||
              (existing.dataYear == dataMonth.year &&
                  existing.dataMonth == dataMonth.month));
      if (!isValid) {
        skippedCodes.add(code);
        companyData.remove(code);
        continue;
      }

      final shares = TwParseUtils.parseFormattedDouble(item['目前持股']) ?? 0;
      final pledged = TwParseUtils.parseFormattedDouble(item['設質股數']) ?? 0;

      companyData.putIfAbsent(
        code,
        () => InsiderAggregation(
          code: code,
          name: companyName,
          date: date,
          dataYear: dataMonth.year,
          dataMonth: dataMonth.month,
        ),
      );
      companyData[code]!.addHoldingIfNew(personName, shares, pledged);
    }

    if (countedRows > 0 && companyData.isEmpty) {
      throw ParseException(
        '董監持股：$countedRows 列董監資料所屬的公司全部被跳過'
        '（出表日期或資料年月解析不到、資料年月不早於出表月份，或同一家各列的資料年月不一致）',
      );
    }
    if (skippedCodes.isNotEmpty) {
      AppLogger.warning(
        'InsiderHoldingAggregator',
        '董監持股：${skippedCodes.length} 家公司的出表日期或資料年月解析不到、'
            '不早於出表月份或各列不一致，整家跳過',
      );
    }

    return companyData;
  }

  /// 計算董監持股比例與質押比例
  static List<InsiderHoldingRatios> buildRatios(
    Map<String, InsiderAggregation> companyData,
    Map<String, double> issuedSharesMap,
  ) {
    final results = <InsiderHoldingRatios>[];
    for (final agg in companyData.values) {
      final issuedShares = issuedSharesMap[agg.code];
      if (issuedShares == null || issuedShares <= 0) continue;

      final insiderRatio = (agg.totalShares / issuedShares) * 100;
      final pledgeRatio = agg.totalShares > 0
          ? (agg.totalPledged / agg.totalShares) * 100
          : 0.0;

      results.add((
        date: agg.date,
        code: agg.code,
        dataYear: agg.dataYear,
        dataMonth: agg.dataMonth,
        insiderRatio: insiderRatio,
        pledgeRatio: pledgeRatio,
        sharesIssued: issuedShares,
      ));
    }
    return results;
  }
}
