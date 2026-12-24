import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/taiwan_calendar.dart';

void main() {
  group('latestDueReportQuarterEnd — 申報期限過了 7 天的最新一季', () {
    void expectSwitch(DateTime firstDay, DateTime before, DateTime after) {
      final dayBefore = DateTime(
        firstDay.year,
        firstDay.month,
        firstDay.day - 1,
      );
      expect(TaiwanCalendar.latestDueReportQuarterEnd(dayBefore), before);
      expect(TaiwanCalendar.latestDueReportQuarterEnd(firstDay), after);
    }

    final q3 = DateTime(2025, 9, 30);
    final q4 = DateTime(2025, 12, 31);
    final q1 = DateTime(2026, 3, 31);
    final q2 = DateTime(2026, 6, 30);

    test('第三季 11/14、年報 3/31、第一季 5/15、第二季 8/14', () {
      expectSwitch(DateTime(2025, 11, 21), DateTime(2025, 6, 30), q3);
      expectSwitch(DateTime(2026, 4, 7), q3, q4);
      expectSwitch(DateTime(2026, 5, 22), q4, q1);
      expectSwitch(DateTime(2026, 8, 21), q1, q2);
    });
  });
}
