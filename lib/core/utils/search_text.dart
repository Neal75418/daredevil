/// 搜尋與篩選時，比對之前的文字正規化。
///
/// 開著中文輸入法時，數字鍵盤打出來的可能是全形（２３３０），看起來只是字比較
/// 寬，直接比對卻一筆都不符合。
abstract final class SearchText {
  /// 全形英數、符號與空白轉半形，去掉頭尾空白，轉小寫。
  static String normalize(String text) => String.fromCharCodes([
    for (final c in text.codeUnits)
      if (c >= 0xFF01 && c <= 0xFF5E)
        c - 0xFEE0
      else if (c == 0x3000)
        0x20
      else
        c,
  ]).trim().toLowerCase();
}
