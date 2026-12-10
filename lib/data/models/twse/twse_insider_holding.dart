/// TWSE 董監持股資料（彙總後）
class TwseInsiderHolding {
  const TwseInsiderHolding({
    required this.date,
    required this.code,
    required this.dataYear,
    required this.dataMonth,
    this.insiderRatio,
    this.pledgeRatio,
    this.sharesIssued,
  });

  final DateTime date;
  final String code;
  final int dataYear; // 資料年（西元）
  final int dataMonth; // 資料月（1～12）
  final double? insiderRatio; // 董監持股比例 (%)
  final double? pledgeRatio; // 質押比例 (%)
  final double? sharesIssued; // 已發行股數
}
