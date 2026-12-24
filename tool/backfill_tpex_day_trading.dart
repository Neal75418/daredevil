// tool/backfill_tpex_day_trading.dart
//
// CLI tool — print 為預期輸出，關閉 avoid_print lint。
// ignore_for_file: avoid_print
//
// 上櫃當沖歷史回補（一次性）
//
// ## 為什麼需要這支
//
// 上櫃官方端點 `/www/zh-tw/intraday/stat` 其實吃 `date` 參數：2026-09-26
// 以 `date=YYYY/MM/DD` 實測可取歷史，回到 2024-01。先前 2026-08-23 曾測過
// 六個不同日期回傳同一份資料（md5 相同），當時原因未查明（可能是帶的日期
// 格式不對）。每日更新已會自動回補 40 天內的缺漏（見
// `MarketDataUpdater._backfillMissingTradingDays`）；40 天窗內、追蹤起始日
// 以後未定案的日子由 `MarketDayRefetcher` 每輪自動重抓，滑出窗外則靠
// `tool/refetch_market_days.dart` 手動觸發，同樣走官方端點。
//
// 官方端點實測可回溯到 2024-01（更早未驗證，不是驗證過涵蓋不到）。8/21
// 前上櫃當沖覆蓋率偏低的那段在已驗證範圍內，改用 `tool/
// refetch_market_days.dart --dataset dayTrading --market TPEx` 免額度即
// 可補，不需要本工具。本工具只在**更久以前**（2024-01 以前）使用：可先
// 用上述修復工具試，不行再走 FinMind `TaiwanStockDayTrading` 逐檔（實測
// 回到 2020-03，欄位與兩市場官方逐位元相符）。免付費層不支援不帶 data_id
// 的全市場查詢，只能逐檔——但單檔一次呼叫可拉整段區間，所以成本是
// 「檔數」而非「檔數 × 天數」。
//
// ## 使用方式
//
//   # 先看要打幾次、不動任何東西
//   dart run tool/backfill_tpex_day_trading.dart --dry-run
//
//   # 實跑（預設只補流動性夠的股票；--all 補全部上櫃股）
//   dart run tool/backfill_tpex_day_trading.dart --years 2
//
//   --db <path>     預設 app DB；calibration 用 tool/calibration.db
//   --years N       回補年數，預設 2
//   --limit N       最多處理幾檔（分批跑用）
//   --all           不套流動性門檻
//   --dry-run       只印計畫，不打 API 不寫 DB
//
// ## 額度
//
// FinMind free tier 600 次/小時。每檔 1 次呼叫。預設範圍（流動性達標的上櫃股）
// 實測約 248 檔 ≈ 25 分鐘。**它會排擠當天的上櫃歷史價回補**（那也吃 FinMind），
// 所以刻意做成獨立手動 CLI，不塞進每日更新。
//
// ## 退出碼
//
//   0  完成（含個別股票失敗，會列在最後統計）
//   1  全數失敗，或 DB 寫入失敗就地停止
//   2  參數/環境問題（token 未設、DB 不存在）
//   4  觸及 FinMind 額度上限——**就地停止**，等一小時後重跑
//   6  DB schema fingerprint 不符（未開 DB）
//
// ## Resume
//
// 每檔跑完即寫入。判斷邏輯分兩種情境：
//   - **有缺口**（該市場某些交易日完全沒有當沖列）→ 全部重打。FinMind 逐檔
//     計費、單次可拉整段區間，補 3 天與補全部同價，沒有只補幾天的省法。
//   - **無缺口** → 走總列數判斷，處理「首次回補被中斷」的續跑。
//
// 只看總列數會讓 CLI 對缺口無效：漏最近 3 天的股票總列數仍遠超門檻，
// 會被判成「已有足量歷史」而跳過。
import 'dart:io';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/day_trading_ratio.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/finmind_client.dart';
import 'package:daredevil/core/utils/device_time.dart';

import 'tool_db.dart';
import 'package:drift/drift.dart' show Value;

/// 單檔視為「已回補」的最少列數比例（相對於預期交易日數）
const _resumeCoverageRatio = 0.8;

/// 每檔之間的間隔——600/hr = 每 6 秒 1 次，取 6.2 秒留餘裕
const _callInterval = Duration(milliseconds: 6200);

/// ⚠️ `main` 的回傳值 Dart **不看**——只有 `exit()` 或 `io.exitCode` 才設
/// 得了 process exit code(2026-08-29 稽核實測:`Future<int> main` return 4
/// 的 process 實際 exit 0)。本檔的 0/1/2/4 曾經全是空話:限流中止、
/// token 未設、DB 不存在、全數失敗一律對呼叫端呈現為成功,而 docstring
/// 建議的 `until ...; do sleep 3600; done` 重跑迴圈會在第一輪就結束。
/// 保持這個分工:`main` 只負責把 [runTpexDayTradingCli] 的碼交給 exit()。
Future<void> main(List<String> args) async {
  exit(await runTpexDayTradingCli(args));
}

/// CLI 本體。回傳 exit code(0 成功 / 1 全數失敗或寫入失敗 / 2 前置條件缺 /
/// 4 限流中止 / 6 schema fingerprint 不符)。
Future<int> runTpexDayTradingCli(List<String> args) async {
  final dryRun = args.contains('--dry-run');
  final all = args.contains('--all');
  final years = _intArg(args, '--years') ?? 2;
  final limit = _intArg(args, '--limit');
  final dbPath =
      _strArg(args, '--db') ??
      '${Platform.environment['HOME']}/Library/Containers/'
          'com.neo.afterclose/Data/Documents/afterclose.sqlite';

  final unknown = unknownFlags(args);
  if (unknown.isNotEmpty) {
    stderr.writeln('❌ 未知旗標: ${unknown.join(", ")}');
    stderr.writeln('   已知: ${_knownFlags.join(", ")}');
    return 2;
  }
  final dangling = danglingValueFlags(args);
  if (dangling.isNotEmpty) {
    stderr.writeln('❌ 這些旗標需要值但出現在參數最末: ${dangling.join(", ")}');
    return 2;
  }

  final token = Platform.environment['FINMIND_TOKEN'];
  if (token == null || token.isEmpty) {
    stderr.writeln('❌ FINMIND_TOKEN 未設');
    return 2;
  }
  if (!File(dbPath).existsSync()) {
    stderr.writeln('❌ DB 不存在: $dbPath');
    return 2;
  }

  final end = DateContext.normalize(DeviceTime.now());
  final start = DateTime(end.year - years, end.month, end.day);
  print('📦 DB: $dbPath');
  print('📅 區間: ${_ymd(start)} → ${_ymd(end)}（$years 年）');

  final AppDatabase db;
  try {
    db = openToolDatabase(dbPath);
  } on SchemaFingerprintMismatch catch (e) {
    stderr.writeln(e.message);
    return 6;
  }
  try {
    final stocks = await db.getStocksByMarket(MarketCode.tpex);
    final active = stocks.where((s) => s.isActive).toList();
    print('📊 上櫃股: ${active.length} 檔（active）');

    // 流動性篩選：只補會進評分候選的股票。三年前熱、現在冷的會被漏掉，
    // 但當沖過熱本來就集中在活躍股，而且額度是實打實的成本。
    var targets = active.map((s) => s.symbol).toList();
    if (!all) {
      final liquid = <String>[];
      for (final s in targets) {
        final rows = await db.getPriceHistory(
          s,
          startDate: end.subtract(const Duration(days: 30)),
        );
        if (rows.length < 15) continue;
        final turnovers =
            rows
                .where((r) => r.volume != null)
                .map((r) => (r.close ?? 0) * r.volume!)
                .toList()
              ..sort();
        if (turnovers.isEmpty) continue;
        final median = turnovers[turnovers.length ~/ 2];
        if (median >= ApiConfig.dayTradingBackfillMinMedianTurnover) {
          liquid.add(s);
        }
      }
      print(
        '💧 流動性達標: ${liquid.length} 檔'
        '（20 日中位成交值 ≥ ${ApiConfig.dayTradingBackfillMinMedianTurnover ~/ 10000} 萬）',
      );
      targets = liquid;
    }

    // Resume / 缺口偵測
    //
    // **不能只看總列數**。判「該檔已有 N 列就跳過」是為「中斷後續跑」設計的，
    // 但最常見的用途其實是補缺口——漏掉最近 3 天的股票總列數仍遠超門檻，
    // 會被判定「已有足量歷史」而跳過，於是 CLI 對缺口完全無效。
    //
    // 改判「該市場有哪些交易日缺當沖」：有缺口就全部重打（FinMind 逐檔計費、
    // 單次可拉整段區間，補 3 天與補全部同價，沒有只補幾天的省法）。
    // 無缺口時才走總列數判斷，處理「首次回補被中斷」的情境。
    final gaps = await db.findDayTradingGapDates(
      market: MarketCode.tpex,
      since: start,
    );
    final List<String> todo;
    if (gaps.isNotEmpty) {
      final shown = gaps.take(5).map(_ymd).join(', ');
      print(
        '🕳  缺口: ${gaps.length} 個交易日無上櫃當沖'
        '（$shown${gaps.length > 5 ? " …" : ""}）→ 全部重打',
      );
      todo = targets;
    } else {
      final expectedRows = (years * 250 * _resumeCoverageRatio).round();
      final pending = <String>[];
      for (final s in targets) {
        final have = await db.getDayTradingHistory(s, startDate: start);
        if (have.length < expectedRows) pending.add(s);
      }
      todo = pending;
      print('⏭  無缺口；已有足量歷史、跳過: ${targets.length - todo.length} 檔');
    }

    final work = limit == null ? todo : todo.take(limit).toList();
    final mins = (work.length * _callInterval.inMilliseconds / 60000).ceil();
    print('🎯 要打 API: ${work.length} 檔 ≈ $mins 分鐘');

    if (dryRun) {
      print('🧪 --dry-run：不打 API、不寫 DB');
      if (work.isNotEmpty) {
        print('   前 5 檔: ${work.take(5).join(", ")}');
      }
      return 0;
    }
    if (work.isEmpty) {
      print('✅ 無事可做');
      return 0;
    }

    final finMind = FinMindClient()..token = token;
    var done = 0;
    var rowsWritten = 0;
    var failed = 0;
    var skippedNoPrice = 0;

    for (final symbol in work) {
      try {
        final data = await finMind.getDayTrading(
          stockId: symbol,
          startDate: _ymd(start),
          endDate: _ymd(end),
        );
        if (data.isNotEmpty) {
          // **必須算出比例才寫**。校準 replay 只吃 dayTradingRatio，
          // ratio 為 null 的列直接略過（replay_calibrator.dart 的
          // 「不補 0」設計——補了會讓「沒資料」與「當沖 0%」變同一件事）。
          // 只寫原始量值等於回補了幾萬列卻一列都用不到。
          //
          // 分母＝價格表同日總量。上櫃價格歷史從 2025-06 才有，更早的日子
          // 算不出比例——那些列**不寫**，寧可沒資料也不要寫入校準看不見的列。
          final prices = await db.getPriceHistory(
            symbol,
            startDate: start,
            endDate: end,
          );
          final volByDay = <String, double>{
            for (final p in prices)
              if (p.volume != null && p.volume! > 0)
                _ymd(p.date): p.volume!.toDouble(),
          };

          final entries = <DayTradingCompanion>[];
          for (final d in data) {
            final total = volByDay[d.date];
            if (total == null) {
              skippedNoPrice++;
              continue;
            }
            final ratio = computeDayTradingRatio(
              tradeVolume: d.volume,
              totalVolume: total,
            )!; // total 已排除 null 與 ≤ 0（volByDay 只收 volume > 0）
            entries.add(
              DayTradingCompanion.insert(
                symbol: d.stockId,
                date: DateTime.parse(d.date),
                buyVolume: Value(d.buyAmount),
                sellVolume: Value(d.sellAmount),
                dayTradingRatio: Value(ratio),
                tradeVolume: Value(d.volume),
              ),
            );
          }
          if (entries.isNotEmpty) {
            await db.upsertDayTradingPreservingRatio(entries);
            rowsWritten += entries.length;
          }
        }
        done++;
        if (done % 10 == 0 || done == work.length) {
          print(
            '   $done/${work.length} 檔，累計 $rowsWritten 列'
            '${failed > 0 ? "，失敗 $failed" : ""}',
          );
        }
      } on RateLimitException catch (e) {
        // **fail fast**：額度用完後，剩下的每一檔都會失敗，而迴圈仍會為每檔
        // 等 6.2 秒——在第 100 檔撞到上限意味著多空轉 12 分鐘才收工。
        // 而且此時 DB 是半成品，下次重跑會因「有缺口」而整批重打（再 220 次），
        // 不是只補剩下那些。停在這裡讓你知道要等額度回復再繼續。
        stderr.writeln('   ⛔ $symbol 觸及 FinMind 額度上限: $e');
        stderr.writeln('      已完成 $done/${work.length} 檔，就地停止。');
        stderr.writeln('      額度為 sliding 1 小時窗，等一小時後重跑即可。');
        return 4;
      } on DatabaseException catch (e) {
        // 寫入失敗與網路失敗不同級(稽核 #13):前者通常是系統性的
        // (schema 不符、磁碟滿、鎖住),一路 failed++ 下去等於用 248 次
        // 6.2 秒的間隔把同一個錯誤重演 248 遍,最後還印「✅ 完成」。
        stderr.writeln('   ⛔ $symbol DB 寫入失敗,就地停止: $e');
        stderr.writeln('      已完成 $done/${work.length} 檔。');
        return 1;
      } catch (e) {
        failed++;
        stderr.writeln('   ⚠️ $symbol 失敗: $e');
      }
      if (done + failed < work.length) await Future.delayed(_callInterval);
    }

    print(
      '✅ 完成: $done 檔成功、$failed 檔失敗，寫入 $rowsWritten 列'
      '${skippedNoPrice > 0 ? "，跳過 $skippedNoPrice 列（該日無價格、算不出比例）" : ""}',
    );
    return failed > 0 && done == 0 ? 1 : 0;
  } finally {
    await db.close();
  }
}

/// 已知旗標——未列出的一律拒絕(稽核 #13)。
///
/// `_strArg` 對「旗標在最末」與「旗標不存在」都回 null,於是
/// `--database /path/to/calibration.db` 這種打錯字會**默默落回預設值,
/// 也就是 production app DB**。無聲寫錯資料庫,而參數看起來像被接受了。
const _knownFlags = {'--dry-run', '--all', '--years', '--limit', '--db'};

/// 回傳未知旗標(以 `--` 開頭且不在白名單內)。
List<String> unknownFlags(List<String> args) => [
  for (final a in args)
    if (a.startsWith('--') && !_knownFlags.contains(a)) a,
];

/// 帶值旗標出現在最末(取不到值)——與「沒給這個旗標」必須分得出來。
List<String> danglingValueFlags(List<String> args) => [
  for (final name in const ['--years', '--limit', '--db'])
    if (args.contains(name) && args.indexOf(name) + 1 >= args.length) name,
];

int? _intArg(List<String> args, String name) {
  final i = args.indexOf(name);
  if (i < 0 || i + 1 >= args.length) return null;
  return int.tryParse(args[i + 1]);
}

String? _strArg(List<String> args, String name) {
  final i = args.indexOf(name);
  if (i < 0 || i + 1 >= args.length) return null;
  return args[i + 1];
}

String _ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';
