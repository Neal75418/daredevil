// 每日更新跑完後，檢查收盤後才判的提醒（macOS launchd）。
//
// 為什麼由排程判：App 也會在更新後判，但 Mac 上的 App 拿不到通知權限、整段
// 跳過，這些提醒就沒有人通知。跟盤中排程一樣改用 osascript 送。
import 'package:daredevil/core/constants/rule_params_alert.dart';
import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/alert/alert_notification_text.dart';
import 'package:daredevil/domain/services/alert/claimed_alert_delivery.dart';
import 'package:daredevil/domain/services/alert_evaluation_service.dart';
import 'package:daredevil/domain/services/update_service.dart';
import 'package:meta/meta.dart';

import 'mac_notification.dart';
import 'muted_alert_types.dart';

/// 一輪的結果：[ok] 是 false 時這輪要算失敗，[line] 是寫進日誌的那一行。
typedef ClosingAlertRound = ({bool ok, String line});

/// 判一輪、發通知，不拋例外。
///
/// 到價的兩種（[AlertParams.intradayMonitoredTypes]）不判，由盤中排程拿即時報價
/// 比。均線階梯的提醒剛在這輪更新重設到均線上，這裡再判，收盤剛好等於均線的會
/// 多響一則。
///
/// 超過 [limit] 就放棄：這個程序不結束，launchd 就不會再啟動之後的每日更新。已認領
/// 還沒通知的停在已認領，逾期後才放回去。單一則通知另有自己的時限（[succeeds]）。
Future<ClosingAlertRound> checkClosingAlerts({
  required AppDatabase database,
  required UpdateResult result,
  required Future<MutedAlertTypes> Function() readMuted,
  required Future<bool> Function() canNotify,
  required SendNotification notify,
  Duration limit = const Duration(minutes: 5),
}) async {
  try {
    return await _check(
      database,
      result,
      readMuted,
      canNotify,
      notify,
    ).timeout(limit);
  } catch (e, s) {
    AppLogger.error('ClosingAlerts', '檢查收盤後的提醒失敗', e, s);
    return (ok: false, line: 'FAIL(檢查失敗: $e)');
  }
}

Future<ClosingAlertRound> _check(
  AppDatabase database,
  UpdateResult result,
  Future<MutedAlertTypes> Function() readMuted,
  Future<bool> Function() canNotify,
  SendNotification notify,
) async {
  final active = await database.getActiveAlerts();
  final closing = [
    for (final alert in active)
      // triggeredAt 有值的是別人正在通知
      if (!AlertParams.intradayMonitoredTypes.contains(alert.alertType) &&
          alert.triggeredAt == null)
        alert,
  ];
  if (closing.isEmpty) return (ok: true, line: 'ok(沒有要檢查的)');

  final muted = await readMuted();
  final unreadable = muted.readable ? '' : ',讀不到 App 的通知設定、沒有略過任何一種';
  final wanted = [
    for (final alert in closing)
      if (!muted.types.contains(alert.alertType)) alert,
  ];
  if (wanted.isEmpty) {
    return (ok: true, line: 'ok(${closing.length} 筆的通知都在設定裡關掉了)');
  }

  if (!result.success) {
    return (ok: false, line: 'FAIL(更新沒跑完,${wanted.length} 筆沒檢查)');
  }
  // 先問能不能送再認領，否則達標的要一筆筆放回去
  if (!await canNotify()) {
    return (ok: false, line: 'FAIL(通知管道不可用,${wanted.length} 筆沒檢查)');
  }

  // App 加了新種類、排程還沒重編時會有。checkAlerts 會把不認得的當成作廢的種類
  // 停用，所以不交給它；它會重讀全部啟用中的，別人正在通知的也要算進來
  final unknownTypes = {
    for (final alert in active) alert.alertType,
  }.difference(AlertEvaluationService.implementedTypes);
  final known = [
    for (final alert in wanted)
      if (!unknownTypes.contains(alert.alertType)) alert,
  ];
  final unknown = wanted.length - known.length;
  final prices = result.currentPrices;
  final unpriced = known.where((a) => !prices.containsKey(a.symbol)).length;
  final checked = known.length - unpriced;
  final triggered = await database.checkAlerts(
    prices,
    result.priceChanges,
    skipTypes: {
      ...AlertParams.intradayMonitoredTypes,
      ...muted.types,
      ...unknownTypes,
    },
  );
  final stocks = await database.getStocksBatch([
    for (final alert in triggered) alert.symbol,
  ]);

  final (:claimed, :interrupted) = await claimAlerts(
    database,
    triggered,
    now: DeviceTime.now(),
  );
  var notified = 0;
  var unrecorded = 0;
  for (final (:alert, :claimStamp) in claimed) {
    final delivery = await deliverClaimedAlert(
      database: database,
      alert: alert,
      claimStamp: claimStamp,
      notify: () => notify(
        title: alertNotificationTitle(
          alert.alertType,
          stock: [alert.symbol, ?stocks[alert.symbol]?.name].join(' '),
          tr: closingAlertText,
        ),
        body: alertNotificationBody(
          alert.alertType,
          targetValue: alert.targetValue,
          currentPrice: prices[alert.symbol],
          tr: closingAlertText,
        ),
      ),
    );
    if (delivery.sent) notified++;
    if (!delivery.recorded) unrecorded++;
  }

  final ok =
      muted.readable &&
      notified == claimed.length &&
      unrecorded == 0 &&
      unknown == 0 &&
      !interrupted;
  final label = !ok
      ? 'PARTIAL'
      : checked == 0
      ? 'SKIP'
      : 'ok';
  final outcome = claimed.isEmpty
      ? '沒有達標的'
      // osascript 接受不等於使用者看到（專注模式、系統設定）
      : '達標 ${claimed.length} 筆,osascript 接受 $notified 筆(未確認送達)';
  return (
    ok: ok,
    line:
        '$label(檢查 $checked 筆,$outcome'
        '${unpriced > 0 ? ',$unpriced 筆沒有價格、沒檢查' : ''}'
        '${unknown > 0 ? ',$unknown 筆是這版程式不認得的種類、沒檢查' : ''}'
        '${unrecorded > 0 ? ',$unrecorded 筆的結果沒寫進資料庫' : ''}'
        '${interrupted ? ',其餘達標的認領失敗、沒通知' : ''}'
        '$unreadable)',
  );
}

/// 排程用的中文，跟 `assets/translations/zh-TW.json` 一致（有測試鎖住）。
///
/// 不讀翻譯檔：launchd 不在專案目錄執行，找不到 `assets/`。
@visibleForTesting
String closingAlertText(String key, Map<String, String> args) {
  var text = _texts[key] ?? (throw ArgumentError.value(key, 'key', '沒有這句話'));
  for (final MapEntry(:key, :value) in args.entries) {
    text = text.replaceAll('{$key}', value);
  }
  return text;
}

const _texts = {
  'notification.priceChangeTarget': '{symbol} 漲跌幅達標',
  'notification.volumeAlertTitle': '{symbol} 成交量警報',
  'notification.rsiOverboughtTitle': '{symbol} RSI 超買',
  'notification.rsiOversoldTitle': '{symbol} RSI 超賣',
  'notification.kdGoldenCrossTitle': '{symbol} KD 黃金交叉',
  'notification.kdDeathCrossTitle': '{symbol} KD 死亡交叉',
  'notification.breakResistanceTitle': '{symbol} 突破壓力',
  'notification.breakSupportTitle': '{symbol} 跌破支撐',
  'notification.week52HighTitle': '{symbol} 創52週新高',
  'notification.week52LowTitle': '{symbol} 創52週新低',
  'notification.crossAboveMaTitle': '{symbol} 站上均線',
  'notification.crossBelowMaTitle': '{symbol} 跌破均線',
  'notification.revenueYoySurgeTitle': '{symbol} 營收年增暴增',
  'notification.highDividendYieldTitle': '{symbol} 高殖利率達標',
  'notification.peUndervaluedTitle': '{symbol} PE低估達標',
  'notification.tradingWarningTitle': '⚠️ {symbol} 注意股票',
  'notification.tradingDisposalTitle': '🚨 {symbol} 處置股票',
  'notification.insiderSellingTitle': '{symbol} 董監減持',
  'notification.insiderBuyingTitle': '{symbol} 董監增持',
  'notification.highPledgeRatioTitle': '⚠️ {symbol} 高質押警示',
  'notification.changeBody': '漲跌幅已達 {percent}%',
  'notification.volumeSpikeBody': '成交量達到均量的 {value} 倍',
  'notification.volumeAboveBody': '成交量超過 {value} 張',
  'notification.rsiOverboughtBody': 'RSI 已達超買區域（≥{value}）',
  'notification.rsiOversoldBody': 'RSI 已達超賣區域（≤{value}）',
  'notification.kdGoldenCrossBody': 'KD 指標出現黃金交叉',
  'notification.kdDeathCrossBody': 'KD 指標出現死亡交叉',
  'notification.breakResistanceBody': '收盤突破壓力',
  'notification.breakSupportBody': '收盤跌破支撐',
  'notification.week52HighBody': '價格創下52週新高',
  'notification.week52LowBody': '價格創下52週新低',
  'notification.crossAboveMaBody': '價格站上 {days} 日均線',
  'notification.crossBelowMaBody': '價格跌破 {days} 日均線',
  'notification.revenueYoySurgeBody': '營收年增率達 {percent}%',
  'notification.highDividendYieldBody': '殖利率達 {percent}%',
  'notification.peUndervaluedBody': 'PE 低於 {value} 倍',
  'notification.tradingWarningBody': '該股票被列入注意股票，請注意風險',
  'notification.tradingDisposalBody': '該股票被列入處置股票，交易受限，請立即檢視',
  'notification.insiderSellingBody': '董監事持股持續下降',
  'notification.insiderBuyingBody': '董監事大量增持股票',
  'notification.highPledgeRatioBody': '董監質押比例偏高，請注意風險',
  'notification.currentPriceSuffix': '，目前價格 {price} 元',
};
