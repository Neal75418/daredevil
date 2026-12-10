# 董監持股：一個月一筆、補上增減 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 董監持股每檔每個資料月只留一筆並存跟上個月比的股數增減；讀增減的規則、提醒、籌碼強度與個股頁改用它。

**Architecture:** 同步時多解析「資料年月」，寫入前讀既有的這個月與上個月算增減；既有資料在 `beforeOpen` 用一個手動的 `BEGIN IMMEDIATE` transaction 重建表。增減的算法（`lib/core/utils/insider_shares.dart`）由同步與遷移共用；連續減持、顯著增持、董監提醒共用一個純函式（`lib/domain/services/insider_signal.dart`），以評分日（提醒是評估當下）為上界。

**Tech Stack:** Flutter / Dart 3、Drift 2.32、Riverpod 3、easy_localization、mocktail、`package:sqlite3`（dev dependency，測試看 rollback 後的檔案用）。

**Spec:** `docs/plans/2026-12-10-insider-holding-monthly-design.md`

## Global Constraints

- implementer 不 commit。每個 Task 完成後送 `pr-review-toolkit:code-reviewer`（opus）審，Critical／Important 修完再審，不設輪數上限，第 3 輪還有 Critical／Important 先停下報告；審完停下，等 user 說「提交」才 commit（Conventional Commits，英文前綴、繁中描述，fix 要有內文，不加 Co-Authored-By；用 `git add -- <明列路徑>`、`git commit -F <檔>`）。
- **Task 2＋3 提交之前**：不 `flutter run`、不開新版 GUI、不跑預設開容器 DB 的 `dart run tool/...`（`daily_update`、`intraday_alert_check`、`refetch_market_days`、`backfill_*`、`recalibrate` 等）。DB 一律用測試的暫存檔或 `AppDatabase.forToolFile(<副本>)`。`dart compile kernel` 只編譯，可以跑。
- **Task 2 與 Task 3 分開送審、合成一個 commit**：Task 2 審完不停下、不提交，接著做 Task 3；Task 3 審完才停下等「提交」，兩個 Task 一起提交。原因：一提交，post-commit hook 就重編 CLI，下一次 launchd 執行（每日更新 15:30、21:30，盤中提醒檢查）就會遷移真的 DB；若 Task 2 單獨提交，到 Task 3 提交前的每一輪評分會用「去重後的資料＋舊的比例判斷」，連續減持改按月份觸發（10 月約 37 檔、含發行股數造成的假減持），寫進 `daily_reason` 與規則績效統計；兩個 Task 又共用好幾個檔案，事後切不成兩個 commit。
  - Task 2 審完時記下工作樹的 tree：`GIT_INDEX_FILE=<帳本的絕對路徑>/t2.index git add -A && GIT_INDEX_FILE=<同一路徑> git write-tree`（用絕對路徑：相對路徑會落在 repo 根目錄；不動真的 index 與工作樹）；Task 3 送審時用同法記 T3，審查範圍給 `git diff <T2> <T3>`。
  - Task 4 另外提交：它只改籌碼強度（只有個股頁的 `stock_chip_loader.dart` 用）與畫面，過渡期只影響期間重編過的 GUI 顯示。
  - 提交 Task 2＋3 前請 user 關掉舊版 GUI，或至少不從它觸發更新（舊版寫入董監資料會撞 NOT NULL，那一輪記 PARTIAL）。
- 資料月份一律用「年 × 12 ＋ 月 − 1」的月序比較（`insiderMonthIndex`）；不用 SQLite 的日期函式（`strftime` 會先換成 UTC）。
- 百分點一律寫成 `change * 100 / issued`（先乘再除，0.2 的邊界才會精確等於 `-0.2`）。
- 門檻：`FundamentalParams.insiderMinChangePct = 0.2`（新）、`FundamentalParams.insiderMaxDataAgeMonths = 2`（新）、`FundamentalParams.insiderSignificantBuyingThreshold = 5.0`、`FundamentalParams.insiderSellingStreakMonths = 3`、`ChipScoringParams.insiderBuyBonus = 12`／`insiderSellPenalty = -12`（沿用）。新常數的 doc 寫明依據（見設計「門檻怎麼定」）。
- `lib/core/` 不得 import 上層（守門 `test/core/core_layer_purity_test.dart`）；`insider_signal.dart` 會進盤中提醒 CLI 的 import 閉包，不得 import flutter（守門 `test/tool/tool_chain_pure_dart_test.dart`）。
- 測試要「現在」一律用 `DeviceTime.now()`；固定日期的資料一律把 `asOf`／clock 明傳進去。測試裡的資料月份明寫（`dataYear:`／`dataMonth:`），不從日期推。
- 每條新測試先看到它紅。新加的每個判斷條件（日期守衛、月份連續、合計門檻、資料太舊、持股 ≤ 0、整家跳過、整個市場丟例外）各拔一次看相關測試紅；突變在 repo 的複本跑，不在 live repo 改：`rsync -rl` 到 scratchpad，排除 `.superpowers/`、`tool/calibration.db*`、`build/`、`.git/`，`.dart_tool/` 只留 `hooks_runner/shared/`（sqlite3 的 build hook 從那裡拿原生庫，沒有就要連網重下載）：`--include='/.dart_tool/' --include='/.dart_tool/hooks_runner/' --include='/.dart_tool/hooks_runner/shared/***' --exclude='/.dart_tool/**'`；複本裡 `flutter pub get --offline`；突變腳本放帳本目錄，跑完刪複本。
- `flutter analyze` 0 issue（info 也擋）；Task 結束跑全套 `flutter test` 綠。
- 註解寫現在式，不寫改動歷史、日期、審查編號。
- 公開 repo：測試與文件不寫能反推持股的內容；代號用 `2330`、`2331`。量測與彩排只印計數與分布。
- 計畫帳本與腳本放 `.superpowers/sdd/2026-12-10-insider-holding-monthly-plan/`（git-ignored）。

## Review Focus

1. `date` 文字的時區寫法不同（台北機器 `+08:00`、CI `+00:00`、`DateTime.utc` 寫出的 `Z`）→ 遷移算出的資料月份相同，`date` 原字串原樣保留。Task 2 遷移測試涵蓋。
2. 跨年：1 月資料接前一年 12 月；2 月評分時前一年 12 月的資料仍算新、3 月就不算 → 同步、遷移、訊號三處一致。Task 2 的增減測試、Task 3 的訊號測試涵蓋。
3. 同一份資料同步兩次、或端點退回較早那次出表 → 資料不倒退、增減不疊加。Task 2 同步測試涵蓋。
4. 重放過去的評分日（評分日早於最新一次出表）→ 只看得到那天已公布的列。Task 3 的純函式與 DAO 測試涵蓋。
5. GUI 與 CLI 同時開 DB、另一方剛遷移完 → 這一方不重做、不掉資料；遷移中途失敗 → 整段 rollback、下次開 DB 再遷移成功。Task 2 遷移測試涵蓋。

---

### Task 1: 同步多解析資料年月

**Files:**
- Modify: `lib/core/utils/tw_parse_utils.dart`（加 `parseCompactRocYearMonth`）
- Modify: `lib/data/models/tpex/insider_aggregation.dart`、`lib/data/remote/insider_holding_aggregator.dart`
- Modify: `lib/data/models/twse/twse_insider_holding.dart`、`lib/data/models/tpex/tpex_insider_holding.dart`
- Modify: `lib/data/remote/twse_client.dart`（`_buildInsiderHoldingResults`）、`lib/data/remote/tpex_client.dart`（同段）
- Test: `test/core/utils/tw_parse_utils_test.dart`、`test/data/remote/insider_holding_aggregator_test.dart`（新）、`test/data/remote/api_fixture_parsing_test.dart`

**Interfaces:**
- Produces:
  - `TwParseUtils.parseCompactRocYearMonth(String? s) → ({int year, int month})?`：剛好 5 位數字、民國年 > 0、月 1～12，否則 null。`'11510'` → `(year: 2026, month: 10)`。
  - `InsiderAggregation` 多 `int dataYear`、`int dataMonth`。
  - `InsiderHoldingRatios` 多 `int dataYear, int dataMonth`。
  - `TwseInsiderHolding`／`TpexInsiderHolding` 多 `required int dataYear`、`required int dataMonth`。
  - `InsiderHoldingAggregator.aggregateRecords` 規則（只看「會被計入」的列，也就是通過 code filter 與「董事／監察人＋本人」的列）：
    - 每列解析出表日期（`parseCompactRocDate`）與資料年月（`parseCompactRocYearMonth`）；資料年月必須早於出表日期所在月份。
    - 一家公司只要有一列解析不到、資料年月不早於出表月份、或各列資料年月不一致 → 整家不放進結果；跳過的家數 > 0 時記一筆 `AppLogger.warning`（只寫家數）。
    - 有會被計入的列、但結果是空的 → 丟 `ParseException`（走 `executeRequest` 的 `on AppException rethrow`，到 repository 的單一來源失敗路徑）。沒有會被計入的列 → 照舊回空 map。
    - 出表日期取該公司第一列（照舊）。

- [ ] **Step 1：寫失敗的測試**
  - `tw_parse_utils_test`：`parseCompactRocYearMonth('11510') == (year: 2026, month: 10)`、`'11501'` → `(2026, 1)`；`null`、`''`、`'1151'`、`'115100'`、`'11513'`、`'11500'`、`'abcde'`、`'00010'` 都回 null。
  - `insider_holding_aggregator_test`（列用 map 組：`公司代號`、`公司名稱`、`職稱: '董事本人'`、`姓名`、`出表日期`、`資料年月`、`目前持股`、`設質股數`）：
    - `帶出資料年月與出表日期`：`1151120`／`11510` → `dataYear 2026`、`dataMonth 10`、`date == DateTime(2026, 11, 20)`。
    - `一列資料年月解析不到 → 整家跳過、其他公司照算`。
    - `一列出表日期解析不到 → 整家跳過`。
    - `各列資料年月不一致 → 整家跳過`。
    - `資料年月不早於出表月份 → 整家跳過`（`1151120`／`11511`）。
    - `不計入的列（例如經理人）資料年月壞掉不影響`。
    - `有董監列但每家都被跳過 → 丟 ParseException`（`throwsA(isA<ParseException>())`）。
    - `沒有董監列 → 回空 map、不丟`。
  - `api_fixture_parsing_test` 董監兩個案例各加 `expect(h.dataYear, 2026); expect(h.dataMonth, 5);`；另加兩案：把 fixture 每列的 `資料年月` 拿掉後 `TwseClient`／`TpexClient.getInsiderHoldings()` 丟 `ParseException`（不是 `NetworkException`）。

- [ ] **Step 2：跑測試確認紅**
  Run: `flutter test test/core/utils/tw_parse_utils_test.dart test/data/remote/insider_holding_aggregator_test.dart test/data/remote/api_fixture_parsing_test.dart`
  Expected: 編譯錯誤（`parseCompactRocYearMonth`、`dataYear` 未定義）。

- [ ] **Step 3：實作上面 Interfaces 列的內容**

- [ ] **Step 4：跑測試確認綠**；同一指令，Expected: 全綠。

- [ ] **Step 5：突變**：整家跳過、資料年月早於出表月份、整個市場丟例外三個條件各拔一次，對應測試要紅。

- [ ] **Step 6：全套與靜態檢查**
  Run: `flutter analyze && flutter test`
  Expected: `No issues found!`、全綠。

- [ ] **Step 7：送審、停下等「提交」**
  建議標題：`fix: 董監持股同步多解析資料年月，解析不到的公司整家跳過`

---

### Task 2: 資料表、既有資料遷移、同步寫增減

**Files:**
- Create: `lib/core/utils/insider_shares.dart`
- Modify: `lib/data/database/tables/market_data_tables.dart`（`InsiderHolding`）＋重產 `*.drift.dart`
- Modify: `lib/data/database/app_database.dart`（`ensureInsiderHoldingMonthly`、測試切入點、`beforeOpen` 呼叫點）
- Modify: `lib/data/database/dao/insider_holding_dao.dart`（兩處手寫 `InsiderHoldingEntry(...)` 改 `insiderHolding.map(row.data)`；加 `getInsiderHoldingsSinceDataMonth`）
- Modify: `lib/data/repositories/insider_repository.dart`（`syncAllInsiderHoldings` 寫入段）
- Modify（只補 `dataYear`／`dataMonth` 讓它編譯，資料月份明寫）：`test/data/database/retired_schema_cleanup_test.dart`、`test/data/database/dao/fundamental_as_of_test.dart`（7/10、7/24 兩列在同一個月，要給不同資料月）、`test/data/repositories/heatmap_repository_test.dart`、`test/data/repositories/insider_repository_test.dart`、`test/data/loaders/stock_chip_loader_test.dart`、`test/domain/services/chip_anomaly_service_test.dart`（前後兩期固定寫 `(2026, 10)`／`(2026, 9)`，不從「今天」推）、`test/domain/services/chip_analysis_service_test.dart`、`test/domain/services/update/insider_buying_change_unit_test.dart`、`test/presentation/providers/stock_detail_notifier_test.dart`、`test/presentation/screens/stock_detail/tabs/chip/insider_section_test.dart`、`test/presentation/screens/stock_detail/tabs/insider_tab_test.dart`
- Test: `test/core/utils/insider_shares_test.dart`（新）、`test/data/database/insider_holding_monthly_migration_test.dart`（新）、`test/data/repositories/insider_repository_sync_test.dart`（新）

**Interfaces:**
- Consumes：Task 1 的 `TwseInsiderHolding.dataYear`／`dataMonth`（TPEx 同）。
- Produces（`insider_shares.dart`，純 Dart、不 import 上層）：
  - `int insiderMonthIndex(int year, int month)` ＝ `year * 12 + month - 1`
  - `typedef InsiderMonthPoint = ({int year, int month, double? insiderRatio, double? sharesIssued});`
  - `double? insiderTotalShares(double? insiderRatio, double? sharesIssued)` ＝ `(insiderRatio * sharesIssued / 100).roundToDouble()`，任一 null 回 null
  - `double? insiderSharesChange(InsiderMonthPoint current, InsiderMonthPoint? previous)`：`previous` 為 null、月序不是剛好差 1、任一合計是 null 或 ≤ 0 → null；否則兩個合計相減
  - `double? insiderChangePct(double? sharesChange, double? sharesIssued)` ＝ `sharesChange * 100 / sharesIssued`；任一 null 或 `sharesIssued <= 0` → null
- Produces（資料表）：`InsiderHolding` 欄位依序 `symbol`、`dataYear`（`integer()()`）、`dataMonth`（`integer()()`）、`date`、`insiderRatio`、`pledgeRatio`、`sharesChange`、`sharesIssued`；`primaryKey => {symbol, dataYear, dataMonth}`；`idx_insider_holding_date` 保留。`InsiderHoldingCompanion.insert` 與 `InsiderHoldingEntry` 從此必填 `dataYear`、`dataMonth`。
- Produces（DAO）：`Future<List<InsiderHoldingEntry>> getInsiderHoldingsSinceDataMonth(int fromDataMonthIndex)`（月序 ≥ 參數的全部列）。
- Produces（`AppDatabase`）：
  - `@visibleForTesting Future<void> ensureInsiderHoldingMonthly()`
  - `enum InsiderHoldingMigrationStage { beforeTransaction, afterOldTableDropped }`
  - `@visibleForTesting static Future<void> Function(InsiderHoldingMigrationStage stage)? debugInsiderHoldingMigrationHook;`

- [ ] **Step 1：先證明手動 transaction 能讓 beforeOpen 的 DDL rollback（設計要求的第一步）**
  先改資料表、重產、把 DAO 兩處手寫建構改成 `insiderHolding.map(row.data)`（不改的話 `app_database.dart` 編不過）。`ensureInsiderHoldingMonthly` 先放骨架：Step 5 的 transaction 包裝＋建新表＋刪舊表＋切入點＋改名＋重建索引，搬資料先空著。
  在 `insider_holding_monthly_migration_test.dart` 先寫第 10 案的 rollback 那一半：主鍵仍是 `{symbol, date}`、列數不變、沒有 `insider_holding_new`；拿掉切入點再開一次不拋錯。跑到綠才往下；紅的話停下回報，不換做法硬過。「遷移後列數＝去重數」的斷言到 Step 3 再加。

- [ ] **Step 2：寫 `insider_shares_test` 並看它紅**
  - `insiderMonthIndex(2026, 1) - insiderMonthIndex(2025, 12) == 1`
  - `insiderTotalShares(8.0, 1000000) == 80000`；任一 null → null
  - 相鄰兩月 `(2026,9, 10.0, 1e6)` → `(2026,10, 9.9, 1e6)` 增減 `-1000`；跨年 `(2025,12)` → `(2026,1)` 照算；差兩個月 → null；`previous` null → null；任一比例或發行股數 null → null；任一合計為 0 → null
  - `insiderChangePct(-2000, 1000000) == -0.2`（`equals`，不用 `closeTo`）；`sharesIssued` 為 0、null → null

- [ ] **Step 3：寫遷移測試並看它紅**
  共用：DB 用暫存檔（比照 `retired_schema_cleanup_test`）。`buildLegacyDb(rows)`：`AppDatabase(NativeDatabase(dbFile))` 開一次建好全部表、寫 `stock_master` 的 `2330`、`2331` → `DROP TABLE insider_holding` → 用下面的舊 DDL 重建＋`CREATE INDEX idx_insider_holding_date ON insider_holding (date)` → `customStatement` 寫舊列（`date` 直接給文字）→ close。`tearDown` 把 `debugInsiderHoldingMigrationHook` 設回 null。
  ```sql
  CREATE TABLE "insider_holding" ("symbol" TEXT NOT NULL REFERENCES stock_master (symbol) ON DELETE CASCADE, "date" TEXT NOT NULL, "insider_ratio" REAL NULL, "pledge_ratio" REAL NULL, "shares_change" REAL NULL, "shares_issued" REAL NULL, PRIMARY KEY ("symbol", "date"))
  ```
  1. `同一資料月兩次出表 → 留出表日期較晚那筆、資料月份＝出表月份減一`：`2026-10-15T00:00:00.000 +08:00`（發行 1,000,000）與 `2026-10-20T00:00:00.000 +08:00`（發行 1,010,000）→ 一列 `(2026, 9)`，`date` 文字等於 10/20 那串，`shares_issued == 1010000`。
  2. `增減＝這月合計股數−上月合計股數；第一個月是空值`：7、8、9 月出表三筆 → `shares_change` 依序 null、算出值、算出值（期望值用 `insiderSharesChange` 以外的算式手寫）。
  3. `中間缺一個月 → 空值`。
  4. `1 月資料跟前一年 12 月比`：出表 `2026-01-15…`（資料 2025/12）與 `2026-02-16…`（資料 2026/01）→ 第一列 `data_year 2025, data_month 12`，第二列有增減。
  5. `任一月合計股數 ≤ 0 或比例、發行股數空值 → 空值`。
  6. `date 的時區寫法不影響月份`：同一檔三列分別用 ` +08:00`、` +00:00`、`Z` 結尾 → 月份正確、`date` 原字串不變。
  7. `遷移後的表結構跟全新安裝一樣`：`PRAGMA table_info`、`PRAGMA foreign_key_list`、`PRAGMA index_list`＋各索引的 `PRAGMA index_info` 與 `AppDatabase.forTesting()` 的結果相同。
  8. `舊表是空的 → 換成新表、0 列`（`tool/calibration.db` 的情境）。
  9. `主鍵已含 data_month → 不動`：全新 DB 寫一列後直接呼叫 `ensureInsiderHoldingMonthly()`，切入點記到的 stage 是空的、那列不變。
  10. `刪舊表之後失敗 → 整段 rollback`：切入點在 `afterOldTableDropped` 丟例外 → `AppDatabase(NativeDatabase(dbFile))` 的第一個查詢丟例外 → close → 用 `sqlite3.open(dbFile.path)` 看：主鍵仍是 `{symbol, date}`、列數不變、沒有 `insider_holding_new` → `close()`（`dispose()` 已 deprecated）→ 切入點清掉、開新的 `AppDatabase` → 遷移成功、列數是去重後的數。
  11. `另一個連線先遷移完 → transaction 內再查一次、不重做`：切入點在 `beforeTransaction` 先把自己設回 null，再開第二個 `AppDatabase(NativeDatabase(dbFile))` 跑一個查詢（它會完成遷移）並 close，然後把切入點換成記錄器；第一個繼續 → 不丟例外、記錄器沒收到 `afterOldTableDropped`、最後列數與內容等於只遷移一次。
  12. `表不存在 → 不動、不拋`：已開好的 DB `DROP TABLE insider_holding` 後直接呼叫 `ensureInsiderHoldingMonthly()`。
  13. `成功後再開一次 → 不動`：第二次開 DB，切入點記到的 stage 是空的。
  14. `ROLLBACK 自己失敗時往上拋原本的錯`：`late AppDatabase db`，在第一個查詢之前賦值；切入點在 `afterOldTableDropped` 直接 `await db.customStatement('ROLLBACK')`（在切入點函式裡 await，排到 beforeOpen 之外會卡開檔鎖），再丟 `StateError('original')` → 第一個查詢丟 `isA<StateError>()` 且 message 是 `'original'`，不是「no transaction is active」；舊表與列數不變。
  15. `另一個連線握著寫鎖時等鎖、不失敗`：鎖由另一個 isolate 握（`NativeDatabase` 在同一個 isolate 裡同步等鎖，同 isolate 的 Future 排不進來），由切入點握手，不靠開檔時間：
      1. 切入點在 `beforeTransaction` 通知握鎖 isolate，`await` 到它回 ack 才 return。
      2. 握鎖 isolate：`sqlite3.open(path)` → `BEGIN IMMEDIATE` → `CREATE TABLE probe(x)` → 回 ack → `sleep` 300ms → `COMMIT` → close → 回 committed。
      3. 主 isolate 用 `AppDatabase.forToolFile(path)` 開檔（setup 在 beforeOpen 之前就切成 WAL，不用另外設）；等到 committed 後斷言：開檔成功、`probe` 表存在、主鍵含 `data_month`、記錄器收到 `afterOldTableDropped`（這次開檔真的遷移了）。
      寫法：用 `test()`（不是 `testWidgets`，FakeAsync 下等不到真的 isolate 訊息）；ack 與 committed 由同一個 `ReceivePort` 的 `listen` 分給兩個 `Completer`（不要呼叫兩次 `port.first`）；`Isolate.spawn` 的 `onError`／`onExit` 指到同一個 port；`addTearDown(port.close)`。
      改成 deferred `BEGIN` 時這案會失敗：`BEGIN` 不拿鎖、再查主鍵開了讀 transaction，走到 `CREATE TABLE insider_holding_new` 時握鎖方還沒 commit → 已在 transaction 裡不走 busy handler，直接 `SQLITE_BUSY`（若握鎖方已 commit 則是 `SQLITE_BUSY_SNAPSHOT`）。

- [ ] **Step 4：寫同步測試並看它紅**
  `insider_repository_sync_test.dart`：`AppDatabase.forTesting()`＋`MockTwseClient`／`MockTpexClient`（mocktail，檔內宣告）＋固定 clock，`stock_master` 放 `2330`、`2331`，一律 `force: true`。
  - `寫入時算出跟上個資料月比的增減`：既有 9 月列，同步 10 月 → 10 月 `shares_change` 等於手算值。
  - `同月第二次出表蓋掉第一次、增減重算`：既有 10 月（10/15、發行 A）＋9 月，同步 10 月（10/20、發行 B）→ 10 月只剩一列、`date` 是 10/20、增減用 B 重算。
  - `既有列的出表日期比這次晚 → 這檔不寫`：既有 10 月（10/20），同步 10 月（10/15）→ 那列不變。
  - `上個資料月不存在 → 增減空值`。
  - `同一份資料同步兩次結果一樣`。
  - `一個市場丟 ParseException → 另一個市場照寫`：上市用 `thenAnswer((_) async => throw const ParseException('x'))`，上櫃回一筆 → 上櫃那列寫入、不丟例外。

- [ ] **Step 5：實作**
  1. `insider_shares.dart`；資料表照 Interfaces 改，跑 `dart run build_runner build --delete-conflicting-outputs`。
  2. `ensureInsiderHoldingMonthly()`，在 `beforeOpen` 的 `await ensureInsiderTransferPk();` 之後、`_ensureIndexHygiene()` 之前呼叫。流程：
     ```dart
     if (!await _insiderHoldingNeedsMonthlyPk()) return; // 表不存在或主鍵已含 data_month
     await debugInsiderHoldingMigrationHook?.call(InsiderHoldingMigrationStage.beforeTransaction);
     await customStatement('BEGIN IMMEDIATE'); // 失敗直接往上拋，不送 ROLLBACK
     try {
       if (await _insiderHoldingNeedsMonthlyPk()) await _rebuildInsiderHoldingMonthly();
       await customStatement('COMMIT');
     } catch (_) {
       try { await customStatement('ROLLBACK'); } catch (_) {} // 吞掉 ROLLBACK 自己的錯
       rethrow;
     }
     ```
     `_rebuildInsiderHoldingMonthly` 只用 `customStatement`／`customSelect`（不用 `batch()`、`transaction()`、DAO 寫入）：
     - `DROP TABLE IF EXISTS insider_holding_new`，再建新表（DDL 與重產後全新 DB 的 `sqlite_master.sql` 一致，只有表名不同）：
       ```sql
       CREATE TABLE "insider_holding_new" ("symbol" TEXT NOT NULL REFERENCES stock_master (symbol) ON DELETE CASCADE, "data_year" INTEGER NOT NULL, "data_month" INTEGER NOT NULL, "date" TEXT NOT NULL, "insider_ratio" REAL NULL, "pledge_ratio" REAL NULL, "shares_change" REAL NULL, "shares_issued" REAL NULL, PRIMARY KEY ("symbol", "data_year", "data_month"))
       ```
     - 讀舊表 `symbol, date, CAST(substr(date,1,4) AS INTEGER), CAST(substr(date,6,2) AS INTEGER), insider_ratio, pledge_ratio, shares_issued`，`ORDER BY symbol, date`；在 Dart 裡算資料月序＝出表月序 − 1、同檔同月留 `date` 較晚的、依月序用 `insiderSharesChange` 算增減（舊的 `shares_change` 不讀）。
     - 每 100 列一個 `INSERT … VALUES (?,?,?,?,?,?,?,?), …`，`date` 寫回原字串。
     - `DROP TABLE insider_holding` → 切入點 `afterOldTableDropped` → `ALTER TABLE insider_holding_new RENAME TO insider_holding` → `CREATE INDEX IF NOT EXISTS idx_insider_holding_date ON insider_holding (date)` → `AppLogger.info` 記搬了幾列、去重後幾列。
  3. DAO：`getInsiderHoldingsSinceDataMonth`；兩處手寫建構改 `insiderHolding.map(row.data)`。
  4. `syncAllInsiderHoldings` 寫入段（在現有 transaction 內）：組出本次的列（只留 `validSymbols`）→ `getInsiderHoldingsSinceDataMonth(最小月序 − 1)` 建 `(symbol, 月序) → 列` → 每一筆：同月既有列的 `date` 比這次晚就略過（計數）；否則以上個月的既有列算 `shares_change` → `insertInsiderHoldingData`。完成的 info 日誌加「略過較舊的出表 N 筆」。
  5. 其餘測試補 `dataYear`／`dataMonth`（Files 列的那些）。

- [ ] **Step 6：跑新測試確認綠**
  Run: `flutter test test/core/utils/insider_shares_test.dart test/data/database/insider_holding_monthly_migration_test.dart test/data/repositories/insider_repository_sync_test.dart test/data/database/retired_schema_cleanup_test.dart test/data/database/index_hygiene_test.dart`
  Expected: 全綠。

- [ ] **Step 7：突變**：同月留較晚那筆、月序差 1、合計 ≤ 0、同步的日期守衛、transaction 內的再查一次、`ROLLBACK` 吞錯各拔一次，`BEGIN IMMEDIATE` 改成 `BEGIN` 一次，對應測試要紅。

- [ ] **Step 8：用 production DB 副本彩排**
  1. `sqlite3 "file:$HOME/Library/Containers/com.neo.afterclose/Data/Documents/afterclose.sqlite?mode=ro" ".backup '<scratchpad>/insider_rehearsal.sqlite'"`；在副本上先用 `sqlite3` 記：`insider_holding` 列數、`SELECT COUNT(*) FROM (SELECT DISTINCT symbol, substr(date,1,7) FROM insider_holding)`、`daily_price` 列數。
  2. 遷移前在同一個副本上跑設計用的量測腳本 `python3 .superpowers/sdd/2026-12-10-insider-holding-monthly/measure/measure7.py <副本>`，輸出存進帳本，當 Task 4 重算的基準（同一份資料，數字要完全相同）。
  3. 帳本目錄寫 `rehearse_insider_migration.dart`：`AppDatabase.forToolFile(<副本>)` 開一次（計時）後印：`insider_holding` 列數（應等於第 1 步的去重數）、`(symbol, data_year, data_month)` 不重複、資料月序 ≠ 出表月序 − 1 的列數（應為 0）、各資料月的列數與 `shares_change` 非空列數（最早那個月應為 0）、`PRAGMA integrity_check`、`PRAGMA foreign_key_check(insider_holding)`、`daily_price` 列數（應不變）。只印計數。
  4. `dart run <腳本> <副本>`（先確認沒有其他 `dart run`／`flutter test`／`flutter run` 行程）。結果寫進帳本；遷移後的副本留給 Task 4 重算。scratchpad 若被清掉，Task 4 重做第 1、2 步與遷移再重算。

- [ ] **Step 9：全套與靜態檢查**；`flutter analyze && flutter test`，Expected: 0 issue、全綠。

- [ ] **Step 10：送審；審完不停下、不提交**
  Critical／Important 修完後照 Global Constraints 記下 T2 tree，接著做 Task 3（兩個 Task 一起提交）。

---

### Task 3: 連續減持、顯著增持、董監提醒改用增減

**Files:**
- Create: `lib/domain/services/insider_signal.dart`（`InsiderStatus` 從 `insider_repository.dart` 搬來）
- Modify: `lib/core/constants/rule_params_fundamental.dart`（新常數兩個；`insiderSignificantBuyingThreshold` 的 doc 改成「股數增減 ÷ 發行股數」）
- Modify: `lib/data/database/dao/insider_holding_dao.dart`（`getRecentInsiderHoldingsBatch` 換參數）
- Modify: `lib/data/repositories/insider_repository.dart`（`calculateInsiderStatusBatch` 換參數、刪 `_calculateSellingStreak`／`_calculateSignificantBuying`）
- Modify: `lib/domain/services/update/batch_data_builder.dart`、`batch_data_loader.dart`
- Modify: `lib/domain/models/analysis_context.dart`（只改 `InsiderDataContext.buyingChange` 的 doc 單位）
- Modify: `lib/domain/services/alert_evaluation_service.dart`、`lib/data/database/dao/user_dao.dart`
- Modify: `assets/translations/zh-TW.json`、`en.json`（`notification.insiderSellingBody`）
- Modify: `docs/RULE_ENGINE.md`（董監持股那節「董監增持 >= 5%」改成股數增減的說法；參數表補 `insiderMinChangePct`、`insiderMaxDataAgeMonths`）、`CHANGELOG.md`（`[Unreleased]` 加 `### Fixed`，寫 Task 2＋3 改了什麼）
- Test: `test/domain/services/insider_signal_test.dart`（新）、`test/data/database/dao/insider_holding_signal_query_test.dart`（新）、`test/data/database/dao/user_dao_insider_alerts_test.dart`（新）
- Test: `test/data/repositories/insider_repository_test.dart`（刪掉 `calculateInsiderStatusBatch — 連續減持`、`— 顯著增持` 兩組：它們釘的是被換掉的比例算法；換成一個接線測試）、`test/domain/services/alert_evaluation_service_test.dart`、`test/domain/services/update/insider_buying_change_unit_test.dart`、`test/domain/services/update/batch_data_loader_test.dart`

**Interfaces:**
- Consumes：Task 2 的 `insiderMonthIndex`、`insiderChangePct`、`InsiderHoldingEntry.dataYear`／`dataMonth`。
- Produces（`insider_signal.dart`，只 import drift 產生的資料類別與 `lib/core/`）：
  - `class InsiderStatus`（欄位不變；`buyingChange` 改為「占發行股數的百分點」）
  - `int insiderSignalFromMonthIndex(DateTime asOf, {int streakMonths = FundamentalParams.insiderSellingStreakMonths})` ＝ `insiderMonthIndex(asOf.year, asOf.month) - FundamentalParams.insiderMaxDataAgeMonths - (streakMonths - 1)`
  - `InsiderStatus computeInsiderStatus(List<InsiderHoldingEntry> rows, {required DateTime asOf, int streakMonths = …insiderSellingStreakMonths, double buyingThresholdPct = …insiderSignificantBuyingThreshold, double minChangePct = …insiderMinChangePct})`，`rows` 是同一檔、任意順序、可多給：
    1. 只留 `date` 不晚於 `asOf` 的列，依月序升冪；沒有 → `const InsiderStatus()`。
    2. 最新一列的月序 < `insiderMonthIndex(asOf.year, asOf.month) - FundamentalParams.insiderMaxDataAgeMonths` → `const InsiderStatus()`。
    3. 取最後 `streakMonths` 列，從最新往回數：增減非 null、< 0、且月序跟後一列剛好差 1 就加一，遇到不符停 → `sellingStreakMonths`（最多 `streakMonths`）。`hasSellingStreak` ＝ 數到 `streakMonths`、且這幾列增減合計 `* 100 / 最新一列的 sharesIssued` ≤ `-minChangePct`（`sharesIssued` 為 null 或 ≤ 0 → false）。
    4. `buyingChange` ＝ `insiderChangePct(最新.sharesChange, 最新.sharesIssued)`；`hasSignificantBuying` ＝ 它非 null 且 ≥ `buyingThresholdPct`。
- Produces（DAO）：`getRecentInsiderHoldingsBatch(List<String> symbols, {required DateTime asOf, required int fromDataMonthIndex}) → Future<Map<String, List<InsiderHoldingEntry>>>`：`date <= asOf` 且月序 ≥ `fromDataMonthIndex`，每檔依月序升冪。
- Produces（repository）：`calculateInsiderStatusBatch(List<String> symbols, {required DateTime asOf})`：用 `insiderSignalFromMonthIndex(asOf)` 查 DAO，每檔交給 `computeInsiderStatus`；沒資料的檔回 `const InsiderStatus()`。
- Produces（builder）：`BatchDataBuilder.buildInsiderMap(insiderEntries, candidates, insiderRepo, {required DateTime asOf})`；`BatchDataLoader` 傳評分日 `date`。
- Produces（提醒）：`AlertEvaluationContext.insiderChangeMap` 換成 `final Map<String, InsiderStatus> insiderStatusMap`（預設 `const {}`）；`INSIDER_SELLING` ＝ `hasSellingStreak`、`INSIDER_BUYING` ＝ `hasSignificantBuying`。`user_dao` 的 `_fetchInsiderDataForAlerts` 收 `checkAlerts` 已有的 `now`，查詢照舊（`date >= now - 180 天`，涵蓋所需的月數），每檔 `computeInsiderStatus(rows, asOf: now)`；質押照舊取最新一列。

- [ ] **Step 1：寫失敗的測試**
  - `insider_signal_test`（`asOf = DateTime(2026, 12, 10)`；列的 `date` 預設為資料月的下個月 15 號、`sharesIssued` 預設 1,000,000）：
    - 連續減持：8、9、10 月各 −1000 → true、3；各 −500 → false；−1000、−500、−500（合計剛好 −0.2）→ true；中間一個月 null → false、`sellingStreakMonths` 1；中間一個月 0 → false；只有 7、9、10 月 → false；只有兩個月 → false；最新一列 `sharesIssued` null → false。
    - 資料太舊：最新是 9 月 → 全部 false、`buyingChange` null；最新是 10 月 → 照算。
    - point-in-time：多一列 11 月、`date` 12/15 → 被忽略，結果等於只有到 10 月。
    - 跨年：`asOf 2027-02-05`、資料 2026 年 10～12 月 → 照算；`asOf 2027-03-01` → 太舊。
    - 顯著增持：最新 +50,000 → true、`buyingChange == 5.0`；+49,999 → false；增減 null → false、null；`sharesIssued` null → null。
    - 列順序打亂結果相同；空清單 → 預設值。
    - `insiderSignalFromMonthIndex(DateTime(2026, 12, 10)) == insiderMonthIndex(2026, 8)`。
  - `insider_holding_signal_query_test`（`forTesting()`）：只回 `date <= asOf` 且月序 ≥ 下限的列、每檔升冪、`symbols` 空回 `{}`。
  - `insider_repository_test`：`calculateInsiderStatusBatch(['2330', '2331'], asOf: a)` 以 `asOf: a, fromDataMonthIndex: insiderSignalFromMonthIndex(a)` 查 DAO；`2330` 回連續減持的三列 → `hasSellingStreak` true；`2331` 沒資料 → 預設值。
  - `insider_buying_change_unit_test`：既有案例補 `asOf:`、檔頭註解改成新單位；加一案用 mock repository 驗 `calculateInsiderStatusBatch(candidates, asOf: d)` 收到的是傳進來的 `d`。
  - `batch_data_loader_test`：加一案驗 loader 呼叫 `calculateInsiderStatusBatch` 時 `asOf` 等於評分日。
  - `alert_evaluation_service_test`：`INSIDER_SELLING` 只在 `hasSellingStreak` 時觸發；`INSIDER_BUYING` 只在 `hasSignificantBuying` 時觸發；`insiderStatusMap` 沒這檔不觸發。
  - `user_dao_insider_alerts_test`（`forTesting()`，資料以 `DeviceTime.now()` 的月份往回推；列的 `date` 用資料月的下個月 1 號，保證不晚於現在）：最近三個資料月（現在月份 − 4 到 − 2）合計 ≤ −0.2 個百分點 → `INSIDER_SELLING` 觸發；每月只少 1 股的另一檔 → 不觸發；最新增減 ≥ 5 個百分點 → `INSIDER_BUYING` 觸發；+1 股 → 不觸發；最新一列質押 ≥ `AlertParams.highPledgeRatioPct` → `HIGH_PLEDGE_RATIO` 照舊觸發（重構後的查詢沒弄丟質押）。

- [ ] **Step 2：跑測試確認紅**
  Run: `flutter test test/domain/services/insider_signal_test.dart test/data/database/dao/insider_holding_signal_query_test.dart test/data/repositories/insider_repository_test.dart test/domain/services/update/insider_buying_change_unit_test.dart test/domain/services/update/batch_data_loader_test.dart test/domain/services/alert_evaluation_service_test.dart test/data/database/dao/user_dao_insider_alerts_test.dart`
  Expected: 編譯錯誤或斷言失敗（`user_dao_insider_alerts_test` 的「每月只少 1 股不觸發」在舊程式會觸發）。

- [ ] **Step 3：實作上面 Interfaces 列的內容**；通知內文 zh 改「董監事持股持續下降」、en 改「Insider shareholding declining」；`batch_data_builder` 那段單位註解改成新語意。

- [ ] **Step 4：跑測試確認綠**；同一指令，Expected: 全綠。

- [ ] **Step 5：撥時間跑提醒測試**
  Run: `scripts/test_time_shift.sh 90 test/data/database/dao/user_dao_insider_alerts_test.dart`
  Expected: 全綠。

- [ ] **Step 6：突變**：`date <= asOf`、資料太舊、月份連續、合計門檻、增減 < 0 各拔一次；DAO 的 `date <= asOf` 與月序下限各拔一次；loader 改傳 `DeviceTime.now()` 一次。對應測試要紅。

- [ ] **Step 7：全套、靜態檢查、CLI 純 Dart 終驗**
  Run: `flutter analyze && flutter test && dart compile kernel tool/daily_update.dart -o build/daily_update.dill && dart compile kernel tool/intraday_alert_check.dart -o build/intraday_alert_check.dill`
  Expected: 0 issue、全綠、兩個 kernel 都編得出來。

- [ ] **Step 8：送審、停下等「提交」**
  審查範圍給 `git diff <T2> <T3>`（照 Global Constraints 記 T3），並附 Task 2 的審查結論。審完停下等「提交」，Task 2＋3 一起提交成一個 commit；提交前跟 user 確認舊版 GUI 已關或不會從它觸發更新。
  建議標題：`fix: 董監持股改成每個資料月一筆，連續減持、顯著增持與提醒改用股數增減`

---

### Task 4: 籌碼強度、個股頁董監區塊、改前改後重算

**Files:**
- Modify: `lib/domain/services/chip_analysis_service.dart`（`_insiderAdjustment`）
- Modify: `lib/presentation/screens/stock_detail/tabs/chip/insider_section.dart`
- Modify: `lib/presentation/screens/stock_detail/tabs/insider_tab.dart`
- Modify: `assets/translations/zh-TW.json`、`en.json`（`stockDetail.insiderChangeLabel`、`chip.sharesChange`）
- Modify: `CHANGELOG.md`（`[Unreleased]` 的 `### Fixed` 補個股頁與籌碼強度）
- Test: `test/domain/services/chip_analysis_service_test.dart`、`test/presentation/screens/stock_detail/tabs/chip/insider_section_test.dart`、`test/presentation/screens/stock_detail/tabs/insider_tab_test.dart`

**Interfaces:**
- Consumes：Task 2 的 `insiderChangePct`；Task 3 的 `FundamentalParams.insiderMinChangePct`。
- 行為：
  - 籌碼強度：`insiderChangePct(latest.sharesChange, latest.sharesIssued)` ≥ 0.2 → `+insiderBuyBonus`；≤ −0.2 → `+insiderSellPenalty`；null → 0。質押照舊。
  - 籌碼分頁董監區塊：增減 null 顯示 `-`（顏色用 `theme.colorScheme.outline`），有值用 `formatSharesChange`；標籤 `chip.sharesChange` 改 zh「較上月」、en「vs. Prior Month」。
  - 董監分頁指標卡：值改成最新一列的 `sharesChange`（`formatSharesChange`，null 顯示 `-`，跟同一排其他卡一樣）；圖示與顏色依增減正負；副標 `stockDetail.insiderChangeLabel` 改 zh「較上月持股變化」、en「Change vs. Prior Month」。
  - 董監分頁持股歷史表：月份顯示 `dataYear/dataMonth`（月補零，例 `2026/09`）；「變化」欄讀該列 `sharesChange`（`formatSharesChange`，null 顯示 `-`）；底色與粗體在 `insiderChangePct(sharesChange, sharesIssued)` 的絕對值 ≥ `_kSignificantChangeThreshold`（1.0）時出現。
  - 設計寫「—」，這裡用 `-`：個股頁各分頁沒資料一律顯示 `-`（董監分頁的卡片與表格、`eps_table.dart`、`fundamentals_tab.dart`、`ohlcv_card.dart`），不混兩種。

- [ ] **Step 1：寫失敗的測試**
  - `chip_analysis_service_test`：董監增減 +2,000／發行 1,000,000 → 加 `insiderBuyBonus`；−2,000 → 加 `insiderSellPenalty`；+1,900 → 不加減；`sharesChange` null、`sharesIssued` null → 不加減。既有「單列可計算：內部人買進」那案補 `sharesIssued` 讓它跨過 0.2。
  - `insider_section_test`：增減 null → 顯示 `-`、沒有 `0` 開頭的股數字串；增減 −12,000 → 顯示 `formatSharesChange(-12000)` 的結果。（這個測試用 `buildTestApp`，`.tr()` 回 key，標籤文字不在這裡驗，實機驗收時看。）
  - `insider_tab_test`：
    - 最新一列比例 25.0、前一列 23.5、`sharesChange` 30,000 → 指標卡顯示 `formatSharesChange(30000)`，畫面上沒有 `+1.50%`；`sharesChange` null → 那張卡顯示 `-`。
    - 表格月份用資料月份：`date` 2026/03/16、資料月 2026/02 → 有 `2026/02`、沒有 `2026/03`。
    - 變化欄：發行 1,000,000、增減 10,000 → 粗體；9,999 → 不粗體（讀 `Text` 的 `style.fontWeight`）。
    - 既有的 `displays change value with + prefix` 改成股數版本；既有的 `shows insider table with data rows`（期望 `2026/02`、`2026/01`、`2025/12`）改成由資料月份產生這三個標籤。

- [ ] **Step 2：跑測試確認紅**
  Run: `flutter test test/domain/services/chip_analysis_service_test.dart test/presentation/screens/stock_detail/tabs/chip/insider_section_test.dart test/presentation/screens/stock_detail/tabs/insider_tab_test.dart`
  Expected: 斷言失敗。

- [ ] **Step 3：實作上面「行為」列的內容**

- [ ] **Step 4：跑測試確認綠**；同一指令，Expected: 全綠。

- [ ] **Step 5：突變**：籌碼強度兩個門檻比較、歷史表底色門檻、null 顯示 `-` 各拔一次，對應測試要紅。

- [ ] **Step 6：改前改後重算**
  帳本目錄寫 `recount_insider_signals.dart`，對 Task 2 彩排遷移後的副本（`AppDatabase.forToolFile`）算每個資料月 M 的：連續減持與顯著增持檔數（`computeInsiderStatus`，`asOf` ＝ `DateTime(年, M + 2, 0)`，也就是 M＋1 月最後一天；只算有 M 月那一列的股票，跟 `measure7.py` 第 26 行的 `if k not in m: continue` 一致）、籌碼強度加分／扣分檔數（M 月各列的 `insiderChangePct` ≥ 0.2／≤ −0.2）。只印計數。
  Expected：每個資料月都跟 Task 2 Step 8 存下的 `measure7.py` 基準完全相同（同一份副本）。對不上先查原因再往下。設計「改前改後」表是 12/10 的資料，副本時間不同時 10 月的 0.2 邊界可能差 1～2 檔，照實並列。結果寫進帳本與計畫末尾的「實作後的紀錄」。

- [ ] **Step 7：全套、靜態檢查、文件**
  Run: `flutter analyze && flutter test`，Expected: 0 issue、全綠。
  `grep -rn "董監" README.md CLAUDE.md .claude/rules/ docs/*.md` 看還有沒有描述舊行為（「本月持股變化」、比例連續下降）的地方要改（`docs/RULE_ENGINE.md` 在 Task 3 已改）。

- [ ] **Step 8：送審、停下等「提交」**
  建議標題：`fix: 籌碼強度與個股頁董監區塊改用跟上個月比的股數增減`

- [ ] **Step 9（提交後）：實機驗收**
  GUI 重編後開新版：個股頁籌碼分頁「較上月」有數字或 `-`、董監分頁每月一列且月份是資料月份、指標卡是股數。結果記在計畫末尾。

---

## 實作後的紀錄

**改前改後重算**（Task 4 Step 6）：對 12/10 的資料庫副本遷移後，用正式程式（`computeInsiderStatus`、`insiderChangePct`）逐資料月重算；基準是遷移前用另一支腳本、照設計的定義從原始資料算出的數字。每個資料月都完全相同，也跟設計「改前改後」表一致。

| 資料月  | 顯著增持 | 籌碼強度董監加分／扣分 | 連續減持 |
|:--------|---------:|-----------------------:|---------:|
| 2026-07 |        9 |                84／24 |        0 |
| 2026-08 |       14 |                99／25 |        0 |
| 2026-09 |        8 |                98／41 |       20 |
| 2026-10 |        4 |                43／48 |       17 |

- 7、8 月的連續減持是 0：本機資料從 6 月開始，6 月沒有上個月可比、增減是空值，要到 9 月才湊得出 3 個連續月的增減。
- 遷移彩排（Task 2）：開資料庫含遷移 543 ms；遷移後 9,887 列，等於遷移前「同一檔、同一資料月」的組數；`integrity_check` ok；`daily_price` 列數不變。
- 審查發現 `formatSharesChange` 把「股」直接接上「張」（en 是 lots），差 1000 倍；這個函式之前只吃到 0，所以從沒顯示錯過。Task 4 改成輸入股、滿 1 張換算成張並沿用 `formatLots` 的分級、不到 1 張以股顯示（新增 `stockDetail.unitOddShares`），並用載入真實翻譯的測試（`insider_section_zh_test`、`insider_section_en_test`）釘住畫面上的字。
- 正式資料庫遷移（12/10 21:30 的排程，日誌版本戳記 702863ef）：日誌「舊表 19753 列，去重後 9887 列」，和彩排相同。之後唯讀查：沒有同一檔、同一資料月重複的列；最新的資料月（2026-10）1,987 列，其中 1,973 列有增減；最舊的資料月（2026-06）增減全是空值（沒有上個月可比）。
- 實機驗收（Step 9；12/10 約 22:33–22:45，macOS Debug 版從含 Task 4 的工作樹編譯，提交前做）：一檔上市個股。
  - 籌碼分頁董監持股的「較上月」以股或張顯示（那一檔最新資料月的增減是 0，顯示「0股」）。
  - 董監分頁：持股歷史一個月一列（同一天早上是一個月兩列），月份欄是資料月份；變化欄出現張、千張、股與「-」四種寫法，逐列跟資料庫的增減值對得上，最舊的月份沒有上個月可比、顯示「-」；上方指標卡「較上月持股變化」同樣以股或張顯示。
