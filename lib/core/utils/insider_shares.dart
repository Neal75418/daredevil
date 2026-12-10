/// 董監合計持股與月增減的計算
///
/// 董監持股一個資料月一筆；增減用股數算、不用持股比例：持股比例＝董監持股
/// ÷ 發行股數，發行股數會自己變（可轉債轉換、增資、減資），董監一股沒動
/// 比例也會變。同步寫入、既有資料遷移、畫面與規則共用這裡的算法。
library;

/// 資料月的月序（年 × 12 ＋ 月 − 1）：相鄰兩個月剛好差 1，跨年也一樣
int insiderMonthIndex(int year, int month) => year * 12 + month - 1;

/// 算增減需要的一個資料月
typedef InsiderMonthPoint = ({
  int year,
  int month,
  double? insiderRatio,
  double? sharesIssued,
});

/// 董監合計股數＝持股比例 × 發行股數 ÷ 100，四捨五入到整股；任一是 null
/// 時回 null
double? insiderTotalShares(double? insiderRatio, double? sharesIssued) {
  if (insiderRatio == null || sharesIssued == null) return null;
  return (insiderRatio * sharesIssued / 100).roundToDouble();
}

/// [current] 這個資料月的合計股數 − [previous] 上個資料月的合計股數
///
/// 以下回 null（不是 0）：[previous] 是 null 或不是剛好前一個月（新上市、
/// 中間缺一個月）；任一個月的比例或發行股數是 null；任一個月合計 ≤ 0
/// （避免「0 → 有持股」算成大量增持）。
double? insiderSharesChange(
  InsiderMonthPoint current,
  InsiderMonthPoint? previous,
) {
  if (previous == null) return null;
  if (insiderMonthIndex(current.year, current.month) -
          insiderMonthIndex(previous.year, previous.month) !=
      1) {
    return null;
  }
  final currentTotal = insiderTotalShares(
    current.insiderRatio,
    current.sharesIssued,
  );
  final previousTotal = insiderTotalShares(
    previous.insiderRatio,
    previous.sharesIssued,
  );
  if (currentTotal == null || previousTotal == null) return null;
  if (currentTotal <= 0 || previousTotal <= 0) return null;
  return currentTotal - previousTotal;
}

/// 增減占發行股數的百分點（增減 × 100 ÷ 發行股數）；任一是 null 或發行
/// 股數 ≤ 0 時回 null
double? insiderChangePct(double? sharesChange, double? sharesIssued) {
  if (sharesChange == null || sharesIssued == null || sharesIssued <= 0) {
    return null;
  }
  return sharesChange * 100 / sharesIssued;
}
