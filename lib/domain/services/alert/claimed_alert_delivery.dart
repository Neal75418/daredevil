import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';

const String _tag = 'AlertDelivery';

/// 認領到的提醒與認領時寫進資料庫的時間。
///
/// 兩個要一起傳：用掉或放回去時要比對時間，不然會動到別人剛寫進去的認領。
typedef ClaimedAlert = ({PriceAlertEntry alert, DateTime claimStamp});

/// 認領達標的提醒，只回傳這次搶到的；呼叫端為每一筆發通知，所以別人已經認領
/// 的不能混進來。
///
/// 中途寫不進資料庫時回傳前面搶到的、`interrupted` 是 true：往外拋的話那幾筆
/// 就沒有人通知。後面的不再試，資料庫被鎖住時每一筆都要等到逾時。一筆都沒搶到
/// 就失敗時往外拋。
Future<({List<ClaimedAlert> claimed, bool interrupted})> claimAlerts(
  AppDatabase database,
  List<PriceAlertEntry> alerts, {
  required DateTime now,
}) async {
  final claimed = <ClaimedAlert>[];
  for (final alert in alerts) {
    try {
      if (!await database.claimAlertTrigger(alert.id, now: now)) continue;
    } catch (e, s) {
      if (claimed.isEmpty) rethrow;
      AppLogger.error(_tag, '認領失敗 id=${alert.id} ${alert.symbol}', e, s);
      return (claimed: claimed, interrupted: true);
    }
    claimed.add((alert: alert, claimStamp: now));
  }
  return (claimed: claimed, interrupted: false);
}

/// 通知一筆已認領的提醒，再依結果用掉或放回去。
///
/// 認領在通知之前（App 與排程才不會重複通知），所以認領到的每一筆都要在這裡
/// 結案。沒通知出去的（回傳 false 或拋例外）放回去，下一輪再比；不放的話要等
/// 認領逾期才會重比。已經通知出去、只是寫不進資料庫的不放回去：放了下一輪就會
/// 再響；不放的話，逾期後仍可能再響一次。
///
/// 不拋例外：一筆失敗不能擋住後面已認領的。
///
/// `sent` 是通知有沒有被接受。`recorded` 是寫資料庫有沒有成功；使用者中途改過
/// 這筆提醒時不會覆蓋，也算成功。
Future<({bool sent, bool recorded})> deliverClaimedAlert({
  required AppDatabase database,
  required PriceAlertEntry alert,
  required DateTime claimStamp,
  required Future<bool> Function() notify,
}) async {
  var sent = false;
  try {
    sent = await notify();
  } catch (e, s) {
    AppLogger.error(_tag, '通知失敗 id=${alert.id} ${alert.symbol}', e, s);
  }
  try {
    if (sent) {
      await database.consumeAlertClaim(alert.id, stamp: claimStamp);
    } else {
      await database.releaseAlertClaim(alert.id, stamp: claimStamp);
    }
    return (sent: sent, recorded: true);
  } catch (e, s) {
    AppLogger.error(
      _tag,
      '通知結果沒寫進資料庫 id=${alert.id} ${alert.symbol}(停在已認領,逾期後才放回去)',
      e,
      s,
    );
    return (sent: sent, recorded: false);
  }
}
