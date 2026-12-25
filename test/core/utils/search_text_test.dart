import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/search_text.dart';

void main() {
  for (final (typed, expected) in [
    ('２３３０', '2330'),
    ('００９８１Ａ', '00981a'),
    ('－ＫＹ＊', '-ky*'),
    ('！～', '!~'),
    ('元大　５０', '元大 50'),
    ('　2330 ', '2330'),
    ('台積電', '台積電'),
    ('、。「」｡￥', '、。「」｡￥'),
  ]) {
    test('「$typed」→「$expected」', () {
      expect(SearchText.normalize(typed), expected);
    });
  }
}
