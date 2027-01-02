import 'package:daredevil/core/constants/rule_params_alert.dart';
import 'package:daredevil/core/utils/number_formatter.dart';

/// 用 key 拿一句話，把 `{名稱}` 換成 args 的值。
///
/// App 傳翻譯檔，排程沒有翻譯檔可讀、傳寫進程式的中文。
typedef AlertTextLookup = String Function(String key, Map<String, String> args);

/// 一筆提醒的通知標題；[type] 是 `price_alert.alert_type`。
String alertNotificationTitle(
  String type, {
  required String stock,
  required AlertTextLookup tr,
}) {
  final key = switch (type) {
    AlertParams.typeAbove => 'notification.priceAboveTarget',
    AlertParams.typeBelow => 'notification.priceBelowTarget',
    AlertParams.typeChangePct => 'notification.priceChangeTarget',
    AlertParams.typeVolumeSpike ||
    AlertParams.typeVolumeAbove => 'notification.volumeAlertTitle',
    AlertParams.typeRsiOverbought => 'notification.rsiOverboughtTitle',
    AlertParams.typeRsiOversold => 'notification.rsiOversoldTitle',
    AlertParams.typeKdGoldenCross => 'notification.kdGoldenCrossTitle',
    AlertParams.typeKdDeathCross => 'notification.kdDeathCrossTitle',
    AlertParams.typeBreakResistance => 'notification.breakResistanceTitle',
    AlertParams.typeBreakSupport => 'notification.breakSupportTitle',
    AlertParams.typeWeek52High => 'notification.week52HighTitle',
    AlertParams.typeWeek52Low => 'notification.week52LowTitle',
    AlertParams.typeCrossAboveMa => 'notification.crossAboveMaTitle',
    AlertParams.typeCrossBelowMa => 'notification.crossBelowMaTitle',
    AlertParams.typeRevenueYoySurge => 'notification.revenueYoySurgeTitle',
    AlertParams.typeHighDividendYield => 'notification.highDividendYieldTitle',
    AlertParams.typePeUndervalued => 'notification.peUndervaluedTitle',
    AlertParams.typeTradingWarning => 'notification.tradingWarningTitle',
    AlertParams.typeTradingDisposal => 'notification.tradingDisposalTitle',
    AlertParams.typeInsiderSelling => 'notification.insiderSellingTitle',
    AlertParams.typeInsiderBuying => 'notification.insiderBuyingTitle',
    AlertParams.typeHighPledgeRatio => 'notification.highPledgeRatioTitle',
    _ => throw ArgumentError.value(type, 'type', '沒有這種提醒的通知標題'),
  };
  return tr(key, {'symbol': stock});
}

/// 一筆提醒的通知內文；[currentPrice] 有值時接在最後面。
String alertNotificationBody(
  String type, {
  required double targetValue,
  required double? currentPrice,
  required AlertTextLookup tr,
}) {
  const none = <String, String>{};
  final (key, args) = switch (type) {
    AlertParams.typeAbove => (
      'notification.aboveBody',
      {'price': targetValue.toStringAsFixed(2)},
    ),
    AlertParams.typeBelow => (
      'notification.belowBody',
      {'price': targetValue.toStringAsFixed(2)},
    ),
    AlertParams.typeChangePct => (
      'notification.changeBody',
      {'percent': targetValue.toStringAsFixed(1)},
    ),
    // 爆量的倍數是固定門檻、不存在 targetValue（見 AlertParams）
    AlertParams.typeVolumeSpike => (
      'notification.volumeSpikeBody',
      {'value': AlertParams.volumeSpikeMultiplier.toStringAsFixed(0)},
    ),
    AlertParams.typeVolumeAbove => (
      'notification.volumeAboveBody',
      {'value': AppNumberFormat.integer(targetValue)},
    ),
    AlertParams.typeRsiOverbought => (
      'notification.rsiOverboughtBody',
      {'value': targetValue.toStringAsFixed(0)},
    ),
    AlertParams.typeRsiOversold => (
      'notification.rsiOversoldBody',
      {'value': targetValue.toStringAsFixed(0)},
    ),
    AlertParams.typeKdGoldenCross => ('notification.kdGoldenCrossBody', none),
    AlertParams.typeKdDeathCross => ('notification.kdDeathCrossBody', none),
    AlertParams.typeBreakResistance => (
      'notification.breakResistanceBody',
      none,
    ),
    AlertParams.typeBreakSupport => ('notification.breakSupportBody', none),
    AlertParams.typeWeek52High => ('notification.week52HighBody', none),
    AlertParams.typeWeek52Low => ('notification.week52LowBody', none),
    AlertParams.typeCrossAboveMa => (
      'notification.crossAboveMaBody',
      {'days': targetValue.toInt().toString()},
    ),
    AlertParams.typeCrossBelowMa => (
      'notification.crossBelowMaBody',
      {'days': targetValue.toInt().toString()},
    ),
    AlertParams.typeRevenueYoySurge => (
      'notification.revenueYoySurgeBody',
      {'percent': targetValue.toStringAsFixed(1)},
    ),
    AlertParams.typeHighDividendYield => (
      'notification.highDividendYieldBody',
      {'percent': targetValue.toStringAsFixed(1)},
    ),
    AlertParams.typePeUndervalued => (
      'notification.peUndervaluedBody',
      {'value': targetValue.toStringAsFixed(1)},
    ),
    AlertParams.typeTradingWarning => ('notification.tradingWarningBody', none),
    AlertParams.typeTradingDisposal => (
      'notification.tradingDisposalBody',
      none,
    ),
    AlertParams.typeInsiderSelling => ('notification.insiderSellingBody', none),
    AlertParams.typeInsiderBuying => ('notification.insiderBuyingBody', none),
    AlertParams.typeHighPledgeRatio => (
      'notification.highPledgeRatioBody',
      none,
    ),
    _ => throw ArgumentError.value(type, 'type', '沒有這種提醒的通知內文'),
  };
  final suffix = currentPrice == null
      ? ''
      : tr('notification.currentPriceSuffix', {
          'price': currentPrice.toStringAsFixed(2),
        });
  return '${tr(key, args)}$suffix';
}
