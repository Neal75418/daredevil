import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/domain/services/market_status.dart';

void main() {
  // 2026-12-09 是週三、交易日；12/11 週五；12/25 週五休市
  group('交易日', () {
    test('開盤前：距開盤的分鐘數', () {
      expect(
        MarketStatus.at(DateTime(2026, 12, 9, 8)),
        const MarketStatus.preOpen(minutesLeft: 60),
      );
      expect(
        MarketStatus.at(DateTime(2026, 12, 9)),
        const MarketStatus.preOpen(minutesLeft: 540),
      );
    });

    test('剩不到一分鐘時進位成 1 分，不顯示 0 分', () {
      expect(
        MarketStatus.at(DateTime(2026, 12, 9, 8, 59, 30)),
        const MarketStatus.preOpen(minutesLeft: 1),
      );
      expect(
        MarketStatus.at(DateTime(2026, 12, 9, 13, 29, 59, 999)),
        const MarketStatus.open(minutesLeft: 1),
      );
    });

    test('剛好整分鐘時不多算一分鐘', () {
      expect(
        MarketStatus.at(DateTime(2026, 12, 9, 8, 59)),
        const MarketStatus.preOpen(minutesLeft: 1),
      );
      expect(
        MarketStatus.at(DateTime(2026, 12, 9, 12, 30)),
        const MarketStatus.open(minutesLeft: 60),
      );
    });

    test('09:00 起是盤中，距收盤 4 小時 30 分', () {
      expect(
        MarketStatus.at(DateTime(2026, 12, 9, 9)),
        const MarketStatus.open(minutesLeft: 270),
      );
    });

    test('13:30 起是已收盤，下個交易日是明天', () {
      expect(
        MarketStatus.at(DateTime(2026, 12, 9, 13, 30)),
        MarketStatus.afterClose(nextTradingDay: DateTime(2026, 12, 10)),
      );
      expect(
        MarketStatus.at(DateTime(2026, 12, 9, 23, 59, 59)),
        MarketStatus.afterClose(nextTradingDay: DateTime(2026, 12, 10)),
      );
    });

    test('週五收盤後，下個交易日跳過週末', () {
      expect(
        MarketStatus.at(DateTime(2026, 12, 11, 14)),
        MarketStatus.afterClose(nextTradingDay: DateTime(2026, 12, 14)),
      );
    });

    test('連假前收盤後，下個交易日跳過整段連假（2026 春節封關 2/11）', () {
      expect(
        MarketStatus.at(DateTime(2026, 2, 11, 14)),
        MarketStatus.afterClose(nextTradingDay: DateTime(2026, 2, 23)),
      );
    });
  });

  test('裝置時區當天切換日光節約時，跳躍前後的倒數都照時鐘上的欄位算', () {
    // 「現在」是台灣時間的欄位放在裝置時區（見 SystemClock）。以絕對時間相加
    // 或相減時，裝置時區當天的時間跳躍會算進去。只有在那種時區跑才抓得到：
    // CI 另外用 TZ=Asia/Jerusalem 跑這個檔（2027-03-26 週五 02:00 跳到 03:00）。
    // 01:30 在跳躍前、開盤在跳躍後；08:00、12:00 與開盤、收盤都在跳躍後，
    // 但當天午夜在跳躍前
    if (Platform.environment['MARKET_STATUS_EXPECT_DST'] == '1') {
      // 時區資料沒生效（退回 UTC）、或換成那天不跳的時區時，下面的斷言就等於
      // 沒在測
      expect(
        DateTime(2027, 3, 26, 1, 30).timeZoneOffset,
        isNot(DateTime(2027, 3, 26, 8).timeZoneOffset),
        reason: '裝置時區在 2027-03-26 沒有跳躍',
      );
    }
    expect(
      MarketStatus.at(DateTime(2027, 3, 26, 1, 30)),
      const MarketStatus.preOpen(minutesLeft: 450),
    );
    expect(
      MarketStatus.at(DateTime(2027, 3, 26, 8)),
      const MarketStatus.preOpen(minutesLeft: 60),
    );
    expect(
      MarketStatus.at(DateTime(2027, 3, 26, 12)),
      const MarketStatus.open(minutesLeft: 90),
    );
  });

  group('休市日', () {
    test('週末', () {
      expect(
        MarketStatus.at(DateTime(2026, 12, 12, 10)),
        MarketStatus.holiday(nextTradingDay: DateTime(2026, 12, 14)),
      );
    });

    test('平日的國定假日，下個交易日跳過接著的週末', () {
      expect(
        MarketStatus.at(DateTime(2026, 12, 25, 9, 30)),
        MarketStatus.holiday(nextTradingDay: DateTime(2026, 12, 28)),
      );
    });

    test('休市日的開盤時段也不算盤中', () {
      expect(
        MarketStatus.at(DateTime(2026, 2, 16, 10)).kind,
        MarketStatusKind.holiday,
      );
    });
  });
}
