import 'package:meta/meta.dart' show immutable;

import 'package:daredevil/core/constants/market_session.dart';
import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/domain/services/live_quote/live_quote_schedule.dart';

enum MarketStatusKind { preOpen, open, afterClose, holiday }

/// 市場狀態列要顯示的狀態：開盤前／盤中帶剩餘分鐘，已收盤／休市帶下個交易日。
///
/// 時段沿用 [LiveQuoteSchedule.phaseAt]，與即時報價中心同一個判斷。
@immutable
class MarketStatus {
  const MarketStatus.preOpen({required int this.minutesLeft})
    : kind = MarketStatusKind.preOpen,
      nextTradingDay = null;

  const MarketStatus.open({required int this.minutesLeft})
    : kind = MarketStatusKind.open,
      nextTradingDay = null;

  const MarketStatus.afterClose({required DateTime this.nextTradingDay})
    : kind = MarketStatusKind.afterClose,
      minutesLeft = null;

  const MarketStatus.holiday({required DateTime this.nextTradingDay})
    : kind = MarketStatusKind.holiday,
      minutesLeft = null;

  final MarketStatusKind kind;

  /// 開盤前是距開盤、盤中是距收盤的分鐘數，無條件進位（剩 30 秒是 1）
  final int? minutesLeft;

  /// 已收盤與休市時，[now] 之後的下一個交易日（當天午夜）
  final DateTime? nextTradingDay;

  static MarketStatus at(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    switch (LiveQuoteSchedule.phaseAt(now)) {
      case MarketPhase.preOpen:
        return MarketStatus.preOpen(
          minutesLeft: _minutesUntil(now, MarketSession.openMinutes),
        );
      case MarketPhase.open:
        return MarketStatus.open(
          minutesLeft: _minutesUntil(now, MarketSession.closeMinutes),
        );
      case MarketPhase.afterClose:
        return MarketStatus.afterClose(nextTradingDay: _nextTradingDay(today));
      case MarketPhase.closed:
        return MarketStatus.holiday(nextTradingDay: _nextTradingDay(today));
    }
  }

  /// 用時間欄位算，不用絕對時間相減：「現在」是台灣時間的欄位放在裝置
  /// 時區，裝置時區當天切換日光節約時，絕對時間會差 1 小時
  static int _minutesUntil(DateTime now, int minuteOfDay) {
    final sinceMidnight = Duration(
      hours: now.hour,
      minutes: now.minute,
      seconds: now.second,
      milliseconds: now.millisecond,
      microseconds: now.microsecond,
    );
    final left = Duration(minutes: minuteOfDay) - sinceMidnight;
    return (left.inMicroseconds / Duration.microsecondsPerMinute).ceil();
  }

  static DateTime _nextTradingDay(DateTime today) {
    var day = DateTime(today.year, today.month, today.day + 1);
    while (!TaiwanCalendar.isTradingDay(day)) {
      day = DateTime(day.year, day.month, day.day + 1);
    }
    return day;
  }

  @override
  bool operator ==(Object other) =>
      other is MarketStatus &&
      other.kind == kind &&
      other.minutesLeft == minutesLeft &&
      other.nextTradingDay == nextTradingDay;

  @override
  int get hashCode => Object.hash(kind, minutesLeft, nextTradingDay);

  @override
  String toString() =>
      'MarketStatus($kind, minutesLeft: $minutesLeft, '
      'nextTradingDay: $nextTradingDay)';
}
