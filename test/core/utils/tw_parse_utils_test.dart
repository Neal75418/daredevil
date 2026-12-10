import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/tw_parse_utils.dart';
import 'package:daredevil/core/utils/device_time.dart';

void main() {
  group('TwParseUtils', () {
    group('parseFormattedDouble', () {
      test('parses integer string', () {
        expect(TwParseUtils.parseFormattedDouble('1234'), 1234.0);
      });

      test('parses decimal string', () {
        expect(TwParseUtils.parseFormattedDouble('123.45'), 123.45);
      });

      test('parses comma-formatted string', () {
        expect(TwParseUtils.parseFormattedDouble('1,234,567'), 1234567.0);
      });

      test('parses comma-formatted decimal', () {
        expect(TwParseUtils.parseFormattedDouble('1,234.56'), 1234.56);
      });

      test('parses negative number', () {
        expect(TwParseUtils.parseFormattedDouble('-100.5'), -100.5);
      });

      test('returns null for null', () {
        expect(TwParseUtils.parseFormattedDouble(null), isNull);
      });

      test('returns null for empty string', () {
        expect(TwParseUtils.parseFormattedDouble(''), isNull);
      });

      test('returns null for "--"', () {
        expect(TwParseUtils.parseFormattedDouble('--'), isNull);
      });

      test('returns null for "X"', () {
        expect(TwParseUtils.parseFormattedDouble('X'), isNull);
      });

      test('returns null for "---"', () {
        expect(TwParseUtils.parseFormattedDouble('---'), isNull);
      });

      test('handles whitespace', () {
        expect(TwParseUtils.parseFormattedDouble('  100  '), 100.0);
      });

      test('parses integer value directly', () {
        expect(TwParseUtils.parseFormattedDouble(42), 42.0);
      });

      test('parses double value directly', () {
        expect(TwParseUtils.parseFormattedDouble(3.14), 3.14);
      });
    });

    group('parsePrice(2026-07-30 零價 sentinel)', () {
      // TWSE 端點對「無成交」的表達不一致:MI_INDEX 用 '--'、
      // STOCK_DAY_ALL(CSV/JSON)用 '0.00'。台股價格下限 0.01,0 不可能
      // 是真值——一律視為無價(null),否則 0 會污染 52 週窗與漲跌計算
      // (實例:1472 於 2026-07-30 全日僅零股成交,close 0 → 顯示 -100%)。
      test('正常價格照常解析', () {
        expect(TwParseUtils.parsePrice('89.00'), 89.0);
        expect(TwParseUtils.parsePrice('2,205.00'), 2205.0);
      });

      test('0 與 0.00 視為無價 → null', () {
        expect(TwParseUtils.parsePrice('0.00'), isNull);
        expect(TwParseUtils.parsePrice('0'), isNull);
        expect(TwParseUtils.parsePrice(0), isNull);
        expect(TwParseUtils.parsePrice(0.0), isNull);
      });

      test('沿用 parseFormattedDouble 的無值記號', () {
        expect(TwParseUtils.parsePrice('--'), isNull);
        expect(TwParseUtils.parsePrice('X'), isNull);
        expect(TwParseUtils.parsePrice(null), isNull);
        expect(TwParseUtils.parsePrice(''), isNull);
      });
    });

    group('parseAdDate', () {
      test('parses valid YYYYMMDD date', () {
        final result = TwParseUtils.parseAdDate('20260121');

        expect(result.year, 2026);
        expect(result.month, 1);
        expect(result.day, 21);
      });

      test('parses end of month date', () {
        final result = TwParseUtils.parseAdDate('20251231');

        expect(result.year, 2025);
        expect(result.month, 12);
        expect(result.day, 31);
      });

      test('returns today for invalid length', () {
        final before = DeviceTime.now();
        final result = TwParseUtils.parseAdDate('2026');
        final after = DeviceTime.now();

        // 防止午夜跨日：result 應在 before ~ after 的日期範圍內
        expect(result.year, before.year);
        expect(result.day == before.day || result.day == after.day, isTrue);
      });

      test('returns today for empty string', () {
        final before = DeviceTime.now();
        final result = TwParseUtils.parseAdDate('');

        expect(result.year, before.year);
      });

      test('rejects implausibly early year (e.g. 0000-12-18 junk)', () {
        // 曾因 API 髒資料寫入 0000-12-18 等錯誤年份，現應回退到今日
        final before = DeviceTime.now();
        final result = TwParseUtils.parseAdDate('00001218');

        expect(result.year, before.year);
        expect(result.year, isNot(0));
      });

      test('rejects out-of-range month', () {
        final before = DeviceTime.now();
        final result = TwParseUtils.parseAdDate('20261318'); // month 13

        expect(result.year, before.year);
      });

      test('rejects normalized invalid day (e.g. 02/30)', () {
        // 2/30 會被 DateTime 正規化為 3/2，視為無效 → 回退今日。
        // 不能寫成「月份不是 3」：今天在三月時回退的今日就是 3 月，每年三月必紅
        final before = DeviceTime.now();
        final result = TwParseUtils.parseAdDate('20260230');
        final after = DeviceTime.now();

        expect(result, isNot(DateTime(2026, 3, 2)));
        expect(
          result,
          anyOf(DateContext.normalize(before), DateContext.normalize(after)),
        );
      });
    });

    group('parseSlashRocDate', () {
      test('parses valid ROC date "114/01/24"', () {
        final result = TwParseUtils.parseSlashRocDate('114/01/24');

        expect(result, isNotNull);
        expect(result!.year, 2025);
        expect(result.month, 1);
        expect(result.day, 24);
      });

      test('parses ROC year 115', () {
        final result = TwParseUtils.parseSlashRocDate('115/06/15');

        expect(result, isNotNull);
        expect(result!.year, 2026);
        expect(result.month, 6);
        expect(result.day, 15);
      });

      test('returns null for invalid format', () {
        expect(TwParseUtils.parseSlashRocDate('2025-01-24'), isNull);
      });

      test('returns null for invalid month', () {
        expect(TwParseUtils.parseSlashRocDate('114/13/01'), isNull);
      });

      test('returns null for invalid day (Feb 30)', () {
        expect(TwParseUtils.parseSlashRocDate('114/02/30'), isNull);
      });

      test('returns null for zero month', () {
        expect(TwParseUtils.parseSlashRocDate('114/00/01'), isNull);
      });

      test('returns null for non-numeric parts', () {
        expect(TwParseUtils.parseSlashRocDate('abc/01/01'), isNull);
      });
    });

    group('parseCompactRocDate', () {
      test('parses valid compact ROC date "1140124"', () {
        final result = TwParseUtils.parseCompactRocDate('1140124');

        expect(result, isNotNull);
        expect(result!.year, 2025);
        expect(result.month, 1);
        expect(result.day, 24);
      });

      test('parses "1150615"', () {
        final result = TwParseUtils.parseCompactRocDate('1150615');

        expect(result, isNotNull);
        expect(result!.year, 2026);
        expect(result.month, 6);
        expect(result.day, 15);
      });

      test('returns null for null', () {
        expect(TwParseUtils.parseCompactRocDate(null), isNull);
      });

      test('returns null for too short string', () {
        expect(TwParseUtils.parseCompactRocDate('11401'), isNull);
      });

      test('returns null for invalid date (Feb 30)', () {
        expect(TwParseUtils.parseCompactRocDate('1140230'), isNull);
      });

      test('returns null for invalid month', () {
        expect(TwParseUtils.parseCompactRocDate('1141301'), isNull);
      });
    });

    group('parseCompactRocYearMonth（董監持股的資料年月 yyyMM）', () {
      test('民國 yyyMM 轉成西元年月', () {
        expect(TwParseUtils.parseCompactRocYearMonth('11510'), (
          year: 2026,
          month: 10,
        ));
        expect(TwParseUtils.parseCompactRocYearMonth('11501'), (
          year: 2026,
          month: 1,
        ));
        // 比出表晚的資料年月也照解析，由 aggregator 判斷要不要跳過
        expect(TwParseUtils.parseCompactRocYearMonth('11601'), (
          year: 2027,
          month: 1,
        ));
      });

      for (final bad in const [
        null,
        '',
        '1151',
        '115100',
        '11513',
        '11500',
        'abcde',
        '00010',
      ]) {
        test('解析不到回 null：$bad', () {
          expect(TwParseUtils.parseCompactRocYearMonth(bad), isNull);
        });
      }
    });

    group('parseRocDateWithUnits（TWT49U「114年03月18日」）', () {
      test('解析帶年月日單位的民國日期', () {
        expect(
          TwParseUtils.parseRocDateWithUnits('114年03月18日'),
          DateTime(2025, 3, 18),
        );
      });

      test('前後空白可容忍', () {
        expect(
          TwParseUtils.parseRocDateWithUnits(' 110年01月13日 '),
          DateTime(2021, 1, 13),
        );
      });

      test('月日越界（2/30）回 null，不被 DateTime 正規化成 3/2', () {
        expect(TwParseUtils.parseRocDateWithUnits('114年02月30日'), isNull);
      });

      test('其他格式與空值回 null', () {
        expect(TwParseUtils.parseRocDateWithUnits('114/03/18'), isNull);
        expect(TwParseUtils.parseRocDateWithUnits('1140318'), isNull);
        expect(TwParseUtils.parseRocDateWithUnits(''), isNull);
        expect(TwParseUtils.parseRocDateWithUnits(null), isNull);
      });
    });

    group('toRocDateString', () {
      test('converts AD to ROC format', () {
        final result = TwParseUtils.toRocDateString(DateTime(2025, 1, 24));

        expect(result, '114/01/24');
      });

      test('converts year 2026', () {
        final result = TwParseUtils.toRocDateString(DateTime(2026, 12, 31));

        expect(result, '115/12/31');
      });

      test('pads single-digit month and day', () {
        final result = TwParseUtils.toRocDateString(DateTime(2025, 3, 5));

        expect(result, '114/03/05');
      });
    });

    group('formatDateYmd', () {
      test('formats date as YYYY-MM-DD', () {
        expect(TwParseUtils.formatDateYmd(DateTime(2025, 6, 15)), '2025-06-15');
      });

      test('pads single digits', () {
        expect(TwParseUtils.formatDateYmd(DateTime(2025, 1, 5)), '2025-01-05');
      });
    });

    group('formatDateCompact', () {
      test('formats date as YYYYMMDD', () {
        expect(
          TwParseUtils.formatDateCompact(DateTime(2025, 6, 15)),
          '20250615',
        );
      });

      test('pads single digits', () {
        expect(
          TwParseUtils.formatDateCompact(DateTime(2025, 1, 5)),
          '20250105',
        );
      });
    });

    group('formatDateSlash', () {
      test('formats date as YYYY/MM/DD', () {
        expect(
          TwParseUtils.formatDateSlash(DateTime(2025, 6, 15)),
          '2025/06/15',
        );
      });

      test('pads single digits', () {
        expect(
          TwParseUtils.formatDateSlash(DateTime(2026, 7, 9)),
          '2026/07/09',
        );
      });
    });

    group('round-trip conversions', () {
      test('parseSlashRocDate → toRocDateString preserves date', () {
        const rocStr = '114/06/15';
        final parsed = TwParseUtils.parseSlashRocDate(rocStr);
        final formatted = TwParseUtils.toRocDateString(parsed!);

        expect(formatted, rocStr);
      });

      test('parseAdDate → formatDateCompact preserves date', () {
        const adStr = '20250615';
        final parsed = TwParseUtils.parseAdDate(adStr);
        final formatted = TwParseUtils.formatDateCompact(parsed);

        expect(formatted, adStr);
      });
    });
  });

  group('parseFormattedInt(2026-08-15 稽核:19 處土製解析只有 2 處 trim)', () {
    test('千分位、空白、哨兵一併處理', () {
      expect(TwParseUtils.parseFormattedInt('1,234'), 1234);
      expect(TwParseUtils.parseFormattedInt(' 5,678 '), 5678);
      expect(TwParseUtils.parseFormattedInt('--'), isNull);
      expect(TwParseUtils.parseFormattedInt('X'), isNull);
      expect(TwParseUtils.parseFormattedInt('---'), isNull);
      expect(TwParseUtils.parseFormattedInt(''), isNull);
      expect(TwParseUtils.parseFormattedInt(null), isNull);
    });

    test('🚨 帶空白的數字:土製版會 parse 失敗落 0,canonical 正確解析', () {
      // 這是下沉的實質價值——19 處中 17 處沒 trim
      expect(TwParseUtils.parseFormattedInt(' 1,000'), 1000);
      expect(TwParseUtils.parseFormattedDouble('  12.5  '), 12.5);
    });

    test('0 仍是合法值(不與缺值混淆)', () {
      expect(TwParseUtils.parseFormattedInt('0'), 0);
      expect(TwParseUtils.parseFormattedDouble('0.00'), 0.0);
    });
  });

  group('parseAdDateOrNull（嚴格版）', () {
    test('合法 YYYYMMDD → 本地午夜', () {
      expect(TwParseUtils.parseAdDateOrNull('20260821'), DateTime(2026, 8, 21));
    });

    // 🚨 這些若回退成今天，上櫃當沖會把最新資料寫成錯誤日期且毫無訊號。
    // parseAdDate 的既有測試斷言「回今天」，因此無法區分「內部回 null 再由
    // 外層 fallback」與「內部直接回今天」——那個 mutation 能存活整套測試。
    for (final bad in <String?>[
      null,
      '',
      '2026',
      '2026082',
      '202608211',
      'abcdefgh',
      '00001218', // 年份過早（實戰髒資料）
      '20260230', // 2/30 會被正規化成 3/2
      '20261318', // 月份越界
      '20260832', // 日期越界
    ]) {
      test('🚨 無效輸入 ${bad ?? "null"} → null，不得回退成今天', () {
        expect(TwParseUtils.parseAdDateOrNull(bad), isNull);
      });
    }
  });
}
