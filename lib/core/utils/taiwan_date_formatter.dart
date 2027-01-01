/// 民國年（ROC calendar）格式化工具
///
/// 將西元年轉換為民國年顯示格式，符合台灣用戶習慣。
/// 民國元年 = 西元 1912 年。
class TaiwanDateFormatter {
  TaiwanDateFormatter._();

  /// 西元年與民國年的差距
  static const int _rocOffset = 1911;

  /// 將西元年轉為民國年數字
  ///
  /// 例：2024 → 113
  static int toROCYear(int year) => year - _rocOffset;

  /// 依「民國年顯示」設定寫的年份：[roc] 為 true 寫民國年，否則西元年
  static int displayYear(int year, {required bool roc}) =>
      roc ? toROCYear(year) : year;

  /// 格式化年/月（用於營收表格）
  ///
  /// 例：(2024, 1) → "113/01"
  static String formatYearMonth(int year, int month) {
    return '${toROCYear(year)}/${month.toString().padLeft(2, '0')}';
  }

  /// 格式化年度 + 季度（用於 EPS 表格）
  ///
  /// 例：(2024, 2) → "113 Q2"
  static String formatQuarter(int year, int quarter) {
    return '${toROCYear(year)} Q$quarter';
  }
}
