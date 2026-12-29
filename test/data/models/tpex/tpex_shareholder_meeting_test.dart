import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/models/tpex/tpex_shareholder_meeting.dart';

void main() {
  Map<String, dynamic> row({String? location}) => <String, dynamic>{
    '公司代號': '6488',
    '公司名稱': '環球晶',
    '股東常(臨時)會': '股東常會',
    '開會日期': '1160618',
    '開會地點': ?location,
    '是否改選董監': '是',
    '是否採電子投票': '是',
  };

  group('TpexShareholderMeeting.tryFromJson 的開會地點', () {
    test('來源寫成 &#…; 的字解開，部首字元換成一般的字', () {
      final meeting = TpexShareholderMeeting.tryFromJson(
        row(location: '台中市&#11972;屯區&#12079;業區三&#12055;九路51號(&#29319;亞會議室)'),
      );

      expect(meeting!.location, '台中市西屯區工業區三十九路51號(犇亞會議室)');
    });

    test('沒有 &#…; 的地點照原樣，頭尾空白去掉', () {
      final meeting = TpexShareholderMeeting.tryFromJson(
        row(location: ' 新竹市工業東二路8號 '),
      );

      expect(meeting!.location, '新竹市工業東二路8號');
    });

    test('沒給地點或只有空白是 null', () {
      expect(TpexShareholderMeeting.tryFromJson(row())!.location, isNull);
      expect(
        TpexShareholderMeeting.tryFromJson(row(location: '  '))!.location,
        isNull,
      );
    });
  });
}
