// tool/daily_update.dart
//
// CLI tool — print 為預期輸出，關閉 avoid_print lint。
// ignore_for_file: avoid_print
//
// 每日跑一次 UpdateService 累積 forward calibration 資料。給 macOS
// launchd 用（workmanager 在 macOS 不支援，導致 forward data 累積
// 完全靠 user 手動開 app）。
//
// **C 方案 refactor 2026-06-19 啟用**：runHeadlessUpdate 已純 Dart 化，
// AppDatabase 接收外部注入 executor，CalibratedScoresRegistry 接受
// asset loader override。本 CLI 在 startup 把這兩條路徑接成 dart:io
// 友善版本即可全鏈跑通。
//
// ## 使用方式
//
//   # 一次性手動跑（從 repo root 執行讓 assets/ 找得到）：
//   dart run tool/daily_update.dart
//
//   # launchd 自動排程（com.neo.daredevil.daily.plist）每天 15:30／18:00／21:30
//   # 執行的是 bin/daily_update.dart 編出的 AOT 產物（ops/launchd/install.sh），
//   # 不是 dart run——dart run 每次跑 build hook、需網路，開盤時曾因此斷線。
//
// ## DB 路徑
//
// 直接讀寫 macOS Flutter app sandbox 的 DB：
//   ~/Library/Containers/com.neo.afterclose/Data/Documents/afterclose.sqlite
//
// 確保 GUI app 跟 CLI 共用同一份資料，calibration 累積無分裂。
//
// ## 退出碼
//
//   0   更新成功 / 非交易日 skip
//   1   更新失敗（API error / DB write fail / 非預期 exception），或收盤後的
//       提醒沒檢查成、沒通知完、讀不到 App 的通知設定、結果沒寫進資料庫
//       （當天沒成交、沒有價格的不算）

import 'dart:io';

import 'package:daredevil/core/utils/log_rotation.dart';
import 'package:daredevil/app/headless_update_runner.dart';
import 'package:daredevil/core/constants/calibrated_scores/calibrated_scores_registry.dart';
import 'package:daredevil/core/utils/build_stamp.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/domain/services/update_service.dart';
import 'package:meta/meta.dart';

import 'closing_alert_check.dart';
import 'mac_notification.dart';
import 'muted_alert_types.dart';
import 'tool_db.dart';

Future<void> main(List<String> args) async {
  AppLogger.forceOutput = true; // CLI:繞過 assert gate,否則日誌全滅
  // stderr 也要輪替:故障訊息落在那裡,它曾長到 153 MB(7 月自動更新靜默斷
  // 13 天時的編譯錯誤洪流)
  for (final name in [
    'daredevil-daily-update.stdout.log',
    'daredevil-daily-update.stderr.log',
  ]) {
    LogRotation.rotateIfNeeded(
      '${Platform.environment['HOME']}/Library/Logs/$name',
    );
  }
  // build stamp:launchd 跑的是 AOT 產物,落後 source 時三個訊號(exit
  // code、update_run、日誌)全部正常,跑的卻是舊邏輯。2026-08-15 實測
  // 落後 3 天,是靠檔案時間戳撞見的——這行讓日誌自己就能回答「跑的是
  // 哪一版」。
  print(
    '[daily_update] started at ${DeviceTime.now().toIso8601String()} '
    '[${buildStamp()}]',
  );

  // CLI 跑在純 Dart context — 沒有 Flutter binding，rootBundle 不可用。
  // 用 dart:io 直接讀 assets 目錄（CLI 從 repo root 跑時 assets/ 就是
  // pubspec.yaml 旁邊那個目錄）。
  CalibratedScoresRegistry.instance.assetLoaderOverride = (path) async {
    final file = File(path);
    if (!file.existsSync()) {
      throw FileSystemException(
        'Asset not found at $path. '
        'Run from repo root so `assets/*.json` is resolvable.',
        path,
      );
    }
    return file.readAsString();
  };

  // 直接讀寫 GUI app sandbox 的 DB — 跟 GUI 共用資料、calibration 不分裂。
  final container =
      '${Platform.environment['HOME']}'
      '/Library/Containers/com.neo.afterclose/Data';
  final dbPath = '$container/Documents/afterclose.sqlite';
  print('[daily_update] DB: $dbPath (exists=${File(dbPath).existsSync()})');

  AppDatabase? database;
  try {
    final db = database = openToolDatabase(
      dbPath,
      // app DB 的非 user-input 表全是 derived data,fingerprint reset
      // 可接受(隔天 syncer 重抓);校準鏈的 calibration.db 不得如此
      allowSchemaReset: true,
    );
    exit(
      await runOnce(
        database: db,
        update: (afterUpdate) =>
            runHeadlessUpdate(database: db, afterUpdate: afterUpdate),
        readMuted: () => readMutedAlertTypes(
          '$container/Library/Preferences/com.neo.afterclose.plist',
        ),
        canNotify: macNotificationWorks,
        notify: sendMacNotification,
      ),
    );
  } catch (e, s) {
    AppLogger.error('daily_update', 'unhandled exception', e, s);
    print('[daily_update] FAILED: $e');
    print(s);
    exit(1);
  } finally {
    // ⚠️ 實際不可達:上方兩條路徑都以 exit() 收尾,Dart 的 exit() 不
    // unwind(2026-08-29 review 實測)。DB 關閉由 runHeadlessUpdate 在
    // 每條路徑負責(含非交易日早退);保留此行僅作萬一 exit 前拋出的
    // 兜底語意,不要把它當成活的防線。
    await database?.close();
  }
}

/// 跑一次更新、檢查收盤後的提醒、留紀錄，回傳結束碼。
///
/// [update] 要在更新跑完、[database] 還沒關的時候呼叫傳進去的函式。
@visibleForTesting
Future<int> runOnce({
  required AppDatabase database,
  required Future<UpdateResult> Function(
    Future<void> Function(UpdateResult result) afterUpdate,
  )
  update,
  required Future<MutedAlertTypes> Function() readMuted,
  required Future<bool> Function() canNotify,
  required SendNotification notify,
}) async {
  final start = DeviceTime.now();
  var alertsOk = true;
  final result = await update((result) async {
    final round = await checkClosingAlerts(
      database: database,
      result: result,
      readMuted: readMuted,
      canNotify: canNotify,
      notify: notify,
    );
    alertsOk = round.ok;
    // 有問題的寫進 stderr，跟更新的 ERROR 在同一個檔
    (round.ok ? stdout : stderr).writeln(
      '[daily_update] 收盤後的提醒: ${round.line}',
    );
  });
  final elapsed = DeviceTime.now().difference(start);
  print(
    '[daily_update] finished in ${elapsed.inSeconds}s — '
    'success=${result.success}, skipped=${result.skipped}, '
    'message=${result.message}',
  );
  print('[daily_update] summary: ${result.summary}');
  // 逐條印出失敗項(2026-08-15 稽核):過去只印 message 與 exit 0,
  // 20 個 recordError 的內容對維運完全不可見
  for (final err in result.errors) {
    stderr.writeln('[daily_update] ERROR: $err');
  }
  // exit code 看 hasErrors 而非 success——success 的語意是「主流程完成」,
  // 部分失敗時仍為 true,拿它當退出碼等於把故障報成成功
  return result.hasErrors || !alertsOk ? 1 : 0;
}
