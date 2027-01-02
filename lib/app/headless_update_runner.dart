import 'package:meta/meta.dart';

import 'package:daredevil/core/constants/calibrated_scores/calibrated_scores_registry.dart';
import 'package:daredevil/core/constants/reason_type.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/core/utils/taiwan_calendar.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/rss_parser.dart';
import 'package:daredevil/data/remote/tdcc_client.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/domain/services/update_service.dart';
import 'package:daredevil/domain/services/update_service_factory.dart';

const _tag = 'HeadlessUpdateRunner';

/// 測試 seam：runner 的價值在裝配與生命週期管理，測試需要攔截「建好的
/// 服務」同時保留 runner 對 clients／DB 的真實管理。
typedef HeadlessServiceBuilder =
    UpdateService Function({
      required AppDatabase database,
      required TwseClient twseClient,
      required TpexClient tpexClient,
      required TdccClient tdccClient,
      required RssParser rssParser,
      required AppClock clock,
    });

// 型別相容守衛(2026-08-29 review):seam 簽名與 factory 漂移時在**編譯期**
// 炸——factory 新增 required 參數或改型別,這行就不再可指派。clock 放進
// typedef 讓兩條分支共享同一個時鐘契約(review 實測:預設分支的
// clock 轉傳原本零覆蓋,刪掉也全綠)。
// ignore: unused_element
const HeadlessServiceBuilder _seamMatchesFactory = UpdateServiceFactory.build;

/// Headless 跑一次每日更新，給 background isolate（WorkManager）+ macOS
/// launchd CLI（[tool/daily_update.dart]）共用。
///
/// 自管所有資源生命週期（DB、API clients、Registry seed）。可從任何
/// 沒有 Riverpod container / Flutter binding 的環境呼叫。
///
/// **非交易日 short-circuit**：建完整服務圖之前就 skip，回傳
/// `skipped=true` 的 [UpdateResult]。
///
/// **[database] 參數（C 方案 refactor 2026-06-19）**：caller 注入已建好的
/// [AppDatabase] 控制連線方式：
/// - WorkManager isolate / Flutter app：`AppDatabase(openDriftFlutterConnection())`
/// - macOS launchd CLI：`AppDatabase.forToolFile(sandboxDbPath)`
///
/// caller 也要負責**之前**設好 [CalibratedScoresRegistry.assetLoaderOverride]
/// （rootBundle 或 File-based loader）。
///
/// runner 自己管 DB 生命週期，**會在 finally 呼叫 `db.close()`**。
///
/// [afterUpdate] 在更新跑完、關資料庫之前執行，給還要用同一個連線的事（收盤後
/// 檢查的提醒）。非交易日不執行。
Future<UpdateResult> runHeadlessUpdate({
  required AppDatabase database,
  AppClock clock = const SystemClock(),
  Future<void> Function(UpdateResult result)? afterUpdate,
  @visibleForTesting HeadlessServiceBuilder? buildService,
}) async {
  final now = clock.now();
  if (!TaiwanCalendar.isTradingDay(now)) {
    AppLogger.info(_tag, '非交易日，跳過更新');
    // docstring 契約「runner 會在 finally 呼叫 db.close()」原本在這條
    // 早退路徑漏掉。⚠️ 別以為 CLI 端的 finally 是兜底——tool/daily_update
    // 以 exit() 收尾,Dart 的 exit() **不 unwind**,那個 finally 在每條
    // 路徑都不可達(review 實測);修好前兩個呼叫端實際都靠 process
    // teardown。補上讓契約在每條路徑成立(2026-08-29 稽核+review)。
    await database.close();
    return UpdateResult(date: now)
      ..success = true
      ..skipped = true
      ..message = '非交易日';
  }

  try {
    // Stage 5a OTA：seed CalibratedScoresRegistry。background isolate
    // / CLI process 是 fresh `_loaded=false` 狀態；若不 seed，
    // `scoreStocksInIsolate` 取到的 `snapshotForIsolate()` 是空 map，
    // 所有規則 fallback 到 hardcoded `RuleScores`，跟前景路徑使用的
    // calibrated 分數靜默分歧 — 寫入的 recommendations 跟 user 開 app
    // 看到的不一致。對齊 `main.dart` 的初始化邏輯。
    final cachedCalibration = await database.getCachedCalibration();
    await CalibratedScoresRegistry.instance.loadWithOverride(
      shortJsonOverride: cachedCalibration.shortJson,
      longJsonOverride: cachedCalibration.longJson,
      knownRuleIds: ReasonType.values.map((r) => r.code).toSet(),
      hardcodedScores: {for (final r in ReasonType.values) r.code: r.score},
    );

    final UpdateResult result;

    // 初始化 API 客戶端（hoist 到 try 外讓 finally 可見）。
    final twseClient = TwseClient();
    final tpexClient = TpexClient();
    final tdccClient = TdccClient();
    final rssParser = RssParser();

    try {
      // 透過 UpdateServiceFactory 統一裝配，與 foreground
      // `updateServiceProvider` 共享同一條 wiring 路徑避免漂移。
      final updateService = (buildService ?? UpdateServiceFactory.build)(
        database: database,
        twseClient: twseClient,
        tpexClient: tpexClient,
        tdccClient: tdccClient,
        rssParser: rssParser,
        clock: clock,
      );

      result = await updateService.runDailyUpdate();
    } finally {
      // 釋放所有 API client 的 Dio 連線。本質是 hygiene 而非累積 leak
      //（isolate / process 結束自然回收），但顯式 close 在 iOS
      // BGProcessingTask 時間緊 / launchd 短任務時值得做。
      twseClient.close();
      tpexClient.close();
      tdccClient.close();
      rssParser.close();
    }

    await afterUpdate?.call(result);
    return result;
  } finally {
    await database.close();
  }
}
