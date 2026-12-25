// CLI tool — print 為預期輸出（launchd 日誌），關閉 avoid_print lint。
// ignore_for_file: avoid_print
//
// 盤中提醒檢查(macOS launchd,2026-08-08)。
//
// 為什麼要有這支:app 內的輪詢是前景計時器,關掉 app 就停了。macOS 有
// launchd 這種 OS 層排程器,可在 app 完全關閉時定時喚醒——與盤後
// `daily_update.dart` 同一套機制、同一個維護心智。
//
// 執行方式:launchd `StartCalendarInterval`(週一到五 09:00–13:30 每 5 分鐘,
// 共 275 條 entry)執行 `bin/intraday_alert_check.dart` 編出的 AOT 產物(見
// ops/launchd/install.sh)。手動測試可用 `dart run tool/intraday_alert_check.dart`。
// 假日與時段邊界由 IntradayPollSchedule 自行 no-op。
//
// **純 Dart 鐵律**:本檔 import 閉包不得含 flutter/easy_localization/
// flutter plugins(守門:test/tool/tool_chain_pure_dart_test.dart)。
// 通知因此不能用 flutter_local_notifications,改用 macOS 原生 osascript。
import 'dart:io';

import 'package:daredevil/core/utils/log_rotation.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/core/utils/taiwan_time.dart';
import 'package:daredevil/core/utils/build_stamp.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/intraday_quote_client.dart';
import 'package:daredevil/domain/services/alert/claimed_alert_delivery.dart';
import 'package:daredevil/domain/services/alert/intraday_alert_monitor.dart';
import 'package:daredevil/domain/services/alert/intraday_poll_schedule.dart';
import 'package:daredevil/core/utils/device_time.dart';
import 'package:meta/meta.dart';

import 'tool_db.dart';

/// 把 offset 印成 `+8` / `+5:30` —— `inHours` 會截斷半小時時區
/// (印度 +5:30 印成 +5、紐芬蘭 −3:30 印成 −3),診斷值不精確
/// (2026-08-08 四次審查)。
String _offsetLabel(Duration d) {
  final sign = d.isNegative ? '-' : '+';
  final a = d.abs();
  final m = a.inMinutes % 60;
  return m == 0
      ? '$sign${a.inHours}'
      : '$sign${a.inHours}:${m.toString().padLeft(2, '0')}';
}

/// 報價覆蓋率低於此值視為本輪不可信(部分失敗不得以 ok 收場)
const double _minQuoteCoverage = 0.8;

String _unresolvableSuffix(MonitorResult r) =>
    r.symbolsUnresolvable > 0 ? ',⚠️ ${r.symbolsUnresolvable} 檔不在主檔無法監控' : '';

/// 拿到了但不是今天的報價,沒有拿去比價。
String _notTodaySuffix(MonitorResult r) {
  final notToday = r.quotesFetched - r.quotesToday;
  return notToday > 0 ? ',$notToday 檔的報價不是今天的' : '';
}

/// 沒有觸價那一輪的心跳內容。
///
/// 一檔今天的報價都沒有時不能寫成「無觸價」:那一輪什麼都沒比。這不算
/// 故障,停市日(日曆沒標的,例如颱風)與剛開盤的幾秒都會這樣。
@visibleForTesting
String quietRoundState(MonitorResult r) {
  final errorKinds = r.quoteErrors.toSet().length;
  final noneToday = r.quotesFetched > 0 && r.quotesToday == 0;
  return '${r.symbolsUnresolvable > 0 ? 'PARTIAL' : 'ok'}'
      '(${noneToday ? '證交所今天尚無報價' : '無觸價'}'
      ',報價 ${r.quotesFetched}/${r.symbolsWanted}${_notTodaySuffix(r)}'
      '${errorKinds == 0 ? '' : ',抓取錯誤 $errorKinds 種'}'
      '${_unresolvableSuffix(r)})';
}

bool _isLowCoverage(MonitorResult r) =>
    r.symbolsWanted > 0 &&
    r.quotesFetched / r.symbolsWanted < _minQuoteCoverage;

String _coverageShortfall(MonitorResult r) =>
    '報價僅 ${r.quotesFetched}/${r.symbolsWanted},'
    '未達 ${(_minQuoteCoverage * 100).toStringAsFixed(0)}% 覆蓋';

/// 抓取錯誤的前兩種,接在心跳最後面。
String _errorDetail(MonitorResult r) {
  final errorKinds = r.quoteErrors.toSet();
  return errorKinds.isEmpty ? '' : ': ${errorKinds.take(2).join(' | ')}';
}

/// 覆蓋率不足、拿到的裡面也沒有觸價那一輪的心跳內容。
@visibleForTesting
String lowCoverageState(MonitorResult r) =>
    'PARTIAL(${_coverageShortfall(r)},本輪不可信'
    '${_notTodaySuffix(r)}${_unresolvableSuffix(r)}${_errorDetail(r)})';

Future<void> main(List<String> args) async {
  AppLogger.forceOutput = true; // CLI:繞過 assert gate
  // 日誌自輪替(2026-08-08):不用 newsyslog——那要在 /etc 放一個未版控、
  // 換機就消失的設定檔,正是今天咬過我們兩次的那類東西
  //
  // 這支的 stdout 與 stderr **都**落在同一個檔案:plist 的
  // ProgramArguments 是 `{ ... } >> daredevil-intraday.log 2>&1`,而該
  // plist 沒有 StandardOutPath(實測 grep 為 0)。StandardErrorPath 指的
  // `daredevil-intraday.launchd.log` 只收「重導生效之前」launchd/zsh 自己
  // 的錯誤,實測 0 bytes——所以只需輪替這一個。
  //
  // ⚠️ 三次審查時我對這裡下了**相反的結論**(以為 stderr 沒被保護、加了
  // 一圈對 .launchd.log 的輪替),那是沒查 plist 就推論。daily 那支才真的
  // 有獨立的 StandardOutPath/StandardErrorPath,兩個都要輪替。
  LogRotation.rotateIfNeeded(
    '${Platform.environment['HOME']}/Library/Logs/daredevil-intraday.log',
  );

  final now = TaiwanTime.now();
  final force = args.contains('--force');

  // ⚠️ launchd 的 StartCalendarInterval 用**系統本地時間**喚醒,而盤中
  // 判定用台北時間——機器換時區時兩者會錯開(2026-08-08 三次審查)。
  // macOS 的「自動依位置設定時區」預設開啟,所以出差時它會自己改,
  // 使用者不會做任何動作。實測覆蓋率:東京/曼谷 78%、倫敦/紐約 0%。
  //
  // 不修喚醒時段(那要改 275 條 plist entry 或大幅增加喚醒次數),而是
  // 讓故障**自己講出來**:漏接提醒的症狀與「今天沒股票觸價」完全一樣,
  // 使用者會得出錯誤結論。這個專案反覆吃虧的正是這一類偽裝成正常的故障。
  final localOffset = DeviceTime.now().timeZoneOffset;
  const taipeiOffset = Duration(hours: 8);
  final tzMismatch = localOffset != taipeiOffset;

  // 心跳:每輪都留一行帶時戳的紀錄。原本非交易時段靜默 exit,結果
  // 「正常 no-op」與「dart 啟動就炸」在日誌上長得一模一樣——那正是本
  // 專案自動更新靜默斷 13 天的形狀(2026-08-08 端到端驗證指出)。
  // 55 次/日;輪替由 LogRotation 自己做(見檔首 import)。
  void beat(String state) => print(
    '[intraday_alert] ${now.toIso8601String().substring(0, 16)} $state'
    // 時區不符時每一行都帶警告——只印一次會被埋在 55 行裡面
    '${tzMismatch ? ' ⚠️TZ(本地 UTC'
              '${_offsetLabel(localOffset)},台北 UTC+8'
              '——launchd 依本地時間喚醒,喚醒時段已與台股盤中錯開)' : ''}'
    // 每行都帶版本,而不是啟動時印一次:heartbeat 的用途就是事後翻任
    // 一行都能還原當時狀態,版本正是其中一項(2026-08-15 CLI 落後 3 天)
    ' [${buildStamp()}]',
  );

  if (!force && !IntradayPollSchedule.isMarketHours(now)) {
    beat('skip(非交易時段)');
    exit(0);
  }

  final dbPath =
      '${Platform.environment['HOME']}'
      '/Library/Containers/com.neo.afterclose/Data/Documents/afterclose.sqlite';
  if (!File(dbPath).existsSync()) {
    // 心跳:沒有這行,監控看到的是「零筆匹配」——與「job 沒被排到」
    // 完全無法區分(2026-08-08 三次審查 M-2)
    beat('FAIL(DB 不存在)');
    stderr.writeln('[intraday_alert] DB 不存在: $dbPath');
    exit(1);
  }

  AppDatabase? database;
  try {
    database = openToolDatabase(
      dbPath,
      // app DB 的非 user-input 表全是 derived data,fingerprint reset
      // 可接受(隔天 syncer 重抓);校準鏈的 calibration.db 不得如此
      allowSchemaReset: true,
    );
    // --force 時印出判定過程:靜默成功無法證明 API 真的打通了
    if (force) {
      final pending = (await database.getActiveAlerts())
          .where((a) => a.triggeredAt == null)
          .toList();
      print('[intraday_alert] 待監控 ${pending.length} 筆');
      for (final a in pending) {
        print(
          '  ${a.symbol} ${a.alertType} ${a.targetValue} (${a.note ?? '-'})',
        );
      }
    }

    // 🔴 通知管道必須先確認可用,再檢查(2026-08-08 code review A2)。
    // check() 會把觸價的提醒標成已觸發且停用;若之後才發現 osascript
    // 發不出去,提醒就被靜默燒掉——使用者沒收到,收盤路徑也看不到它。
    if (!await _notificationChannelWorks()) {
      beat('FAIL(通知管道不可用)');
      stderr.writeln('[intraday_alert] 通知管道不可用,本輪不檢查(避免燒掉提醒)');
      await database.close();
      exit(1);
    }

    final code = await checkOnce(
      database: database,
      client: IntradayQuoteClient(),
      now: now,
      beat: beat,
      notify: _notify,
      force: force,
    );
    await database.close();
    exit(code);
  } catch (e, s) {
    // 堆疊直接寫進 stderr,與 beat 同一個日誌檔,故障現場可直接 grep
    beat('FAILED');
    stderr.writeln('[intraday_alert] FAILED: $e');
    stderr.writeln(s);
    exit(1);
  } finally {
    // ⚠️ 此區塊在多數路徑**不會執行**:上面每個分支都直接 exit(),而
    // exit() 立即終止 process(2026-08-08 三次審查 M-5)。留著只為了
    // 覆蓋「例外向上逃逸」這條路。**不要把非冪等的清理放進來**——
    // 它讀起來像有清理,實際多半沒跑。真正的關閉在各 exit() 之前。
    await database?.close();
  }
}

/// 比一輪、發通知、留一行心跳，回傳結束碼。
@visibleForTesting
Future<int> checkOnce({
  required AppDatabase database,
  required IntradayQuoteClient client,
  required DateTime now,
  required void Function(String state) beat,
  required Future<bool> Function({required String title, required String body})
  notify,
  bool force = false,
}) async {
  final result = await IntradayAlertMonitor(
    database: database,
    client: client,
  ).check(now: now);
  final fired = result.fired;

  if (force) {
    print(
      '[intraday_alert] 取得報價 '
      '${result.quotesFetched}/${result.symbolsWanted} 檔'
      '${_notTodaySuffix(result)}',
    );
  }
  // 抓取錯誤明細一律進 stderr(同一份日誌檔):2026-08-11/12 共 21 輪
  // 早盤失敗只留下「報價全滅」四個字,分不出 timeout/DNS/連線重置/限流
  // ——對症才有藥,型別是第一線索
  for (final e in result.quoteErrors.toSet()) {
    stderr.writeln('[intraday_alert]   ↳ $e');
  }
  if (result.symbolsWanted > 0 && result.quotesFetched == 0) {
    beat('FAIL(報價全滅${_errorDetail(result)})');
    // 報價全滅 ≠ 沒到價:這是故障,要能從 exit code 看出來
    stderr.writeln('[intraday_alert] 報價全數失敗,本輪判定不可信');
    return 1;
  }
  // 覆蓋率不足只標明、不提早結束:沒比到的要看得見(有觸價**不代表**本輪
  // 可信),但拿到的報價本身有效,到價的已經被 check() 認領,不通知就結束的話
  // 要等認領逾期才會重比。
  final lowCoverage = _isLowCoverage(result);
  if (lowCoverage) {
    stderr.writeln(
      '[intraday_alert] 報價覆蓋不足,${result.symbolsWanted - result.quotesToday} '
      '檔未被評估',
    );
  }

  // 主檔查不到的提醒:不影響其他檔的報價可信度(fired 照常通知),但
  // 本輪不能以 ok 收場——那些提醒既不觸發也不報錯,唯一的可見性就是這裡。
  final unres = result.symbolsUnresolvable;
  if (unres > 0) {
    stderr.writeln(
      '[intraday_alert] $unres 檔提醒的 symbol 不在主檔(下市/停用/主檔異常),'
      '該提醒永遠不會觸發——請檢查提醒清單',
    );
  }

  if (fired.isEmpty) {
    beat(lowCoverage ? lowCoverageState(result) : quietRoundState(result));
    return lowCoverage || unres > 0 ? 1 : 0;
  }

  var notified = 0;
  var unrecorded = 0;
  for (final f in fired) {
    final direction = f.alert.alertType == 'ABOVE' ? '突破' : '跌破';
    final label =
        f.alert.note ?? '$direction ${f.alert.targetValue.toStringAsFixed(2)}';
    final delivery = await deliverClaimedAlert(
      database: database,
      alert: f.alert,
      claimStamp: f.claimStamp,
      notify: () => notify(
        title: '${f.quote.symbol} ${f.quote.name} $label',
        body:
            '現價 ${f.quote.price.toStringAsFixed(2)}'
            '(${f.quote.changePercent >= 0 ? '+' : ''}'
            '${f.quote.changePercent.toStringAsFixed(2)}%)'
            ' · ${f.quote.time ?? ''}',
      ),
    );
    if (delivery.sent) {
      notified++;
    } else {
      stderr.writeln('[intraday_alert] 沒通知出去: ${f.alert.symbol}');
    }
    if (!delivery.recorded) unrecorded++;
  }
  // ⚠️ 措辭不可斷言「已送達」:osascript 即使通知被 Focus 模式或系統
  // 設定抑制也回 exit 0,我們只知道它「接受」了,不知道使用者看到沒。
  // 任何降級(通知沒全數被接受、結果沒寫進資料庫、認領中斷、有檔監控不到、
  // 覆蓋率不足)都冠 PARTIAL——這支檔案的慣例是「事後翻任一行 beat 都能還原
  // 當時狀態」,grep PARTIAL 的監控不該漏掉「有觸價但同輪也有降級」的輪次
  final degraded =
      lowCoverage ||
      unres > 0 ||
      notified != fired.length ||
      unrecorded > 0 ||
      result.claimInterrupted;
  beat(
    '${degraded ? 'PARTIAL: ' : ''}'
    '觸價 ${fired.length} 筆,osascript 接受 $notified 筆(未確認送達)'
    '${unrecorded > 0 ? ',$unrecorded 筆的結果沒寫進資料庫' : ''}'
    '${result.claimInterrupted ? ',其餘到價的認領失敗、下一輪再比' : ''}'
    '${_notTodaySuffix(result)}${_unresolvableSuffix(result)}'
    '${lowCoverage ? ',${_coverageShortfall(result)}${_errorDetail(result)}' : ''}',
  );
  return degraded ? 1 : 0;
}

/// macOS 原生通知。CLI 不能用 flutter_local_notifications(純 Dart 鐵律),
/// osascript 是不需額外相依、在 app 關閉時也能發通知的原生管道。
///
/// 字串以雙引號包入 AppleScript,故需轉義 `\` 與 `"`;股票名稱理論上
/// 不含這些字元,但通知內容來自外部 API,不做假設。
Future<bool> _notify({required String title, required String body}) async {
  // 換行會截斷 AppleScript 字串字面值(2026-08-08 code review):note 由
  // 使用者輸入,不能假設單行
  String esc(String s) => s
      .replaceAll(r'\', r'\\')
      .replaceAll('"', r'\"')
      .replaceAll('\n', ' ')
      .replaceAll('\r', ' ');
  final script =
      'display notification "${esc(body)}" '
      'with title "Daredevil" subtitle "${esc(title)}"';
  final result = await Process.run('osascript', ['-e', script]);
  if (result.exitCode != 0) {
    stderr.writeln('[intraday_alert] 通知失敗: ${result.stderr}');
    return false;
  }
  return true;
}

/// 開跑前先確認 osascript 可用——寧可不檢查,也不要檢查完才發現叫不出來
Future<bool> _notificationChannelWorks() async {
  try {
    final r = await Process.run('osascript', ['-e', 'return 1']);
    return r.exitCode == 0;
  } catch (_) {
    return false;
  }
}
