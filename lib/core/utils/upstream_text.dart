import 'package:daredevil/core/utils/cjk_radical_equivalents.dart';

/// 整理官方資料與新聞來源給的文字。
///
/// 來源的系統放不下的字（Big5 以外的）會被寫成字元參照，例如「犇」是
/// `&#29319;`；新聞的標題與內文是 HTML 的寫法，`&` 寫成 `&amp;`。不解開，畫面上
/// 就是那串符號。
abstract final class UpstreamText {
  /// 字元參照解成字，部首字元換成一般的漢字。
  ///
  /// 部首字元（康熙部首、部首補充）跟一般漢字長得一樣、碼位不同：法說會日期的
  /// 「日」是部首時，照「日期」去比對就抽不到。
  static String clean(String text) {
    var out = text;
    if (out.contains('&')) {
      // 有的來源編了兩次（S&amp;amp;P），解到不再變為止
      for (var pass = 0; pass < _maxPasses; pass++) {
        final next = out.replaceAllMapped(_reference, _decode);
        if (next == out) break;
        out = next;
      }
    }
    return _foldRadicals(out);
  }

  static const _maxPasses = 3;

  static final _reference = RegExp(
    r'&(?:#(\d{1,7})|#[xX]([0-9a-fA-F]{1,6})|(amp|lt|gt|quot|nbsp));',
  );

  static const _named = {
    'amp': '&',
    'lt': '<',
    'gt': '>',
    'quot': '"',
    'nbsp': ' ',
  };

  static String _decode(Match match) {
    final name = match.group(3);
    if (name != null) return _named[name]!;

    final decimal = match.group(1);
    final codePoint = decimal != null
        ? int.parse(decimal)
        : int.parse(match.group(2)!, radix: 16);
    return _isText(codePoint)
        ? String.fromCharCode(codePoint)
        : match.group(0)!;
  }

  /// 控制字元、代理對與超出 Unicode 範圍的碼不成字，留著原樣。
  static bool _isText(int codePoint) {
    if (codePoint < 0x20) return false;
    if (codePoint >= 0x7F && codePoint < 0xA0) return false;
    if (codePoint >= 0xD800 && codePoint <= 0xDFFF) return false;
    return codePoint <= 0x10FFFF;
  }

  static String _foldRadicals(String text) {
    if (!text.codeUnits.any(_inRadicalBlocks)) return text;
    return String.fromCharCodes([
      for (final rune in text.runes) cjkRadicalEquivalents[rune] ?? rune,
    ]);
  }

  static bool _inRadicalBlocks(int codeUnit) =>
      codeUnit >= 0x2E80 && codeUnit <= 0x2FD5;
}
