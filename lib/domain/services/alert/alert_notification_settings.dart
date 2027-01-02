import 'package:daredevil/core/constants/rule_params_alert.dart';

/// 設定頁的兩個通知開關：存檔的 key、各自管哪些提醒。
///
/// App 與收盤後的排程讀同一份設定，兩邊要照同一張對照表。App 用
/// shared_preferences 存，排程直接讀它存的檔（`tool/muted_alert_types.dart`），
/// 換存法時兩邊要一起改。
abstract final class AlertNotificationSettings {
  static const String insiderKey = 'settings_insider_notifications';
  static const String disposalUrgentKey = 'settings_disposal_urgent_alerts';

  /// 開關關掉時不通知的提醒種類（`price_alert.alert_type`）。
  static Set<String> mutedTypes({
    required bool insider,
    required bool disposalUrgent,
  }) => {
    if (!insider) ...{
      AlertParams.typeInsiderSelling,
      AlertParams.typeInsiderBuying,
      AlertParams.typeHighPledgeRatio,
    },
    if (!disposalUrgent) ...{
      AlertParams.typeTradingWarning,
      AlertParams.typeTradingDisposal,
    },
  };
}
