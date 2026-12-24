// 守門：讀 daily_institutional 的地方都要登記分類。
//
// 法人資料「沒有列＝三方都是 0」：有成交、所屬市場當天有法人列、這檔沒有列的
// 日子，三方都是 0。沿著列走（連續天數、最近 N 列、最新一列）的讀取端都要先補
// 0（InstitutionalZeroFill），否則沒進出的日子會被跳過。新增讀取點時這裡會紅，
// 要先決定它屬於哪一類、該不該補 0，再登記。
//
// 掃 lib/ 與 tool/ 的 .dart（排除產生的 .drift.dart、.g.dart），三類樣式：
// - 方法呼叫：回傳原始列的 DAO 方法名稱接 `(`，名稱由登記表推導；
// - Drift：select（可帶型別參數）／selectOnly／alias／join／managers 接
//   dailyInstitutional，或 dailyInstitutional 接 .select／.selectOnly／.all／.count；
// - raw SQL：FROM／JOIN 接 daily_institutional，可帶 schema 前綴（DELETE FROM 是
//   寫入，不算）。
// 命中點歸到「最外層宣告」：class／mixin／extension／enum 的成員，或頂層宣告；
// 局部函式算在包住它的宣告裡。判定在去掉註解與字串內容後，用大括號深度做。
//
// 掃不到的：
// - tool/check_db_range.dart 用表名清單動態組 SQL（只數列數與日期範圍，不需要
//   補 0）；這類動態表名抓不到。
// - 不接 `(` 的方法參照（把 dao.getInstitutionalHistory 當函式傳出去）。
// - 逗號隱式 join（FROM a, daily_institutional）。
// - 相鄰字串在 FROM 與表名之間斷開（'... FROM ' 'daily_institutional'）。
// - 表先放進變數再 select(t)。
// - 登記以宣告為單位：已登記的宣告裡再多一次沒補 0 的讀取，不會紅。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 讀取端的分類。
enum _Kind {
  /// 讀完原始列就呼叫 InstitutionalZeroFill 補 0。
  zeroFill,

  /// 在 SQL 裡補 0（由籌碼異常的等價測試釘住）。
  sqlZeroFill,

  /// 評分：讀完呼叫 fillNoActivityDays。
  scoring,

  /// 評分回放：讀全部歷史，同一個檔案裡再呼叫 fillNoActivityDays。
  replay,

  /// 本來就把沒有列當 0（沿交易日查）。
  alreadyZero,

  /// 只讀日期或按日加總，不沿列走。
  datesOnly,

  /// 計數。
  count,

  /// 原始列的來源與宣告：它們的名稱就是「方法呼叫」樣式要找的名稱。
  rawSource,
}

/// （完整路徑 → 最外層宣告 → 分類）
const _registry = <String, Map<String, _Kind>>{
  'lib/presentation/providers/stock_detail_provider.dart': {
    '_load': _Kind.zeroFill,
  },
  'lib/presentation/providers/comparison_provider.dart': {
    '_loadAllData': _Kind.zeroFill,
  },
  'lib/presentation/providers/industry_ranking_provider.dart': {
    'industryRankingProvider': _Kind.zeroFill,
  },
  'lib/data/database/dao/institutional_dao.dart': {
    'getInstitutionalRanking': _Kind.zeroFill,
    'getInstitutionalMarketDates': _Kind.datesOnly,
    'getInstitutionalCountForDate': _Kind.count,
    'countInstitutionalByDateAndMarket': _Kind.count,
    'getInstitutionalPendingMarkets': _Kind.count,
    '_latestTwseInstitutionalDate': _Kind.datesOnly,
    'getInstitutionalHistory': _Kind.rawSource,
    'getInstitutionalHistoryBatch': _Kind.rawSource,
    'getAllInstitutionalInRange': _Kind.rawSource,
  },
  'lib/domain/services/chip_anomaly_service.dart': {
    'institutionalSurgeCandidates': _Kind.sqlZeroFill,
  },
  'lib/domain/services/update/batch_data_loader.dart': {
    'loadBatchData': _Kind.scoring,
  },
  'tool/replay_calibrator.dart': {'_loadData': _Kind.replay},
  'lib/domain/services/close_summary/close_summary_loader.dart': {
    'loadCloseSummaryInput': _Kind.alreadyZero,
  },
  'lib/data/database/dao/price_dao.dart': {
    'getLatestInstitutionalDate': _Kind.datesOnly,
  },
  'lib/data/database/dao/market_overview_dao.dart': {
    'getRecentInstitutionalDailyByMarket': _Kind.datesOnly,
  },
  'lib/data/repositories/institutional_repository.dart': {
    'getInstitutionalHistory': _Kind.rawSource,
  },
  'lib/domain/repositories/institutional_repository.dart': {
    'getInstitutionalHistory': _Kind.rawSource,
  },
};

const _daoPath = 'lib/data/database/dao/institutional_dao.dart';

final _zeroFillCall = RegExp(
  r'InstitutionalZeroFill\s*\.\s*(?:forSymbol|byMarket)\s*\(',
);
final _fillNoActivityCall = RegExp(r'\bfillNoActivityDays\s*\(');

/// 方法呼叫：名稱是登記表裡「原始列的來源與宣告」那幾個方法。
RegExp _methodCallPattern(Map<String, Map<String, _Kind>> registry) => RegExp(
  '\\b(?:${{for (final decls in registry.values)
    for (final MapEntry(key: name, value: kind) in decls.entries)
      if (kind == _Kind.rawSource) name}.join('|')})\\s*\\(',
);

final _methodCall = _methodCallPattern(_registry);

final _drift = [
  RegExp(
    r'(?:select|selectOnly|alias)\s*(?:<[^>]*>)?\(\s*(?:\w+\.)*dailyInstitutional\b',
  ),
  RegExp(r'dailyInstitutional\s*\.\s*(?:select|selectOnly|all|count)\('),
  RegExp(
    r'(?:innerJoin|leftOuterJoin|crossJoin)\(\s*(?:\w+\.)*dailyInstitutional\b',
  ),
  RegExp(r'managers\s*\.\s*dailyInstitutional\b'),
];

final _rawSql = RegExp(
  r'(?<!\bDELETE\s+)\b(?:FROM|JOIN)\s+(?:(?:\w+\.)?["`\[]?daily_institutional\b|\$\{\s*(?:\w+\.)*dailyInstitutional\b)',
  caseSensitive: false,
);

// ── 掃描器 ──────────────────────────────────────────────────────────────

/// 同長度的兩種視圖：[noComments] 去掉註解（字串內容保留）；[noStrings] 再去掉
/// 字串內容（插值 `${…}` 整段也去掉，引號留著）。去掉的字元換成空白、換行保留。
/// [error] 不是 null：字串或註解沒有結束。
typedef _Views = ({String noComments, String noStrings, String? error});

sealed class _Frame {}

final class _Code extends _Frame {
  _Code({required this.interpolation});
  final bool interpolation;
  int depth = 0;
}

final class _Str extends _Frame {
  _Str(this.quote, {required this.raw});
  final String quote;
  final bool raw;
}

bool _isIdentChar(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x5F ||
    c == 0x24;

_Views _views(String src) {
  final a = src.codeUnits.toList();
  final b = src.codeUnits.toList();
  void blank(List<int> v, int i) {
    if (v[i] != 0x0A) v[i] = 0x20;
  }

  void blankBoth(int i) {
    blank(a, i);
    blank(b, i);
  }

  _Views done(String? error) => (
    noComments: String.fromCharCodes(a),
    noStrings: String.fromCharCodes(b),
    error: error,
  );

  final stack = <_Frame>[_Code(interpolation: false)];
  bool inString() => stack.any((f) => f is _Str);
  final n = src.length;
  var i = 0;
  while (i < n) {
    final top = stack.last;
    final c = src[i];
    if (top is _Code) {
      if (src.startsWith('//', i)) {
        while (i < n && src[i] != '\n') {
          blankBoth(i++);
        }
        continue;
      }
      if (src.startsWith('/*', i)) {
        var depth = 0;
        while (i < n) {
          if (src.startsWith('/*', i)) {
            depth++;
            blankBoth(i++);
            blankBoth(i++);
          } else if (src.startsWith('*/', i)) {
            depth--;
            blankBoth(i++);
            blankBoth(i++);
            if (depth == 0) break;
          } else {
            blankBoth(i++);
          }
        }
        if (depth != 0) return done('註解沒有結束（offset $i）');
        continue;
      }
      var q = i;
      var raw = false;
      if ((c == 'r' || c == 'R') &&
          i + 1 < n &&
          (src[i + 1] == "'" || src[i + 1] == '"') &&
          (i == 0 || !_isIdentChar(src.codeUnitAt(i - 1)))) {
        raw = true;
        q = i + 1;
      }
      if (src[q] == "'" || src[q] == '"') {
        final ch = src[q];
        final quote = src.startsWith(ch * 3, q) ? ch * 3 : ch;
        final end = q + quote.length;
        if (inString()) {
          for (var k = i; k < end; k++) {
            blank(b, k);
          }
        }
        stack.add(_Str(quote, raw: raw));
        i = end;
        continue;
      }
      if (top.interpolation && c == '{') {
        top.depth++;
      } else if (top.interpolation && c == '}') {
        if (top.depth == 0) {
          stack.removeLast();
          blank(b, i++);
          continue;
        }
        top.depth--;
      }
      if (inString()) blank(b, i);
      i++;
      continue;
    }

    top as _Str;
    if (src.startsWith(top.quote, i)) {
      stack.removeLast();
      if (inString()) {
        for (var k = i; k < i + top.quote.length; k++) {
          blank(b, k);
        }
      }
      i += top.quote.length;
      continue;
    }
    if (!top.raw && c == r'\') {
      blank(b, i++);
      if (i < n) blank(b, i++);
      continue;
    }
    if (!top.raw && c == r'$' && i + 1 < n && src[i + 1] == '{') {
      blank(b, i++);
      blank(b, i++);
      stack.add(_Code(interpolation: true));
      continue;
    }
    if (top.quote.length == 1 && c == '\n') {
      return done('單行字串跨行（offset $i）');
    }
    blank(b, i++);
  }
  return done(stack.length == 1 ? null : '字串沒有結束');
}

/// 大括號平衡、深度不變成負的；有問題時回傳說明。
String? _braceProblem(String noStrings) {
  var depth = 0;
  for (var i = 0; i < noStrings.length; i++) {
    final c = noStrings[i];
    if (c == '{') depth++;
    if (c == '}' && --depth < 0) return 'offset $i 深度變成負的';
  }
  return depth == 0 ? null : '結尾深度 $depth';
}

typedef _Decl = ({String name, int start, int end});

int _matchingBrace(String s, int open) {
  var depth = 0;
  for (var i = open; i < s.length; i++) {
    if (s[i] == '{') depth++;
    if (s[i] == '}' && --depth == 0) return i;
  }
  return s.length - 1;
}

/// 跳過開頭的註解標記（`@x`、`@x.y(...)`）。
int _skipAnnotations(String s, int i, int end) {
  while (true) {
    while (i < end && s[i].trim().isEmpty) {
      i++;
    }
    if (i >= end || s[i] != '@') return i;
    i++;
    while (i < end && (_isIdentChar(s.codeUnitAt(i)) || s[i] == '.')) {
      i++;
    }
    var k = i;
    while (k < end && s[k].trim().isEmpty) {
      k++;
    }
    if (k < end && s[k] == '(') {
      var depth = 0;
      for (; k < end; k++) {
        if (s[k] == '(') depth++;
        if (s[k] == ')' && --depth == 0) break;
      }
      i = k + 1;
    }
  }
}

/// 宣告前面的修飾字：後面接 record 型別時看起來像「識別字(」，不是名稱。
/// 只列可能出現在有命中點的宣告上的（`abstract` 欄位沒有初始值、`var` 後面
/// 不能接型別）。
const _modifiers = {
  'const',
  'covariant',
  'external',
  'final',
  'late',
  'static',
};

/// 宣告名：依文字裡最先出現的那一個決定——括號深度 0 的 `get 識別字`、
/// `識別字 =`（不是 `==`／`=>`）、`識別字(` 或 `識別字<…>(`（`Function(` 不算）。
String _nameOf(String s, int start, int end) {
  var i = _skipAnnotations(s, start, end);
  var paren = 0;
  var brace = 0;
  int skipSpaces(int k) {
    while (k < end && s[k].trim().isEmpty) {
      k++;
    }
    return k;
  }

  while (i < end) {
    final c = s[i];
    if (c == '(' || c == '[') {
      paren++;
    } else if (c == ')' || c == ']') {
      paren--;
    } else if (c == '{') {
      brace++;
    } else if (c == '}') {
      brace--;
    } else if (paren == 0 &&
        brace == 0 &&
        _isIdentChar(s.codeUnitAt(i)) &&
        (i == 0 || !_isIdentChar(s.codeUnitAt(i - 1)))) {
      var j = i;
      while (j < end && _isIdentChar(s.codeUnitAt(j))) {
        j++;
      }
      final word = s.substring(i, j);
      if (_modifiers.contains(word)) {
        i = j;
        continue;
      }
      final k = skipSpaces(j);
      if (word == 'get' && k < end && _isIdentChar(s.codeUnitAt(k))) {
        var e = k;
        while (e < end && _isIdentChar(s.codeUnitAt(e))) {
          e++;
        }
        return s.substring(k, e);
      }
      if (k < end && s[k] == '=') {
        final next = k + 1 < end ? s[k + 1] : '';
        if (next != '=' && next != '>') return word;
      }
      if (word != 'Function' && k < end && s[k] == '(') return word;
      if (word != 'Function' && k < end && s[k] == '<') {
        var depth = 0;
        var e = k;
        for (; e < end; e++) {
          if (s[e] == '<') depth++;
          if (s[e] == '>' && --depth == 0) break;
        }
        final after = skipSpaces(e + 1);
        if (after < end && s[after] == '(') return word;
      }
      i = j;
      continue;
    }
    i++;
  }
  return '(無名)';
}

/// [k] 起（跳過空白）像下一個成員的開頭：識別字（`as`／`is` 是運算式的延續，
/// 不算）、`@`、`(`（record 回傳型別）。到了範圍結尾回傳 false：宣告照樣在範圍
/// 結尾結束。
bool _startsMember(String s, int k, int to) {
  while (k < to && s[k].trim().isEmpty) {
    k++;
  }
  if (k >= to) return false;
  if (s[k] == '@' || s[k] == '(') return true;
  var e = k;
  while (e < to && _isIdentChar(s.codeUnitAt(e))) {
    e++;
  }
  final word = s.substring(k, e);
  return word.isNotEmpty && word != 'as' && word != 'is';
}

/// 最外層宣告：class／mixin／extension／enum 往內一層找成員，其餘是頂層宣告。
List<_Decl> _declarations(String s) {
  final out = <_Decl>[];
  final container = RegExp(r'\b(?:class|mixin|extension|enum)\b');

  void scan(int from, int to, {required bool topLevel}) {
    var i = from;
    while (i < to) {
      while (i < to && (s[i].trim().isEmpty || s[i] == ';')) {
        i++;
      }
      if (i >= to) break;
      final start = i;
      var paren = 0;
      var brace = 0;
      var assigned = false;
      var initializerList = false;
      int? body;
      var end = to;
      for (var j = i; j < to; j++) {
        final c = s[j];
        if (c == '(' || c == '[') {
          paren++;
        } else if (c == ')' || c == ']') {
          paren--;
        } else if (c == '{') {
          if (paren == 0 && brace == 0 && !assigned) {
            final close = _matchingBrace(s, j);
            // 初始化列裡的 map／set literal 或 closure 也是深度 0 的 `{…}`；
            // 配對的 `}` 後面接的不是下一個成員的開頭時，它不是本體
            if (initializerList && !_startsMember(s, close + 1, to)) {
              j = close;
              continue;
            }
            body = j;
            end = close + 1;
            break;
          }
          brace++;
        } else if (c == '}') {
          brace--;
        } else if (c == ';' && paren == 0 && brace == 0) {
          end = j + 1;
          break;
        } else if (c == ':' && paren == 0) {
          // 建構子的初始化列：後面的 `=` 不是欄位初始值
          initializerList = true;
        } else if (c == '=' && paren == 0 && brace == 0 && !initializerList) {
          final next = j + 1 < to ? s[j + 1] : '';
          final prev = j > 0 ? s[j - 1] : '';
          // `==`、`!=`、`<=`、`>=`、運算子宣告 `[]=` 都不是指派
          if (next == '=') {
            j++;
          } else if (next == '>' || !'=!<>]'.contains(prev)) {
            assigned = true;
          }
        }
      }
      final header = s.substring(_skipAnnotations(s, start, end), body ?? end);
      if (topLevel && body != null && container.hasMatch(header)) {
        scan(body + 1, end - 1, topLevel: false);
      } else {
        out.add((name: _nameOf(s, start, end), start: start, end: end));
      }
      i = end;
    }
  }

  scan(0, s.length, topLevel: true);
  return out;
}

String _declAt(List<_Decl> decls, int offset) {
  for (final d in decls) {
    if (d.start <= offset && offset < d.end) return d.name;
  }
  return '(宣告之外)';
}

typedef _Hit = ({int offset, String decl, String text});

/// 一個檔案裡所有命中點，依位置排序。
List<_Hit> _hits(_Views v) {
  final decls = _declarations(v.noStrings);
  final matches = [
    ..._methodCall.allMatches(v.noStrings),
    for (final p in _drift) ...p.allMatches(v.noStrings),
    ..._rawSql.allMatches(v.noComments),
  ]..sort((x, y) => x.start.compareTo(y.start));
  return [
    for (final m in matches)
      (
        offset: m.start,
        decl: _declAt(decls, m.start),
        text: m.group(0)!.replaceAll(RegExp(r'\s+'), ' '),
      ),
  ];
}

/// [declName] 那個宣告（去掉註解與字串之後）有沒有 [call]。
/// 名叫 [declName]、裡面有命中點的宣告，每一個都在自己的範圍裡（去掉註解與
/// 字串之後）有 [call]；一個都沒有時也算沒有。
bool _declCalls(_Views v, String declName, RegExp call) {
  final hits = _hits(v);
  final reading = [
    for (final d in _declarations(v.noStrings))
      if (d.name == declName &&
          hits.any((h) => d.start <= h.offset && h.offset < d.end))
        d,
  ];
  return reading.isNotEmpty &&
      reading.every(
        (d) => call.hasMatch(v.noStrings.substring(d.start, d.end)),
      );
}

// ── 測試 ────────────────────────────────────────────────────────────────

void main() {
  final files = [
    for (final dir in ['lib', 'tool'])
      ...Directory(dir)
          .listSync(recursive: true)
          .whereType<File>()
          .where(
            (f) =>
                f.path.endsWith('.dart') &&
                !f.path.endsWith('.drift.dart') &&
                !f.path.endsWith('.g.dart'),
          ),
  ];
  String pathOf(File f) => f.path.replaceAll(r'\', '/');

  List<String> declsOfHits(String code) {
    final v = _views(code);
    expect(v.error, isNull, reason: code);
    expect(_braceProblem(v.noStrings), isNull, reason: code);
    return [for (final h in _hits(v)) h.decl];
  }

  test('樣式：該命中的都命中、不該命中的不命中', () {
    const hits = [
      // 方法呼叫
      "db.getInstitutionalHistory('2330')",
      'db.getInstitutionalHistoryBatch (symbols)',
      'db.getAllInstitutionalInRange(startDate: d)',
      // Drift
      'select(dailyInstitutional)',
      '_db.select(_db.dailyInstitutional)',
      'selectOnly(dailyInstitutional)',
      "alias(dailyInstitutional, 'di')",
      r'select<$DailyInstitutionalTable, DailyInstitutionalEntry>(dailyInstitutional)',
      'dailyInstitutional.select()',
      'dailyInstitutional.all()',
      'dailyInstitutional.count(where: (t) => t.date.equals(d))',
      'dailyInstitutional.selectOnly()',
      'innerJoin(dailyInstitutional, x)',
      'leftOuterJoin(db.dailyInstitutional, x)',
      'crossJoin(dailyInstitutional)',
      'managers.dailyInstitutional.get()',
      // raw SQL
      "customSelect('SELECT * FROM daily_institutional')",
      "customSelect('SELECT 1 FROM stock_master s JOIN daily_institutional di')",
      "customSelect('SELECT 1 FROM \"daily_institutional\"')",
      "customSelect('SELECT 1 FROM `daily_institutional`')",
      "customSelect('SELECT 1 FROM [daily_institutional]')",
      r"customSelect('SELECT 1 FROM ${dailyInstitutional.actualTableName}')",
      r"customSelect('SELECT 1 FROM ${this.dailyInstitutional.actualTableName}')",
      "customSelect('select 1 from daily_institutional')",
      "customSelect('SELECT 1 FROM main.daily_institutional')",
      "customSelect('''\n  SELECT 1\n  FROM\n    daily_institutional\n''')",
    ];
    for (final code in hits) {
      expect(_hits(_views(code)), isNotEmpty, reason: '漏掉: $code');
    }
    const misses = [
      "customStatement('DELETE FROM daily_institutional WHERE 1')",
      '/// 見 [getInstitutionalHistoryBatch]\nvoid f() {}',
      '// 先 getInstitutionalHistory(symbol) 再補 0\nvoid f() {}',
      "customSelect('SELECT 1 FROM daily_institutional_x')",
      "customSelect('SELECT 1 FROM stock_master WHERE note = 1')",
      'insertInstitutionalData(rows)',
      "log('getInstitutionalHistory(symbol)')",
      "log('select(dailyInstitutional)')",
    ];
    for (final code in misses) {
      expect(_hits(_views(code)), isEmpty, reason: '誤判: $code');
    }
  });

  group('位置：命中點歸到正確的最外層宣告', () {
    test('局部函式', () {
      expect(
        declsOfHits('''
class A {
  Future<void> outer() async {
    Future<void> inner() async {
      await db.getInstitutionalHistory('2330');
    }
    await inner();
  }

  void after() => db.getAllInstitutionalInRange(startDate: d);
}
'''),
        ['outer', 'after'],
      );
    });

    test('頂層 provider', () {
      expect(
        declsOfHits('''
final fooProvider = FutureProvider.autoDispose((ref) async {
  final db = ref.watch(databaseProvider);
  return db.getAllInstitutionalInRange(startDate: d);
});

Future<void> after() async => db.getInstitutionalHistory('2330');
'''),
        ['fooProvider', 'after'],
      );
    });

    test('跨行回傳型別', () {
      expect(
        declsOfHits('''
mixin M {
  Future<Map<String, List<DailyInstitutionalEntry>>>
  getAllInstitutionalInRange({required DateTime startDate}) async {
    final query = select(dailyInstitutional);
    return {};
  }

  Future<int> after() async => (await select(dailyInstitutional).get()).length;
}
'''),
        ['getAllInstitutionalInRange', 'getAllInstitutionalInRange', 'after'],
      );
    });

    test('帶大括號的 record 回傳型別', () {
      expect(
        declsOfHits('''
Future<({int a, String b})> foo() async {
  await db.getInstitutionalHistory('2330');
  return (a: 1, b: '');
}

({int a, int b}) bar() {
  return (a: 1, b: db.getAllInstitutionalInRange(startDate: d).length);
}

void after() => db.getInstitutionalHistory('x');
'''),
        ['foo', 'bar', 'after'],
      );
    });

    test('參數預設值（`=` 在括號裡，不是欄位初始值）', () {
      expect(
        declsOfHits('''
class A {
  Future<void> foo({int days = 30}) async {
    await db.getInstitutionalHistory('2330');
  }

  Future<void> bar([int limit = 5]) async {
    await db.getAllInstitutionalInRange(startDate: d);
  }

  void after() => db.getInstitutionalHistory('x');
}
'''),
        ['foo', 'bar', 'after'],
      );
    });

    test('字串裡含 MAX( 的 SQL', () {
      expect(
        declsOfHits('''
class A {
  Future<int> foo() async {
    final row = await customSelect("""
      SELECT MAX(date) AS d
      FROM daily_institutional
    """).getSingle();
    return row.read<int>('d');
  }

  void after() => db.getInstitutionalHistory('x');
}
'''),
        ['foo', 'after'],
      );
    });

    test('插值裡再套引號', () {
      expect(
        declsOfHits(r'''
class A {
  String fmt(bool isBuy, String x, Map<String, String> m) =>
      '${isBuy ? '+' : '-'}$x${m['{']}';

  void after() => db.getInstitutionalHistory('x');
}
'''),
        ['after'],
      );
    });

    test('含大括號的 raw string', () {
      expect(
        declsOfHits(r'''
class A {
  final open = r'${';
  final close = r'}\';

  void after() => db.getInstitutionalHistory('x');
}
'''),
        ['after'],
      );
    });

    test('命中點在以 ; 結尾的抽象宣告上', () {
      expect(
        declsOfHits('''
abstract class R {
  Future<List<DailyInstitutionalEntry>> getInstitutionalHistory(
    String symbol, {
    DateTime? startDate,
  });

  Future<void> after() async => db.getAllInstitutionalInRange(startDate: d);
}
'''),
        ['getInstitutionalHistory', 'after'],
      );
    });

    test('getter', () {
      expect(
        declsOfHits('''
class A {
  Future<Map<String, List<DailyInstitutionalEntry>>> get foo =>
      ref.read(db).getAllInstitutionalInRange(startDate: d);

  void after() => db.getInstitutionalHistory('x');
}
'''),
        ['foo', 'after'],
      );
    });

    test('欄位初始值（前面有帶參數的註解標記）', () {
      expect(
        declsOfHits('''
class A {
  @Deprecated('x')
  late final x = foo(db.getAllInstitutionalInRange(startDate: d));

  void after() => db.getInstitutionalHistory('x');
}
'''),
        ['x', 'after'],
      );
    });

    test('回傳型別是函式型別', () {
      expect(
        declsOfHits('''
class A {
  void Function(String) makeLoader() {
    return (s) => db.getInstitutionalHistory(s);
  }

  void after() => db.getAllInstitutionalInRange(startDate: d);
}
'''),
        ['makeLoader', 'after'],
      );
    });

    test('建構子有初始化列與本體', () {
      expect(
        declsOfHits('''
class Foo {
  Foo(this.db) : _x = 1 {
    init();
  }

  Future<void> loadA() async {
    await db.getInstitutionalHistory('2330');
  }

  Foo.cached(this.db) : _x = 2, _cache = {} {
    db.getAllInstitutionalInRange(startDate: d);
  }

  (int, int) pair() => (db.getInstitutionalHistory('y').length, 0);

  Foo.warm(this.db) : _x = 3 {
    init();
  }

  @override
  String toString() => db.getInstitutionalHistory('z').toString();

  Foo.lazy(this.db) : _x = 4, _cache = {}, _f = db.getInstitutionalHistory('x');

  final int _x;
}
'''),
        ['loadA', 'cached', 'pair', 'toString', 'lazy'],
      );
    });

    test('初始化列的 {…} 後面接 as／is', () {
      expect(
        declsOfHits('''
class G {
  G(this.db) : _m = <String, int>{} as Map<String, int> {
    db.getInstitutionalHistory('x');
  }

  G.b(this.db)
    : _s = {1} is Set<int>,
      _f = db.getAllInstitutionalInRange(startDate: d);
}
'''),
        ['G', 'b'],
      );
    });

    test('extension 與 enum 的成員', () {
      expect(
        declsOfHits('''
extension X on AppDatabase {
  Future<void> a() async => getInstitutionalHistory('x');
}

enum E {
  one;

  Future<void> b(AppDatabase db) async =>
      db.getAllInstitutionalInRange(startDate: d);
}
'''),
        ['a', 'b'],
      );
    });

    test('區塊本體的運算子宣告', () {
      expect(
        declsOfHits('''
class P {
  @override
  bool operator ==(Object other) {
    return other is P;
  }

  void a() {
    db.getInstitutionalHistory('a');
  }

  bool operator >=(P other) {
    return true;
  }

  void b() {
    db.getInstitutionalHistory('b');
  }

  void operator []=(int i, int v) {
    _v[i] = v;
  }

  void c() {
    db.getInstitutionalHistory('c');
  }

  void after() => db.getInstitutionalHistory('x');
}
'''),
        ['a', 'b', 'c', 'after'],
      );
    });

    test('插值裡的 closure 與引號', () {
      expect(
        declsOfHits(r'''
class S {
  String f(List<int> xs) => '${xs.map((x) { return x; }).join("'")}';

  void after() => db.getInstitutionalHistory('x');
}
'''),
        ['after'],
      );
    });

    test('檔案最後是帶具名參數註解標記的 mixin', () {
      expect(
        declsOfHits('''
@DriftAccessor(tables: [DailyInstitutional])
mixin InstitutionalDaoMixin on DatabaseAccessor<AppDatabase> {
  Future<void> load() async {
    await select(dailyInstitutional).get();
  }
}
'''),
        ['load'],
      );
    });

    test('修飾字後面接 record 型別', () {
      expect(
        declsOfHits('''
class C {
  static (int, int) a() => (db.getInstitutionalHistory('x').length, 0);

  static ({int n}) b() =>
      (n: db.getAllInstitutionalInRange(startDate: d).length);

  late final ({int n}) rec = (n: db.getInstitutionalHistory('y').length);

  static ({int n}) get snap => (n: db.getInstitutionalHistory('z').length);

  static const (String, int) q = ('SELECT 1 FROM daily_institutional', 0);

  late (int, int) lt = (db.getInstitutionalHistory('l').length, 0);

  covariant (int, int) cov = (db.getInstitutionalHistory('c').length, 0);

  external (int, int) getInstitutionalHistory(String symbol);
}
'''),
        ['a', 'b', 'rec', 'snap', 'q', 'lt', 'cov', 'getInstitutionalHistory'],
      );
    });

    test('泛型方法', () {
      expect(
        declsOfHits('''
class A {
  Future<T> foo<T>(T Function(List<DailyInstitutionalEntry>) f) async =>
      f(await db.getInstitutionalHistory('x'));

  void after() => db.getAllInstitutionalInRange(startDate: d);
}
'''),
        ['foo', 'after'],
      );
    });
  });

  test('方法呼叫的名稱從整張登記表的原始列來源收', () {
    final pattern = _methodCallPattern({
      _daoPath: {'getInstitutionalHistory': _Kind.rawSource},
      'lib/data/database/dao/other_dao.dart': {
        'getInstitutionalRowsProbe': _Kind.rawSource,
      },
      'lib/presentation/providers/x_provider.dart': {
        'loadSomething': _Kind.zeroFill,
      },
    });
    expect(pattern.hasMatch("db.getInstitutionalHistory('x')"), isTrue);
    expect(pattern.hasMatch('db.getInstitutionalRowsProbe()'), isTrue);
    expect(pattern.hasMatch('loadSomething()'), isFalse);
  });

  test('另外檢查要在讀資料的那個宣告裡呼叫', () {
    final sibling = _views('''
class L {
  Future<void> loadBatchData() async {
    final raw = await _db.getInstitutionalHistoryBatch(symbols);
  }

  void helper() => BatchDataBuilder.fillNoActivityDays(x);
}
''');
    expect(_declCalls(sibling, 'loadBatchData', _fillNoActivityCall), isFalse);
    // helper 有呼叫但沒讀資料：沒有讀資料的宣告就不算
    expect(_declCalls(sibling, 'helper', _fillNoActivityCall), isFalse);

    final sameName = _views('''
class A {
  Future<void> _load() async {
    final raw = await _db.getInstitutionalHistory('x');
    InstitutionalZeroFill.forSymbol(raw, tradingDays: d);
  }
}

class B {
  Future<void> _load() async {
    final raw = await _db.getInstitutionalHistory('y');
  }
}
''');
    expect(_declCalls(sameName, '_load', _zeroFillCall), isFalse);

    // 同名但沒讀資料的宣告不用呼叫
    final sameNameNotReading = _views('''
class A {
  Future<void> _load() async {
    final raw = await _db.getInstitutionalHistory('x');
    InstitutionalZeroFill.forSymbol(raw, tradingDays: d);
  }
}

class B {
  Future<void> _load() async => prices.clear();
}
''');
    expect(_declCalls(sameNameNotReading, '_load', _zeroFillCall), isTrue);
  });

  test('另外檢查只認程式碼裡的呼叫，不認註解與字串', () {
    final onlyMentioned = _views('''
class L {
  Future<void> loadBatchData() async {
    final raw = await _db.getInstitutionalHistoryBatch(symbols);
    // 讓 streak 自然中斷（見 fillNoActivityDays(map)）
    final note = 'InstitutionalZeroFill.forSymbol(rows)';
  }
}
''');
    expect(
      _declCalls(onlyMentioned, 'loadBatchData', _fillNoActivityCall),
      isFalse,
    );
    expect(_declCalls(onlyMentioned, 'loadBatchData', _zeroFillCall), isFalse);

    final called = _views('''
class L {
  Future<void> loadBatchData() async {
    final raw = await _db.getInstitutionalHistoryBatch(symbols);
    final map = BatchDataBuilder.fillNoActivityDays(raw);
    final rows = InstitutionalZeroFill.forSymbol(raw, tradingDays: d);
  }
}
''');
    expect(_declCalls(called, 'loadBatchData', _fillNoActivityCall), isTrue);
    expect(_declCalls(called, 'loadBatchData', _zeroFillCall), isTrue);
  });

  test('自我檢查：每個檔案的字串與註解都有結束、大括號平衡', () {
    expect(files.length, greaterThan(100), reason: 'sanity floor：要真的掃到 lib');
    final problems = <String>[
      for (final f in files)
        if (_views(f.readAsStringSync()) case final v
            when v.error != null || _braceProblem(v.noStrings) != null)
          '${pathOf(f)}: ${v.error ?? _braceProblem(v.noStrings)}',
    ];
    expect(problems, isEmpty);
  });

  test('🚨 讀 daily_institutional 的地方都已登記分類，登記的也都還在', () {
    expect(files.length, greaterThan(100), reason: 'sanity floor：要真的掃到 lib');
    final unregistered = <String>[];
    final seen = <String, Set<String>>{};
    for (final f in files) {
      final path = pathOf(f);
      for (final h in _hits(_views(f.readAsStringSync()))) {
        if (_registry[path]?.containsKey(h.decl) ?? false) {
          (seen[path] ??= {}).add(h.decl);
        } else {
          unregistered.add('$path ${h.decl}: ${h.text}');
        }
      }
    }
    final stale = [
      for (final MapEntry(key: path, value: decls) in _registry.entries)
        for (final decl in decls.keys)
          if (!(seen[path]?.contains(decl) ?? false)) '$path $decl',
    ];
    expect(unregistered, isEmpty, reason: '新的讀取點：先決定分類、該不該補 0，再登記');
    expect(stale, isEmpty, reason: '登記了但掃不到：登記表過期');
  });

  test('補零類與評分類的讀取端都有呼叫補零函式', () {
    final missing = <String>[];
    for (final MapEntry(key: path, value: decls) in _registry.entries) {
      final v = _views(File(path).readAsStringSync());
      for (final MapEntry(key: decl, value: kind) in decls.entries) {
        final ok = switch (kind) {
          _Kind.zeroFill => _declCalls(v, decl, _zeroFillCall),
          _Kind.scoring => _declCalls(v, decl, _fillNoActivityCall),
          _Kind.replay => _fillNoActivityCall.hasMatch(v.noStrings),
          _ => true,
        };
        if (!ok) missing.add('$path $decl（${kind.name}）');
      }
    }
    expect(missing, isEmpty);
  });
}
