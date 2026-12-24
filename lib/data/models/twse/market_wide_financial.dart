import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/tw_parse_utils.dart';

/// 全市場資產負債表的一列(TWSE t187ap07、TPEx mopsfin_t187ap07_O 對應)
///
/// 最新一季的權益走這裡，過去的季走 t163sb05（見 `FinancialStatementSyncer`）。
///
/// **只寫 BALANCE 的兩個 data_type**:`Equity`(ROE 的分母)與 `TotalAssets`
/// (目前沒有讀取者,當初一併寫入,無特定保留理由)。
///
/// 其餘十餘個欄位(`CashAndCashEquivalents`、`Liabilities`、`OrdinaryShare`、
/// `TotalLiabilitiesEquity` …)全是 0 處消費者,不寫:免費端點隨時可再抓,
/// 不寫沒有不可逆的損失,寫了只是讓已有 99 萬列的表繼續膨脹。
class MarketWideFinancial {
  const MarketWideFinancial({
    required this.symbol,
    required this.date,
    required this.statementType,
    required this.dataType,
    required this.value,
  });

  final String symbol;
  final DateTime date;
  final String statementType;
  final String dataType;
  final double value;

  // ⚠️ **刻意不提供 parseIncome**：t187ap06 的損益表是**年度累計**，而
  // financial_data 的 INCOME 是**單季**，混寫會讓同季年比的 EPS 規則靜默
  // 錯亂。EPS 也不能靠相減還原單季：它用加權平均股數計算（台泥 Q1 0.1 +
  // Q2 0.29 = 0.39，而累計申報 0.38）。單季走 `FinancialCompareClient`。

  /// 資產負債表(t187ap07)
  ///
  /// ⚠️ `Equity` 取**權益總計**而非「歸屬於母公司業主之權益合計」:兩者在
  /// 有非控制權益的公司差距很大(台泥 299,322,066 vs 237,429,168)。ROE 的
  /// 分子是含非控制權益的本期淨利,分母也要用合併總額,取錯會系統性偏高。
  static List<MarketWideFinancial> parseBalance(Map<String, dynamic> json) =>
      _parse(json, 'BALANCE', const {'Equity': '權益總計', 'TotalAssets': '資產總計'});

  /// 官方財報端點的金額單位是**千元**,而 `financial_data` 一律存**元**。
  /// 混寫會讓 ROE 的分母差三個數量級,而且不會有任何錯誤訊息。
  static const double _thousandsToUnits = 1000;

  static List<MarketWideFinancial> _parse(
    Map<String, dynamic> json,
    String statementType,
    Map<String, String> fieldMap,
  ) {
    // 代號欄名兩市場不同(2026-08-16 實測):TWSE 用「公司代號」、
    // TPEx 用 `SecuritiesCompanyCode`,而數值欄名相同。只認中文欄名時
    // 上櫃 857 筆會全部解析失敗——實跑只出 4 筆。同 QuarterlyReportEntry。
    final symbol =
        (json['公司代號'] ?? json['SecuritiesCompanyCode'])?.toString().trim() ??
        '';
    if (symbol.isEmpty) return const [];

    final date = _quarterEndDate(json);
    if (date == null) return const [];

    return [
      for (final e in fieldMap.entries)
        if (TwParseUtils.parseFormattedDouble(json[e.value]?.toString())
            case final v?)
          MarketWideFinancial(
            symbol: symbol,
            date: date,
            statementType: statementType,
            dataType: e.key,
            value: v * _thousandsToUnits,
          ),
    ];
  }

  /// ROC 年 + 季別 → 季末日
  ///
  /// `financial_data` 的日期一律是季末日，不一致的話 ROE 的近四季合計與
  /// EPS 的去年同季比對都會撈不到——寫進去了但規則照樣沉默。
  static DateTime? _quarterEndDate(Map<String, dynamic> json) {
    final rocYear = int.tryParse(json['年度']?.toString().trim() ?? '');
    final quarter = int.tryParse(json['季別']?.toString().trim() ?? '');
    if (rocYear == null || quarter == null) return null;
    if (quarter < 1 || quarter > 4) return null;
    return DateContext.quarterEnd(rocYear + 1911, quarter);
  }
}
