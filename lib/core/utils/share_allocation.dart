/// 把 [total] 股依 [weights] 的比例分成整數股數（最大餘數法），加總剛好等於
/// [total]。
///
/// 每份先取 floor(權重 × total ÷ 權重合計)，剩下的股數依餘數由大到小每份補
/// 1 股，餘數相同時索引小的優先。
///
/// 權重都是整數時，floor 與餘數用整數算：用浮點的比例算，「餘數相同」會被
/// 誤差打亂（[1, 19, 50] 分 100 股應為 [2, 27, 71]，浮點算成 [1, 27, 72]）。
/// 有任一個權重是小數股（非整數）時，全部改用浮點的小數部分。
///
/// [total] 要大於等於 0，每個權重要大於等於 0、合計大於 0。
List<int> allocateShares(List<double> weights, int total) {
  assert(total >= 0, 'total 不能是負數');
  assert(weights.every((w) => w >= 0), '權重不能是負數');
  final weightSum = weights.fold(0.0, (sum, w) => sum + w);
  assert(weightSum > 0, '權重合計要大於 0');

  final shares = <int>[];
  final remainders = <num>[];
  if (weights.every((w) => w == w.roundToDouble())) {
    final intSum = weightSum.round();
    for (final w in weights) {
      final product = w.round() * total;
      shares.add(product ~/ intSum);
      remainders.add(product % intSum);
    }
  } else {
    for (final w in weights) {
      final exact = w * total / weightSum;
      final floor = exact.floor();
      shares.add(floor);
      remainders.add(exact - floor);
    }
  }

  var leftover = total - shares.fold(0, (sum, s) => sum + s);
  assert(leftover >= 0 && leftover <= weights.length, '剩下的股數應在 0 到份數之間');
  final byRemainder = List.generate(weights.length, (i) => i)
    ..sort((a, b) {
      final byValue = remainders[b].compareTo(remainders[a]);
      return byValue != 0 ? byValue : a.compareTo(b);
    });
  for (final i in byRemainder) {
    if (leftover <= 0) break;
    shares[i]++;
    leftover--;
  }
  return shares;
}
