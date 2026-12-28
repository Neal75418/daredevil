import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `outline`／`outlineVariant` 是畫線用的淡色，兩種主題對底色都不到 2.3:1，
/// 拿來當文字或圖示會看不清楚；次要文字用 `onSurfaceVariant`。
///
/// 只放行畫線與鋪底的參數，其他一律擋：字色能經由太多種寫法傳進去
/// （自訂元件的 color、`foregroundColor`、回傳值），列不完。
/// 只認 `.outline` 這種取法，解構（`ColorScheme(:outline)`）與直接引用
/// `SemanticColors.darkOutline` 掃不到。
void main() {
  const drawsLine = {
    'BorderSide(color:',
    'Border.all(color:',
    'Divider(color:',
    'VerticalDivider(color:',
    'Container(color:',
    'BoxDecoration(color:',
    'FlLine(color:',
    'KChartColors(gridColor:',
    'KChartColors(selectBorderColor:',
  };

  /// 回傳值只當淡底色用的，看過才列進來；數字是這個檔案有幾處
  const returnsTint = {
    'lib/presentation/screens/stock_detail/widgets/ai_summary_card.dart': 1,
  };

  test('lib 不把外框色當文字或圖示的顏色', () {
    var lines = 0;
    final misused = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final usages = _outlineUsages(file.readAsStringSync());
      lines += usages.where((u) => drawsLine.contains(u.argument)).length;
      final others = usages.where((u) => !drawsLine.contains(u.argument));
      if (others.length == returnsTint[file.path] &&
          others.every((u) => u.argument == '{')) {
        continue;
      }
      misused.addAll(others.map((u) => '${file.path}:${u.line} ${u.argument}'));
    }

    expect(lines, greaterThanOrEqualTo(30), reason: '掃描器要真的掃到東西');
    expect(
      misused,
      isEmpty,
      reason:
          '文字與圖示改用 onSurfaceVariant；真的是畫線就把那個參數加進 drawsLine。'
          '顯示「{」的是回傳值或變數，看不出用在哪：直接寫在畫線的參數裡，'
          '或看過用途後逐檔列進 returnsTint，不要把「{」加進 drawsLine',
    );
  });

  test('掃描器認得出包著外框色的呼叫與參數', () {
    for (final (source, argument) in [
      (
        'Text(a, style: t.b?.copyWith(color: c.outline))',
        't.b?.copyWith(color:',
      ),
      (
        'TextStyle(size: f(1, 2), color: on ? null : c.outline)',
        'TextStyle(color:',
      ),
      ("Icon(b, label: ':(', color: c.outlineVariant)", 'Icon(color:'),
      (
        'Border.all(color: c.outline.withValues(alpha: 0.3))',
        'Border.all(color:',
      ),
      (
        'Border.all(color: (on ? a : c.outline).withValues())',
        'Border.all(color:',
      ),
      ('Gradient(colors: [a, c.outline])', 'Gradient(colors:'),
      ('_title(theme, c.outline)', '_title('),
      ('Color f() { return c.outline; }', '{'),
      ("g() { return switch (x) { _ => ('', c.outline) }; }", '{'),
      ('Color f(c) => c.outline;', '{'),
    ]) {
      expect(_outlineUsages(source).single.argument, argument, reason: source);
    }
    expect(_outlineUsages('// Icon(color: c.outline)'), isEmpty);
    expect(_outlineUsages('Icon(Icons.a_outlined)'), isEmpty);
    expect(_outlineUsages('a;\n\nIcon(color: c.outline)').single.line, 3);
  });
}

/// [source] 裡每個外框色落在哪個呼叫的哪個參數（`Icon(color:`、位置參數是
/// `f(`）；不在任何呼叫的引數裡（回傳值、變數）時是 `{`
List<({int line, String argument})> _outlineUsages(String source) {
  // 註解與字串換成等長的空白：裡面的括號不算程式，位置不變
  final code = source.replaceAllMapped(
    RegExp(
      r'''//[^\n]*|/\*.*?\*/|'(?:\\.|[^'\\\n])*'|"(?:\\.|[^"\\\n])*"''',
      dotAll: true,
    ),
    (m) => m[0]!.replaceAll(RegExp(r'[^\n]'), ' '),
  );
  return [
    for (final match in RegExp(r'\.outline(Variant)?\b').allMatches(code))
      (
        line: '\n'.allMatches(code.substring(0, match.start)).length + 1,
        argument: _enclosingArgument(code, match.start),
      ),
  ];
}

String _enclosingArgument(String code, int position) {
  var depth = 0;
  int? argumentStart;
  for (var i = position - 1; i >= 0; i--) {
    final char = code[i];
    if (')]}'.contains(char)) {
      depth++;
    } else if ('([{'.contains(char)) {
      if (depth > 0) {
        depth--;
        continue;
      }
      if (char == '{') return '{';
      final call = char == '('
          ? RegExp(r'[\w.?]+$').firstMatch(code.substring(0, i))
          : null;
      if (call != null) {
        final name = RegExp(
          r'^\s*(\w+)\s*:',
        ).firstMatch(code.substring(argumentStart ?? i + 1, position));
        return '${call[0]}(${name == null ? '' : '${name[1]}:'}';
      }
      // 分組、record 或清單：往外一層找
      argumentStart = null;
    } else if (char == ',' && depth == 0) {
      argumentStart ??= i + 1;
    }
  }
  return '{';
}
