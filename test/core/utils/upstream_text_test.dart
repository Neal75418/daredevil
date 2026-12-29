import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/cjk_radical_equivalents.dart';
import 'package:daredevil/core/utils/upstream_text.dart';

/// 部首字元跟一般漢字長得一樣，原始碼裡一律用碼位寫，免得看不出差別。
String _char(int codePoint) => String.fromCharCode(codePoint);

void main() {
  group('UpstreamText.clean：字元參照', () {
    test('十進位的解成字', () {
      expect(
        UpstreamText.clean('15樓(&#29319;亞會議中心AA+BB會議室)'),
        '15樓(犇亞會議中心AA+BB會議室)',
      );
    });

    test('前面補零的也解', () {
      expect(
        UpstreamText.clean('穆迪(Moody&#039;s Ratings)'),
        "穆迪(Moody's Ratings)",
      );
    });

    test('十六進位的解成字，x 大小寫都收', () {
      expect(UpstreamText.clean('&#x7287;亞'), '犇亞');
      expect(UpstreamText.clean('&#X7287;亞'), '犇亞');
    });

    test('基本平面以外的字', () {
      expect(UpstreamText.clean('&#131072;'), _char(0x20000));
    });

    test('使用者造字區的碼照樣解開', () {
      expect(UpstreamText.clean('王&#59867;明'), '王${_char(0xE9DB)}明');
    });

    test('具名的只解 amp、lt、gt、quot、nbsp', () {
      expect(UpstreamText.clean('FSK L&amp;S'), 'FSK L&S');
      expect(UpstreamText.clean('&lt;b&gt;&quot;A&quot;&nbsp;B'), '<b>"A" B');
      expect(
        UpstreamText.clean('&copy; &hearts; &apos;'),
        '&copy; &hearts; &apos;',
      );
    });

    test('編了兩次的解到底', () {
      expect(UpstreamText.clean('期元大S&amp;amp;P黃金正2'), '期元大S&P黃金正2');
      expect(UpstreamText.clean('&amp;#29319;亞'), '犇亞');
    });

    test('最多解三輪', () {
      expect(UpstreamText.clean('&amp;amp;amp;amp;'), '&amp;');
    });

    test('不是字元參照的 & 不動', () {
      for (final text in [
        'AT&T; 3&4',
        '&#;',
        '&#abc;',
        '&#x;',
        '&#xZZ;',
        'A & B;',
      ]) {
        expect(UpstreamText.clean(text), text, reason: text);
      }
    });

    test('不成字的碼不動', () {
      for (final text in [
        '&#0;',
        '&#9;',
        '&#31;',
        '&#127;',
        '&#159;',
        '&#55296;',
        '&#57343;',
        '&#1114112;',
        '&#x110000;',
      ]) {
        expect(UpstreamText.clean(text), text, reason: text);
      }
    });

    test('範圍的兩端解得開', () {
      expect(UpstreamText.clean('&#32;'), ' ');
      expect(UpstreamText.clean('&#126;'), '~');
      expect(UpstreamText.clean('&#160;'), _char(0xA0));
      expect(UpstreamText.clean('&#55295;'), _char(0xD7FF));
      expect(UpstreamText.clean('&#57344;'), _char(0xE000));
      expect(UpstreamText.clean('&#1114111;'), _char(0x10FFFF));
    });
  });

  group('UpstreamText.clean：部首字元', () {
    test('寫成字元參照的部首換成一般的字', () {
      expect(
        UpstreamText.clean('台中市&#11972;屯區&#12079;業區三&#12055;九路51號'),
        '台中市西屯區工業區三十九路51號',
      );
    });

    test('直接出現的部首字元也換', () {
      expect(UpstreamText.clean('${_char(0x2FBC)}雄市苓雅區'), '高雄市苓雅區');
      expect(
        UpstreamText.clean('12${_char(0x2F49)}30${_char(0x2F47)}'),
        '12月30日',
      );
    });

    test('兩個區段頭尾的部首都換得到', () {
      expect(UpstreamText.clean(_char(0x2E81)), _char(0x5382));
      expect(UpstreamText.clean(_char(0x2EF3)), _char(0x9F9F));
      expect(UpstreamText.clean(_char(0x2F00)), '一');
      expect(UpstreamText.clean(_char(0x2FD5)), '龠');
    });

    test('對應到基本平面以外的字也換得對', () {
      expect(cjkRadicalEquivalents[0x2E87], 0x20628);
      expect(UpstreamText.clean('A${_char(0x2E87)}B'), 'A${_char(0x20628)}B');
    });

    test('沒有對應的部首補充字元不動', () {
      expect(cjkRadicalEquivalents.containsKey(0x2E80), isFalse);
      expect(UpstreamText.clean(_char(0x2E80)), _char(0x2E80));
    });

    test('沒有字元參照也沒有部首的字串原樣回傳', () {
      const text = '台北市松山區復興北路99號15樓 | 改選董監事';
      expect(identical(UpstreamText.clean(text), text), isTrue);
    });
  });

  group('部首對照表', () {
    test('康熙部首 214 個都有', () {
      for (var codePoint = 0x2F00; codePoint <= 0x2FD5; codePoint++) {
        expect(
          cjkRadicalEquivalents.containsKey(codePoint),
          isTrue,
          reason: codePoint.toRadixString(16),
        );
      }
    });

    test('只收部首補充與康熙部首，換出來的不再是部首', () {
      for (final entry in cjkRadicalEquivalents.entries) {
        final key = entry.key;
        expect(
          (key >= 0x2E80 && key <= 0x2EF3) || (key >= 0x2F00 && key <= 0x2FD5),
          isTrue,
          reason: key.toRadixString(16),
        );
        expect(
          entry.value < 0x2E80 || entry.value > 0x2FDF,
          isTrue,
          reason: key.toRadixString(16),
        );
      }
    });

    // 對照表是從 Unicode 的資料檔產生的；手改或重新產生後內容不同，這裡會紅
    test('內容跟產生時一樣', () {
      var checksum = 0;
      for (final entry in cjkRadicalEquivalents.entries) {
        checksum = (checksum * 31 + entry.key * 131 + entry.value) % 1000000007;
      }
      expect(cjkRadicalEquivalents, hasLength(328));
      expect(checksum, 830567773);
    });

    test('抽幾個對照', () {
      expect(_char(cjkRadicalEquivalents[0x2F00]!), '一');
      expect(_char(cjkRadicalEquivalents[0x2F2D]!), '山');
      expect(_char(cjkRadicalEquivalents[0x2F45]!), '方');
      expect(_char(cjkRadicalEquivalents[0x2FD5]!), '龠');
      expect(_char(cjkRadicalEquivalents[0x2EC4]!), '西');
    });
  });
}
