import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Flutter 的 `SnackBar` 有動作按鈕時預設一直留著（`persist`），排在後面的訊息
/// 要等它被關掉才出得來。傳了 `action` 就要寫明 `persist`。
void main() {
  /// 註解與字串：裡面的括號、`persist:` 不算程式
  final nonCode = RegExp(
    r'''//[^\n]*|/\*.*?\*/|'(?:\\.|[^'\\\n])*'|"(?:\\.|[^"\\\n])*"''',
    dotAll: true,
  );

  /// [source] 裡每個 `SnackBar(...)` 的參數文字
  List<String> snackBarArguments(String source) {
    final code = source.replaceAll(nonCode, '');
    return [
      for (final match in RegExp(r'\bSnackBar(?:\.new)?\(').allMatches(code))
        _untilClosed(code, match.end),
    ];
  }

  bool missingPersist(String arguments) =>
      RegExp(r'\baction:').hasMatch(arguments) &&
      !RegExp(r'\bpersist:').hasMatch(arguments);

  test('lib 裡有動作按鈕的 SnackBar 都寫明 persist', () {
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));
    var withAction = 0;
    final missing = <String>[];
    for (final file in files) {
      for (final arguments in snackBarArguments(file.readAsStringSync())) {
        if (arguments.contains('action:')) withAction++;
        if (missingPersist(arguments)) missing.add(file.path);
      }
    }

    expect(withAction, greaterThanOrEqualTo(5), reason: '掃描器要真的掃到東西');
    expect(missing, isEmpty);
  });

  test('掃描器抓得到沒寫的、放過有寫的與沒有按鈕的', () {
    String only(String source) => snackBarArguments(source).single;

    expect(
      missingPersist(only('SnackBar(content: Text(f(1)), action: a)')),
      isTrue,
    );
    for (final source in [
      "SnackBar(content: Text(':)'), action: a)",
      'SnackBar(// 1)\n action: a)',
      'SnackBar(action: a /* persist: */)',
      'SnackBar.new(action: a)',
    ]) {
      expect(missingPersist(only(source)), isTrue, reason: source);
    }
    expect(
      missingPersist(only('SnackBar(action: a, persist: false)')),
      isFalse,
    );
    expect(missingPersist(only('SnackBar(content: c); x(action: a)')), isFalse);
  });
}

/// 從 [start]（左括號之後）到對應的右括號
String _untilClosed(String source, int start) {
  var depth = 1;
  for (var i = start; i < source.length; i++) {
    switch (source[i]) {
      case '(':
        depth++;
      case ')':
        if (--depth == 0) return source.substring(start, i);
    }
  }
  return source.substring(start);
}
