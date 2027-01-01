import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/domain/services/news/lottery_draw_news.dart';

// 標題都是各家媒體實際發過的，造的另外註明
void main() {
  group('開獎新聞', () {
    for (final title in [
      '今彩539第115291期開獎',
      '威力彩第115104期開獎',
      '大樂透第115112期開獎',
      '威力彩第115105期 頭獎槓龜',
      '大樂透頭獎1億元1注獨得 獎落台北信義區',
      '大樂透頭彩獎落桃園市 1注獨得3億元',
      '快對獎！12/28 威力彩、今彩539獎號出爐',
      '威力彩、大樂透頭獎雙摃 今彩539頭獎5注各得600萬',
      '威力彩頭獎連17摃 下期獎金上看3.1億',
    ]) {
      test(title, () => expect(LotteryDrawNews.matches(title), isTrue));
    }
  });

  group('不是開獎新聞', () {
    for (final title in [
      // 提到彩券，講的是股市
      '台股2個月跌15000點改買大樂透？ 台彩：今年已賣破1704億元新高',
      // 「開獎」「頭獎」也拿來講營收、配息與贈品
      '台積電能重新站穩2200元？12月營收下週「這天」開獎　內行曝1條件才是拉股價關鍵',
      '統一超羊年福袋來了 頭獎首度推股票投資金300萬元',
      // 造的：數字裡有 539
      '台股量縮至5395億元 12月營收下週開獎',
    ]) {
      test(title, () => expect(LotteryDrawNews.matches(title), isFalse));
    }
  });
}
