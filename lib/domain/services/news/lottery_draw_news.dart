/// 彩券開獎新聞：中央社與自由財經的財經 RSS 會夾帶，新聞頁不列出。
///
/// 只看標題，遊戲名與開獎用語都要有——營收、配息也會寫成「開獎」，談股市的新聞
/// 也會提到大樂透。中央社網址裡的分類不能拿來擋：開獎稿那一類還有電價、電信。
abstract final class LotteryDrawNews {
  static final RegExp _game = RegExp('威力彩|大樂透|今彩539');
  static final RegExp _draw = RegExp('開獎|獎號|頭獎|頭彩');

  static bool matches(String title) =>
      _game.hasMatch(title) && _draw.hasMatch(title);
}
