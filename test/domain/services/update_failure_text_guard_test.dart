import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 更新失敗的清單會顯示在今日頁的「詳情」與更新紀錄，也存進 `update_run`：
/// 例外要先經過 `describeFailure`，不能直接接進句子。
void main() {
  /// 從 [open]（左括號的位置）取到配對的右括號
  String argsAt(String source, int open) {
    var depth = 0;
    for (var i = open; i < source.length; i++) {
      if (source[i] == '(') depth++;
      if (source[i] == ')' && --depth == 0) {
        return source.substring(open, i + 1);
      }
    }
    return source.substring(open);
  }

  /// [source] 裡把例外接進字串的地方，`AppLogger` 的引數除外。
  ///
  /// 掃每一個字串，不只掃傳給 `recordError` 的：先存成變數再傳也算
  List<String> leaks(String source) {
    final logged = [
      for (final m in RegExp(r'\bAppLogger\.\w+\(').allMatches(source))
        (m.start, m.end - 1 + argsAt(source, m.end - 1).length),
    ];
    final caught = {
      'e',
      for (final m in RegExp(r'\bcatch \((\w+)').allMatches(source)) m[1]!,
    }.join('|');
    final leak = RegExp(
      // `$e`、`${e}`、`${e.message}`；`${e.key}` 這種不是例外
      '\\\$($caught)\\b|'
      '\\\$\\{($caught)([?!]?\\.(message|cause|error|toString)\\b[^}]*)?\\}|'
      // `$marketDayError`、`${x.warningError}`
      r'\$\{?[\w.?!]*([eE]rror|[eE]xception)\b|'
      // 先轉成字串再傳出去的
      '\\b($caught|\\w*[eE]rror)[?!]?\\.toString\\(\\)',
    );
    return [
      for (final m in leak.allMatches(source))
        if (!logged.any((r) => r.$1 <= m.start && m.start < r.$2) &&
            !_lineAt(source, m.start).startsWith('//'))
          _lineAt(source, m.start),
    ];
  }

  test('例外不直接接進更新失敗的訊息', () {
    // 這兩個欄位存的已經是 `describeFailure` 的結果
    const described = [r'${feed.error}', r'${stockResult.error}'];
    final files =
        [
          File('lib/domain/services/update_service.dart'),
          File('lib/data/remote/rss_parser.dart'),
          for (final dir in [
            'lib/domain/services/update',
            'lib/data/repositories',
          ])
            ...Directory(dir).listSync(recursive: true).whereType<File>(),
        ].where(
          (f) =>
              f.path.endsWith('.dart') &&
              // 回補的失敗只進日誌與它自己的進度表，不進 errors
              !f.path.endsWith('/dividend_backfiller.dart'),
        );
    expect(files.length, greaterThan(30));

    final violations = <String>[
      for (final file in files)
        for (final leak in leaks(
          described.fold(
            file.readAsStringSync(),
            (source, field) => source.replaceAll(field, ''),
          ),
        ))
          '${file.path}:$leak',
    ];
    expect(violations, isEmpty);
  });

  test('掃得到的寫法', () {
    for (final code in [
      r"recordError('失敗: $e', e);",
      r"recordError('失敗: $marketDayError', marketDayError);",
      r"recordFailure('失敗: ${e.message}', e);",
      r"final reason = '${error}'; errors.add('失敗: $reason');",
      r"errors.addAll(['失敗: ${outcome.warningError}']);",
      r"result.message = '失敗: $e';",
      r'return (error: e.toString());',
      r"} catch (cause) { errors.add('失敗: $cause'); }",
    ]) {
      expect(leaks(code), hasLength(1), reason: code);
    }
    for (final code in [
      r"AppLogger.warning('X', '失敗: $e', e);",
      r"recordFailure('失敗', e);",
      r"parts.add('${e.key}: ${e.value}');",
      r"  // 不要寫 '失敗: $e'",
    ]) {
      expect(leaks(code), isEmpty, reason: code);
    }
  });

  /// `describeFailure` 看到中文就整句照用，所以寫例外時不能中英混寫
  test('例外的訊息有中文時，不夾英文的錯誤說明', () {
    final create = RegExp(r'\b\w+Exception\(');
    final literal = RegExp(r"'(?:[^'\\]|\\.)*'");
    final cjk = RegExp('[\u4e00-\u9fff]');
    final english = RegExp(
      r'\b(errors?|fail(ed|ure)?|fetch|parse|request|response|timeout|invalid|'
      r'unexpected|retries|detected)\b',
      caseSensitive: false,
    );
    var seen = 0;
    final violations = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      for (final m in create.allMatches(source)) {
        final text = literal
            .allMatches(argsAt(source, m.end - 1))
            .map((l) => l[0]!)
            .join(' ')
            // 插值的運算式不是文字
            .replaceAll(RegExp(r'\$\{[^}]*\}|\$\w+'), '');
        if (!cjk.hasMatch(text)) continue;
        seen++;
        if (english.hasMatch(text)) violations.add('${file.path}: $text');
      }
    }
    expect(violations, isEmpty);
    expect(seen, greaterThan(20), reason: '有掃到中文訊息');
  });
}

String _lineAt(String source, int offset) {
  final start = source.lastIndexOf('\n', offset) + 1;
  final end = source.indexOf('\n', offset);
  return source.substring(start, end < 0 ? source.length : end).trim();
}
