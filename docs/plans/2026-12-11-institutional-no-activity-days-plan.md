# 法人資料：三方都是 0 的那天照 0 算 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 個股頁、比較頁、產業排行、法人排行連買天數、籌碼異常法人爆量都照「沒有列＝三方都是 0」讀；評分改呼叫同一個補零函式、結果不變；守門測試擋住新的讀取端。

**Architecture:** 補零規則抽成 `lib/data/database/institutional_zero_fill.dart` 的 `InstitutionalZeroFill`；「市場當天有法人資料的日期」由新的 DAO 查詢 `getInstitutionalMarketDates` 提供（分市場、市場取自整個 `stock_master`）。Dart 讀取端讀完法人列就補；籌碼異常維持一段 SQL、在 SQL 裡照同一套規則補，用 `test/` 裡的純 Dart 參考算法做等價測試。守門測試掃 `lib/`、`tool/` 讀 `daily_institutional` 的地方，逐一登記處理方式。

**Tech Stack:** Flutter / Dart 3、Drift 2.32（日期存 ISO 文字）、Riverpod 3、mocktail。

**Spec:** `docs/plans/2026-12-11-institutional-no-activity-days-design.md`

## Global Constraints

- implementer 不 commit。每個 Task 完成後送 `pr-review-toolkit:code-reviewer`（opus）審，Critical／Important 修完再審，不設輪數上限，第 3 輪還有 Critical／Important 先停下報告；審完停下，等 user 說「提交」才 commit（Conventional Commits，英文前綴、繁中描述，fix／refactor 要有內文，不加 Co-Authored-By；`git add -- <明列路徑>`、`git -c gc.autoDetach=false commit -F <檔>`、提交後 `git fsck --no-dangling --connectivity-only`）。Task 1 的 commit 一併提交設計文件與本計畫。
- 補零規則照設計「補零規則」：有成交（收盤價不是空值）、所屬市場當天有法人列、這檔那天沒列才補；窗內一列都沒有、查不到市場、法人窗外的日子都不補。比日期一律用 `DateContext.normalize`；SQL 的日期鍵一律 `substr(date, 1, 10)`，不用 `date()`／`strftime`（會先換成 UTC）。
- raw SQL 讀出的日期不得用 `DateTime.parse` 解析帶 offset 的字串（會變 UTC、正規化後早一天）：用 Drift 的型別轉換（`dailyInstitutional.map(row.data)`、`row.read<DateTime>`）或 Drift 查詢；只有 10 碼日期鍵可以 `DateTime.parse`（沒有 offset → 本地午夜）。
- 每條新測試先看到它紅。新加的每個條件在 repo 複本各拔一次看相關測試紅：`rsync -rl` 到 scratchpad，排除 `.superpowers/`、`tool/calibration.db*`、`build/`、`.git/`，`.dart_tool/` 只留 `hooks_runner/shared/`（`--include='/.dart_tool/' --include='/.dart_tool/hooks_runner/' --include='/.dart_tool/hooks_runner/shared/***' --exclude='/.dart_tool/**'`）；複本裡 `flutter pub get --offline`；突變腳本放帳本目錄，跑完刪複本；還原不用 git checkout。
- `flutter analyze` 0 issue（info 也擋）；Task 結束跑全套 `flutter test` 綠；動到評分（Task 1）與最後一個 Task 跑 `dart compile kernel tool/daily_update.dart -o build/daily_update.dill`。
- 測試要「今天」的被測程式（個股頁 `DateContext.withLookback`、比較頁 `DateContext.now`）用 `TaiwanTime.debugNowOverride` 固定今天、`tearDown` 還原 null；固定日期的資料明寫日期。
- 註解寫現在式，不寫改動歷史、日期、審查編號。
- 公開 repo：測試代號用 `2330`、`2331`，要更多檔時用 `S001` 這類不存在的代號；量測與核對只印計數。
- app 資料庫只用 `mode=ro` 開來做快照（Python `sqlite3` backup），快照放 `.superpowers/sdd/2026-12-11-institutional-no-activity-days/`，用完刪；審查者不開 app 資料庫。`dart run` 前先用只印計數的方式確認沒有其他 `dart run`／`flutter test`／`flutter_tester` 行程（不用 `pgrep -fl`、不印 `ps` 的參數）。
- 計畫帳本放 `.superpowers/sdd/2026-12-11-institutional-no-activity-days-plan/progress.md`；量測與核對腳本放 `.superpowers/sdd/2026-12-11-institutional-no-activity-days/measure/`（設計文件引用的位置）。

## Review Focus

1. raw SQL 讀出的日期用 `DateTime.parse` 解析 → 變 UTC，台北機器上正規化後早一天、補零補錯天（CI 跑在 UTC 看不到）。Task 1 的 DAO 測試與 Task 3 的法人排行測試在本機跑會紅。
2. 15:30～21:30 只有上櫃法人到 → 上市股當天不補、照舊對齊前一天。Task 2 測試 2、Task 3 比較頁與法人排行的市場測試涵蓋。
3. 讀取端讀的價格比法人窗長（個股頁 370 對 10 個日曆日）→ 法人窗外的價格日不補。Task 1 的 `from`／`to` 測試、Task 2 測試 1 的窗外價格列涵蓋。
4. 現有籌碼異常測試用 `DateTime.utc`（存成 `Z` 結尾）→ SQL 只看前 10 碼，結果不變。Task 4 跑兩個現有測試檔、一行不改。
5. mock 資料庫沒替新查詢 stub → 回 null、`_load` 接住變錯誤狀態。Task 2 跑整個 `stock_detail_notifier_test`、Task 3 跑整個 `comparison_provider_test`。

---

### Task 1: 共用補零函式、市場日期查詢、評分改呼叫它

**Files:**
- Create: `lib/data/database/institutional_zero_fill.dart`
- Modify: `lib/data/database/dao/institutional_dao.dart`（新查詢；三個讀取方法的說明）
- Modify: `lib/domain/services/update/batch_data_builder.dart`（`fillNoActivityDays` 改呼叫共用函式）
- Test: `test/data/database/institutional_zero_fill_test.dart`（新）、`test/data/database/dao/institutional_market_dates_test.dart`（新）、`test/domain/services/update/institutional_no_activity_fill_test.dart`（加一個新舊對照測試，現有 7 個不改）

**Interfaces:**
- Produces（`abstract final class InstitutionalZeroFill`，import 只有 `tables/daily_institutional.drift.dart`、`tables/daily_price.drift.dart`、`core/utils/date_context.dart`）：
  - `static List<DateTime> tradedDates(Iterable<DailyPriceEntry> prices)`：收盤價不是空值的列的日期，原樣、照輸入順序。
  - `static List<DailyInstitutionalEntry> forSymbol(List<DailyInstitutionalEntry> rows, {required Iterable<DateTime> tradingDays, required Set<DateTime> coveredDays, DateTime? from, DateTime? to})`：
    - `rows` 空 → 原樣回傳。
    - `tradingDays` 的一天 d 補一列，條件全部成立：`normalize(d)` 在 `[normalize(from), normalize(to)]`（有給的那端才限制，兩端都含）；`coveredDays` 含同一天（只比年月日，呼叫端不必先正規化）；`rows` 沒有同一個正規化日期的列；前面沒有同一個正規化日期的 d 已補過。比較用年月日組成的整數鍵（`DayKeyCache`，以瞬間查表）、不建 DateTime：建本地 DateTime 與第一次讀一個物件的年月日都要查時區，DB 讀出的每列都是新物件；Step 5b 量到逐列建物件多 495ms、只換整數鍵仍多 170ms，同一批共用快取後多 32ms。
    - 補出來的列：`symbol` 用 `rows.first.symbol`、`date` 用 d 原值、外資／投信／自營 0、`dealerSelfNet` 不填。
    - 沒補 → 回傳原本的 `rows`（同一個物件）；有補 → `[...rows, ...補的]` 依 `date.compareTo` 升冪。
  - `forSymbol` 另有可選的 `DayKeyCache? dayKeys`：一次補多檔的呼叫端建一個 `DayKeyCache()` 傳給每一檔（`byMarket`、`fillNoActivityDays` 已這樣做；Task 3 法人排行逐檔呼叫時也要）。只在一批呼叫內使用、不存成 static。
  - `static Map<String, List<DailyInstitutionalEntry>> byMarket(Map<String, List<DailyInstitutionalEntry>> rowsBySymbol, {required Map<String, List<DailyPriceEntry>> pricesBySymbol, required Map<String, String> marketBySymbol, required Map<String, Set<DateTime>> marketDates, DateTime? from, DateTime? to})`：只處理 `rowsBySymbol` 的鍵；`marketBySymbol` 沒有這檔 → 原樣；否則 `forSymbol(rows, tradingDays: tradedDates(pricesBySymbol[s] ?? []), coveredDays: marketDates[market] ?? {}, from, to)`。
  - `AppDatabase.getInstitutionalMarketDates({required DateTime startDate, DateTime? endDate}) → Future<Map<String, Set<DateTime>>>`（`InstitutionalDaoMixin`）：市場（`stock_master.market`，含已下市）→ 有法人列的日期（本地午夜）。SQL：`SELECT DISTINCT sm.market AS market, substr(di.date, 1, 10) AS d FROM daily_institutional di INNER JOIN stock_master sm ON sm.symbol = di.symbol WHERE di.date >= ?`，有 `endDate` 時加 `AND di.date < ?`；邊界是 10 碼字串 `DateContext.formatYmd(startDate)`、`DateContext.formatYmd(DateTime(e.year, e.month, e.day + 1))`；`d` 用 `DateTime.parse`；`readsFrom: {dailyInstitutional, stockMaster}`。

- [ ] **Step 1：寫失敗的測試**
  - `institutional_zero_fill_test`（`d1`～`d5` = `DateTime(2026, 7, 20)`～`DateTime(2026, 7, 24)`；`forSymbol` 與 `byMarket` 各自測到下列每一條）：
    - `中間一天沒列、市場當天有資料 → 補一列 0`：補出的列 `foreignNet == 0`、`investmentTrustNet == 0`、`dealerNet == 0`、`dealerSelfNet == null`、`symbol` 同原列。
    - `沒有價格列的日子不補`。
    - `收盤價空值的日子不補`（交易日由 `tradedDates` 挑，`byMarket` 也一樣）。
    - `市場當天沒資料 → 不補`。
    - `窗內一列都沒有 → 回空清單`（`forSymbol([])` 是空；`byMarket` 結果沒有這檔的鍵）。
    - `只有上櫃到了 → 上市股不補`：`byMarket`，`marketDates: {'TPEx': {d3}}`，上市股 d3 不補、上櫃股 d3 補。
    - `from 之前、to 之後的價格日不補`。
    - `查不到市場 → 不補`（`byMarket`，`marketBySymbol` 沒有這檔）。
    - `同一天兩筆價格列 → 只補一列`（`DateTime(2026, 7, 21)` 與 `DateTime(2026, 7, 21, 9)`）。
    - `非本地午夜的價格日期 → 照正規化後的日期補，補出的列用原本的日期`（價格 `DateTime(2026, 7, 21, 9)`、`coveredDays: {d2}` → 補出列的 `date == DateTime(2026, 7, 21, 9)`）。
    - `跟真實列同一天、時間不同的價格列 → 不補`。
    - `沒補時回傳原清單`（`identical`）；`有補時依日期升冪`。
  - `institutional_market_dates_test`（真的 `AppDatabase.forTesting()`）：
    - `分市場回傳有法人列的日期`：上市股 d1、上櫃股 d2 → `{'TWSE': {d1}, 'TPEx': {d2}}`，值是本地午夜（`isUtc` false、`hour == 0`）。
    - `已下市股票的列算進它的市場`（`isActive: false` 的上市股 d3 → `TWSE` 含 d3）。
    - `兩端都含`：`startDate: d2, endDate: d4`；上市股的列在 d1、d2、d5，上櫃股只有一列 `DateTime(2026, 7, 23, 9)`（終點當天、非午夜、那個市場那天唯一的一列）→ `{'TWSE': {d2}, 'TPEx': {d4}}`。
    - `沒給 endDate 就沒有上界`。
  - `institutional_no_activity_fill_test` 加 `新版與舊判準在本地午夜資料上逐列相同`：檔內放一份舊判準的對照實作（只看有沒有價格列、兩市場合併、精確日期比對，即現在 `fillNoActivityDays` 的本體、拿掉日誌）；`Random(7)` 產生 40 檔 × 60 個連續本地午夜日：價格列 90% 有（其中 5% 收盤價空值）、法人列 70% 有、5% 的日子整個市場沒有法人列；`expect(BatchDataBuilder.fillNoActivityDays(inst, prices), equals(_legacyFill(inst, prices)))`，另斷言對照實作補了 > 0 筆（防資料沒缺口而空過）。

- [ ] **Step 2：跑測試確認紅**
  Run: `flutter test test/data/database/institutional_zero_fill_test.dart test/data/database/dao/institutional_market_dates_test.dart test/domain/services/update/institutional_no_activity_fill_test.dart`
  Expected: 前兩個檔編譯錯誤（`InstitutionalZeroFill`、`getInstitutionalMarketDates` 未定義）；新舊對照測試不依賴新符號、改之前就綠，它在 Step 5 的突變紅。

- [ ] **Step 3：實作上面 Interfaces 列的內容**
  - `fillNoActivityDays` 介面不變：`syncedDates` 照舊是兩市場合併的原始日期集合（共用函式只比年月日），空集合照舊原樣回傳；每檔非空的列呼叫 `forSymbol(entries, tradingDays: 該檔所有價格列的日期（含收盤價空值）, coveredDays: syncedDates)`；補了幾筆用長度差加總，日誌字串照舊。說明改成：它呼叫共用函式，評分維持兩市場合併、任何價格列都算交易日、不限日期區間（與畫面讀取端不同，見 `InstitutionalZeroFill`）。
  - `getInstitutionalHistory`、`getInstitutionalHistoryBatch`、`getAllInstitutionalInRange` 的說明加一段：回傳原始列；沒有列＝那天三方都是 0；要沿著列走（連續天數、最近 N 天）的讀取端先用 `InstitutionalZeroFill` 補零。

- [ ] **Step 4：跑測試確認綠**
  Run: 同 Step 2
  Expected: 全部 PASS，`fillNoActivityDays` 原本 7 個測試照樣綠。

- [ ] **Step 5：突變（複本）**，每個都要看到至少一條測試紅：`tradedDates` 拿掉收盤價條件；`forSymbol` 分別拿掉 `coveredDays`、「已有同日列」、同日去重、`from`、`to` 各一個條件；`byMarket` 查不到市場時改成用所有市場的日期；DAO 查詢的起點往前一天、拿掉下界、上界改成 `<= 終點 10 碼`、拿掉 `sm.market` 分組（全部歸同一個市場）；`fillNoActivityDays` 的交易日改用 `tradedDates`。（`>=` 改 `>` 是等價突變：存的字串比 10 碼邊界長、前綴相同時一定比較大，不列。）

- [ ] **Step 5b：量評分補零多出來的成本**：帳本放一支純 Dart 腳本（`dart run`，跑之前確認沒有其他 dart／flutter 測試行程），用 2,000 檔 × 270 個本地午夜日的合成資料，新版 `fillNoActivityDays` 與舊判準對照實作（從 Step 1 的測試檔複製一份進腳本；測試檔 import `flutter_test`，腳本 import 不到）各跑 5 次取中位數，兩個絕對耗時都記進帳本。`fillNoActivityDays` 是同步運算、GUI 手動更新時跑在主 isolate，多出來的時間就是畫面停住的時間，所以新版比舊版多超過 100ms 就停下回報。

- [ ] **Step 6：全套檢查**
  Run: `flutter analyze`、`flutter test`、`dart compile kernel tool/daily_update.dart -o build/daily_update.dill`
  Expected: 0 issue、全綠、編譯成功。

- [ ] **Step 7：送審，審完停下等「提交」**（type `refactor`；一併 `git add` 設計文件與本計畫）

### Task 2: 個股頁

**Files:**
- Modify: `lib/presentation/providers/stock_detail_provider.dart`（`_load`）
- Modify: `lib/domain/services/chip_analysis_service.dart`（「已量測」註解，程式不動）
- Test: `test/presentation/providers/stock_detail_notifier_test.dart`

**Interfaces:**
- Consumes: Task 1 的 `InstitutionalZeroFill.forSymbol`／`tradedDates`、`getInstitutionalMarketDates`。

- [ ] **Step 1：寫失敗的測試**
  - `setupLoadDataMocks` 加參數 `Map<String, Set<DateTime>> marketDates = const {}`，stub `mockDb.getInstitutionalMarketDates(startDate: any(named: 'startDate'), endDate: any(named: 'endDate'))` 回它。
  - 新 group `法人沒有列的日子照 0 算（真的 DataSyncService）`：`TaiwanTime.debugNowOverride = () => T`（`T = DateTime(2026, 2, 13)`），`tearDown` 還原；用本地 container，`dataSyncServiceProvider.overrideWithValue(const DataSyncService())`，其他 override 同 `setUp`。股票 `createStock(market: 'TWSE')`。
    1. `今天沒進出：資料日期是今天、沒有不一致標記`：價格 T−11、T−2、T−1、T（都有收盤價）；法人列 T−2、T−1；`marketDates: {'TWSE': {T−11, T−2, T−1, T}}`。斷言 `dataDate == T`、`hasDataMismatch == false`、`latestPrice!.date == T`、`chip.institutionalHistory` 的日期 `== [T−2, T−1, T]`、最後一列 `foreignNet == 0`；`verify(() => mockDb.getInstitutionalMarketDates(startDate: T−10, endDate: T)).called(1)`。
    2. `上市法人還沒到：對齊前一天並標記不一致`：同上但 `marketDates: {'TWSE': {T−2, T−1}, 'TPEx': {T−2, T−1, T}}`。斷言 `dataDate == T−1`、`hasDataMismatch == true`、法人日期 `== [T−2, T−1]`。
    3. `今天沒成交：退回最後有成交的日子；收盤價空值的日子不補`：法人列只有 T−4；價格 T−4、T−2、T−1 有收盤價，T−3、T 收盤價空值（`createPrice` 的 `close` 改成可給 null，或直接建 `DailyPriceEntry`）；`marketDates: {'TWSE': {T−4, T−3, T−2, T−1, T}}`。斷言法人日期 `== [T−4, T−2, T−1]`、`dataDate == T−1`、`hasDataMismatch == true`。
    4. `補出來的列湊滿 2 列：法人算已量測，加上當沖就不再是資料不足`：法人列只有 T−1；價格 T−1、T；`marketDates: {'TWSE': {T−1, T}}`；當沖 stub 成一列（T），籌碼的其他查詢照 `loads all chip data` 那個測試 stub 成空（`minMeasuredDomains` 是 2，只有法人一個域仍是資料不足）。`loadData()` 再 `loadChipData()` 後 `chip.chipStrength!.measuredDomains == 2`、`isInsufficient` 為 false。

- [ ] **Step 2：跑測試確認紅**
  Run: `flutter test test/presentation/providers/stock_detail_notifier_test.dart`
  Expected: 測試 1、3、4 FAIL（資料日期退回 T−1／T−4、`measuredDomains` 是 1）；測試 2 在改之前就綠是預期的（它在 Step 5 的突變紅）；其餘測試照舊綠。

- [ ] **Step 3：實作**
  - `_load`：法人窗起點抽成區域變數 `instStart`（今天往前 `InstitutionalParams.institutionalLookbackDays`）；`getInstitutionalMarketDates(startDate: instStart, endDate: normalizedToday)` 加進同一組平行讀取；讀完立刻 `forSymbol(dbInstHistory, tradingDays: tradedDates(priceHistory), coveredDays: stock == null ? const {} : marketDates[stock.market] ?? const {}, from: instStart, to: normalizedToday)`；FinMind 備援照舊只在補完仍是空清單時走；之後才 `synchronizeDataDates`。
  - `chip_analysis_service.dart` 法人域「已量測」的註解改成設計「籌碼強度的資料不足」的意思：法人列數含補出來的 0，「已量測」＝兩個以上交易日量到法人資料（含沒進出的 0）。

- [ ] **Step 4：跑測試確認綠**
  Run: 同 Step 2
  Expected: 全部 PASS。

- [ ] **Step 5：突變（複本）**：把補零移到 `synchronizeDataDates` 之後（補同步後的清單）→ 測試 1、3 紅；拿掉補零 → 測試 1、3、4 紅；`coveredDays` 改成兩個市場合併 → 測試 2 紅；交易日改成所有價格列（含收盤價空值）→ 測試 3 紅；`from` 拿掉 → 測試 1 紅（T−11 那列）。`to` 拿掉是等價突變（價格與市場日期的查詢都在今天截止），帳本記 Ruling，`to` 的行為由 Task 1 的測試釘住。

- [ ] **Step 6：全套檢查** `flutter analyze`、`flutter test` → 0 issue、全綠。

- [ ] **Step 7：送審，審完停下等「提交」**（type `fix`）

### Task 3: 比較頁、產業排行、法人排行連買天數

**Files:**
- Modify: `lib/presentation/providers/comparison_provider.dart`（`_loadAllData`）
- Modify: `lib/presentation/providers/industry_ranking_provider.dart`（`industryRankingProvider`）
- Modify: `lib/data/database/dao/institutional_dao.dart`（`getInstitutionalRanking`；「60 日回看」註解改 90）
- Test: `test/presentation/providers/comparison_provider_test.dart`、`test/presentation/providers/industry_ranking_provider_test.dart`（新）、`test/data/database/dao/institutional_ranking_dao_test.dart`

**Interfaces:**
- Consumes: Task 1 的 `InstitutionalZeroFill.byMarket`／`forSymbol`／`tradedDates`、`getInstitutionalMarketDates`。

- [ ] **Step 1：寫失敗的測試**
  - 比較頁 `比較頁拿到補過的法人資料`（`TaiwanTime.debugNowOverride = () => T`；mock `getLatestDataDate`→T、`loadStockListData` 回 `stocks: {2330: 上市, 2331: 上櫃}` 與價格、`getInstitutionalHistoryBatch`、`getInstitutionalMarketDates`，估值／EPS／營收回空）：
    - 2330 價格 T−4、T−3、T−1、T 有收盤價，T−2 收盤價空值；法人列 T−4、T−1；`marketDates: {'TWSE': {T−4, T−3, T−2, T−1}, 'TPEx': {T−4, T}}`。
    - 2331 價格 T−4、T；法人列 T−4。
    - 斷言 `institutionalMap['2330']` 的日期 `== [T−4, T−3, T−1]`（T−3 是 0、T−2 收盤價空值不補、T 上市沒資料不補）；`institutionalMap['2331']` 的日期 `== [T−4, T]`；`verify(() => mockDb.getInstitutionalMarketDates(startDate: T−10, endDate: null)).called(1)`。
  - 產業排行（新檔；`T = DateTime(2026, 2, 13)`；真的 `AppDatabase.forTesting()`，override `databaseProvider` 與 `marketDataRepositoryProvider`（mock `getLatestDataDate` → T；provider 的日期都從它來，指數表是空的所以 `_marketReturnPct` 回 null，不用撥時鐘），讀 `industryRankingProvider(RankingWindow.d1).future`）：S001～S005 都是上市、產業 `半導體`，T−4～T 每天收盤價 100，每檔 T 那列明給 `priceChange: Value(1)`（d1 報酬直接用它，不回頭讀 T−1 的收盤價；否則 T−1 收盤價空值時 S001 的報酬是 null、被踢出成員，整個產業不足 5 檔）；S002 每天都有法人列（外資、投信 0，讓市場每天有資料）；S001 法人列 T−3、T−2、T 外資各 +1000。
    - `產業排行的 3 日合計照 0 算`：`institutionalNetShares == 2000`（T、補出的 T−1、T−2）。
    - `收盤價空值的日子不補`：S001 的 T−1 收盤價空值 → `institutionalNetShares == 3000`。
  - 法人排行（現有檔，`d1`～`d3` 用檔內日期，補一檔上櫃股 `6538`）：
    - `連買天數：有成交、市場當天有資料、這檔沒列的日子照 0 算 → 中斷`：2330 外資 d1、d3 買超（`seedDay`），d2 只有價格列（有收盤價）；3231 d2 有法人列。2330 `streakDays == 1`。
    - `收盤價空值的日子不打斷連買`：同上但 2330 的 d2 收盤價空值 → `streakDays == 2`。
    - `只有上櫃到的日子不補上市股`：d2 的法人列只有 6538 → 2330 `streakDays == 2`。

- [ ] **Step 2：跑測試確認紅**
  Run: `flutter test test/presentation/providers/comparison_provider_test.dart test/presentation/providers/industry_ranking_provider_test.dart test/data/database/dao/institutional_ranking_dao_test.dart`
  Expected: 新測試 FAIL（比較頁沒有 T−3 的列、產業排行 3000、法人排行 streak 2）；斷言「不補」的測試在修之前就綠是預期的，它們在 Step 5 的突變紅。

- [ ] **Step 3：實作**
  - 比較頁：讀法人時一併 `getInstitutionalMarketDates(startDate: instStartDate)`（跟法人讀取同一個起點、不給上界）；`institutional = byMarket(raw, pricesBySymbol: coreData.priceHistories, marketBySymbol: {股票代號: stocks[s].market}, marketDates, from: instStartDate)`；補過的 map 餵 5 日合計、雷達圖、摘要與 state。
  - 產業排行：`getInstitutionalMarketDates(startDate: 法人窗起點, endDate: analysisDate)`；`byMarket(institutional, pricesBySymbol: priceHistories, marketBySymbol: {for s in stocks: s.symbol: s.market}, marketDates, from: 法人窗起點, to: analysisDate)`。
  - 法人排行：歷史查詢改成 `SELECT *`、日期升冪，列用 `dailyInstitutional.map(row.data)` 轉；交易日用 Drift 的 `select(dailyPrice)` 讀榜上股票在 `[DateTime.parse(cutoff), latestDay]` 的價格列再 `tradedDates`；`getInstitutionalMarketDates(startDate: DateTime.parse(cutoff), endDate: latestDay)`；每檔 `forSymbol(rows, tradingDays, coveredDays: marketDates[該檔市場] ?? {}, from: DateTime.parse(cutoff), to: latestDay)`，`streak` 從補過的清單最後一列往前走；榜單（當天金額與排序）不動。

- [ ] **Step 4：跑測試確認綠**
  Run: 同 Step 2
  Expected: 全部 PASS，三個檔案原有測試照樣綠。

- [ ] **Step 5：突變（複本）**：三處各拿掉補零一次（各自的「照 0 算」測試紅）；比較頁與法人排行的 `coveredDays` 改成兩市場合併（市場測試紅）；比較頁、產業排行、法人排行的交易日改成所有價格列（收盤價空值測試紅）；法人排行的日期改用 `DateTime.parse(row.read<String>('date'))`（在台北時區的機器上要紅；紅不了就記帳本說明原因）。

- [ ] **Step 6：全套檢查** `flutter analyze`、`flutter test` → 0 issue、全綠。

- [ ] **Step 7：送審，審完停下等「提交」**（type `fix`）

### Task 4: 籌碼異常法人爆量

**Files:**
- Modify: `lib/domain/services/chip_anomaly_service.dart`
- Create: `test/domain/services/surge_reference.dart`（純 Dart，不 import `flutter_test`）
- Create: `test/domain/services/chip_anomaly_surge_zero_fill_test.dart`
- Create（帳本，不進 git）: `.superpowers/sdd/2026-12-11-institutional-no-activity-days/measure/surge_page.dart`

**Interfaces:**
- Consumes: Task 1 全部。
- Produces:
  - `typedef InstitutionalSurgeCandidate = ({String symbol, String name, String market, double totalNet, double ratio});`
  - `ChipAnomalyService.institutionalSurgeCandidates(DateTime date) → Future<List<InstitutionalSurgeCandidate>>`，標 `@visibleForTesting`（`package:meta`）：閘門前候選（已排除處置股、未套流動性閘門），依 `ratio` 由大到小、同倍率依代號。SQL 字串寫在這個方法裡（守門測試登記的是它）。`_detectInstitutionalSurge` 改成呼叫它再套流動性閘門、轉 `ChipAnomaly`，其餘不變。
  - `surge_reference.dart`：
    - `Map<String, double> surgeRatiosFromRows({required Map<String, List<DailyInstitutionalEntry>> institutional, required Map<String, List<DailyPriceEntry>> prices, required Map<String, String> marketBySymbol, required Map<String, Set<DateTime>> marketDates, required DateTime date})`：窗 `[date−60, date]`（正規化、兩端都含）；只留 `marketBySymbol` 有的代號、窗內的真實列；`byMarket` 補零；每檔依日期由新到舊；最新一列必須是真實列、日期是 `date`、淨額（外資＋投信＋自營，空值當 0）不是 0；基準＝接下來 30 列，至少 10 列、平均絕對值 > 0；`|今天| > 平均 × 5` 才放進結果，值是倍率。不排除處置股。
    - `Future<Map<String, double>> surgeReferenceRatios(AppDatabase db, DateTime date)`：讀整個 `stock_master`、`getAllInstitutionalInRange`／`getAllPricesInRange`（`[date−60, date 隔天]`）、`getInstitutionalMarketDates(startDate: date−60, endDate: date)`，再呼叫上一個。

- [ ] **Step 1：改寫前量一次**（先於任何程式改動）
  - 做快照：Python `sqlite3` 以 `mode=ro` 開 app 資料庫，`backup()` 到 `.superpowers/sdd/2026-12-11-institutional-no-activity-days/inst_snap.sqlite`，只印大小。
  - 寫 `measure/surge_page.dart`：開法照 `surge_cost2.dart`（`NativeDatabase.createInBackground`、`busy_timeout`＋WAL）；印三張表列數；基準日照 `surge_cost2.dart` 的取法（不分市場的 `MAX(date)`）；暖機一次後 7 次 `detectAnomaliesByMarket`，每次套 `surge_cost2.dart` 的 `StallProbe`；印耗時與最長卡頓的中位數。
  - 確認沒有其他 dart／flutter 行程後跑 `dart run .superpowers/sdd/2026-12-11-institutional-no-activity-days/measure/surge_page.dart <快照>`，結果記進帳本。
  Expected: 三張表列數都 > 0；整頁中位數在 0.2 秒上下（設計量到 223ms）。

- [ ] **Step 2：寫失敗的測試**（`chip_anomaly_surge_zero_fill_test`，真的 `AppDatabase.forTesting()`，日期全用本地 `DateTime`，今天 `T = DateTime(2026, 7, 24)`，每個日曆日都當交易日）
  - `等價測試：SQL 與參考算法的閘門前候選相同`：比 `{代號: ratio}`，鍵集合相等、每個值 `closeTo(參考, 1e-9)`；另斷言鍵集合 `== {'S001', …, 'S007'}`（防兩邊都空而綠）。資料：
    - S008（上市）、S009（上櫃）每天都有小額法人列，讓兩個市場天天有資料；S009 在 D＝T−5 沒有列。
    - S001（上市）：9 列真實列（其中一列剛好在 T−60）＋1 個補零日＋今天大額；T−61 另有一列。→ 補零湊滿 10 列、窗起點兩端。
    - S002（上市）：25 列舊的真實列＋最近 10 個補零日＋今天。→ 超過 31 列、補零把舊真實列擠出 30 列基準。
    - S003（上櫃）：D 有價格、沒有法人列（D 只有上市有資料）。→ 市場條件。
    - S004（上市）：某天兩筆價格列 `DateTime(d)`、`DateTime(d, 9)`、沒有法人列。→ 依日期鍵去重。
    - S005（上市）：某天法人列 `DateTime(d)`、價格列 `DateTime(d, 9)`。→ `EXCEPT` 用日期鍵。
    - S006（上市）：幾天收盤價空值的價格列、沒有法人列。→ 收盤價條件。
    - S007（上市）：今天大額，另有 T+1 的列。→ 窗的上界。
    - 七檔的今天淨額都要讓它在正確版本裡是候選；S003～S006 的特殊日子要落在今天之前的 30 列基準裡，突變才會改變倍率。
  - `基準有補出的 0 時平均變低`：10 列真實列每列 |淨額| 100、另有 5 個補零日、今天 600 → 候選，`ratio` 等於 600 ÷ (1000 ÷ 15)（不補時 6 倍也是候選，所以另斷言倍率值）。
  - `今天只有補出的 0 → 不是候選`。
  - `淨額含自營`：外資、投信 0、自營大額 → 候選。
  - `處置股照樣排除`：今天候選、`trading_warning` 有 T−10 的 `DISPOSAL` → 不在結果。
  - `依倍率由大到小`：兩檔候選，結果順序照 `ratio`。
  Run: `flutter test test/domain/services/chip_anomaly_surge_zero_fill_test.dart`
  Expected: 編譯錯誤（`institutionalSurgeCandidates` 未定義）。

- [ ] **Step 3：實作 `institutionalSurgeCandidates`**，SQL 用設計量過的寫法（`?1`＝窗起點 10 碼 `formatYmd(DateTime(y, m, d − 60))`、`?2`＝隔天 10 碼、`?3`＝今天 10 碼、`?4`＝處置股下限 `Variable.withDateTime(date − 30 天)`，跟現在一樣）：

```sql
WITH real AS (
  SELECT di.symbol, substr(di.date, 1, 10) AS d, di.date AS raw,
         COALESCE(di.foreign_net, 0) + COALESCE(di.investment_trust_net, 0)
           + COALESCE(di.dealer_net, 0) AS total_net,
         s.market
  FROM daily_institutional di JOIN stock_master s ON s.symbol = di.symbol
  WHERE di.date >= ?1 AND di.date < ?2
),
cov AS (SELECT DISTINCT d, market FROM real),
has_rows AS (SELECT DISTINCT symbol, market FROM real),
fill_days AS (
  SELECT dp.symbol, substr(dp.date, 1, 10) AS d
  FROM daily_price dp
  JOIN has_rows h ON h.symbol = dp.symbol
  JOIN cov ON cov.d = substr(dp.date, 1, 10) AND cov.market = h.market
  WHERE dp.close IS NOT NULL AND dp.date >= ?1 AND dp.date < ?2
  EXCEPT
  SELECT symbol, d FROM real
),
filled AS (
  SELECT symbol, d, raw, total_net, 1 AS is_real FROM real
  UNION ALL
  SELECT symbol, d, d, 0.0, 0 FROM fill_days
),
recent AS (
  SELECT symbol, total_net, is_real, d,
         ROW_NUMBER() OVER (PARTITION BY symbol ORDER BY d DESC, raw DESC) AS rn
  FROM filled
),
today AS (
  SELECT symbol, total_net FROM recent
  WHERE rn = 1 AND is_real = 1 AND total_net != 0 AND d = ?3
),
avg30d AS (
  SELECT symbol, AVG(ABS(total_net)) AS avg_abs_net FROM recent
  WHERE rn BETWEEN 2 AND 31 GROUP BY symbol
  HAVING COUNT(*) >= 10 AND AVG(ABS(total_net)) > 0
)
SELECT t.symbol, s.name, s.market, t.total_net,
       ABS(t.total_net) / a.avg_abs_net AS surge_ratio
FROM today t
JOIN avg30d a ON a.symbol = t.symbol
JOIN stock_master s ON s.symbol = t.symbol
WHERE ABS(t.total_net) > a.avg_abs_net * ${ChipAnomalyParams.institutionalSurgeMultiplier}
  AND t.symbol NOT IN (
    SELECT symbol FROM trading_warning
    WHERE warning_type = 'DISPOSAL' AND date >= ?4
  )
ORDER BY surge_ratio DESC, t.symbol
```

  `today` CTE 保留現有「必須是當日那筆、不是最近那筆」的註解要點。

- [ ] **Step 4：跑測試確認綠**
  Run: `flutter test test/domain/services/chip_anomaly_surge_zero_fill_test.dart test/domain/services/chip_anomaly_service_test.dart test/domain/services/chip_anomaly_surge_gating_test.dart`
  Expected: 全部 PASS；後兩個檔一行不改。

- [ ] **Step 5：突變（複本）**，等價測試都要紅：拿掉 `dp.close IS NOT NULL`；拿掉 `cov.market = h.market`；`EXCEPT` 那段改成比原始日期（`dp.date` 對 `di.date`）；`fill_days` 改成取原始日期 `dp.date`、以 `NOT EXISTS`（同日期鍵的真實列）排除、不經 `EXCEPT`（同一天兩筆價格列各補一列）；真實列（`di`）那一側的窗起點往前一天、上界改成 `<= ?3`、拿掉上界。下列是等價突變，不列、帳本記 Ruling：
  - 「這檔在窗內至少有一列真實列」（`has_rows`）：拔掉不改變任何候選（設計「等價測試」已寫明）。
  - `today` 的 `is_real = 1`：補出的列淨額是 0，`total_net != 0` 已經擋掉。
  - 價格（`dp`）那一側的窗：`cov` 只有窗內的日期，窗外的價格列配不到；這兩個條件只為了走得到索引，由 Step 6 的耗時確認。
  - `>=` 改 `>`：存的字串比 10 碼邊界長，前綴相同時一定比較大。

- [ ] **Step 6：改寫後量一次**：同一份快照、同一支 `surge_page.dart`。整頁中位數比 Step 1 多超過 250ms，或最長卡頓中位數多超過 16ms → 停下回報。結果記進帳本，然後刪快照。

- [ ] **Step 7：全套檢查** `flutter analyze`、`flutter test` → 0 issue、全綠。

- [ ] **Step 8：送審，審完停下等「提交」**（type `fix`；`surge_reference.dart` 一起提交）

### Task 5: 守門測試

**Files:**
- Create: `test/data/database/institutional_reader_guard_test.dart`

**Interfaces:**
- Consumes: 前面各 Task 的宣告名：`InstitutionalZeroFill.forSymbol`／`byMarket`、`getInstitutionalMarketDates`、`institutionalSurgeCandidates`。

規格照設計「守門測試」，以下是這份計畫定下的部分：

- 掃描器（寫在測試檔內）：
  - 產生兩種同長度的視圖：「去掉註解」（字串內容保留，raw SQL 樣式用）與「去掉註解與字串內容」（插值 `${…}` 也清掉，方法呼叫、Drift 樣式、大括號深度、「測試另外檢查」都用它）。清掉的字元換成空白、保留換行。
  - 自我檢查：每個掃描的檔案在第二種視圖上大括號平衡、深度不變成負的。
  - 最外層宣告：深度 0 的大括號若是 class／mixin／extension／enum 的本體，往內一層找成員；否則就是頂層宣告。宣告的結尾：所在層遇到 `;`，或在還沒出現括號深度 0 的 `=`／`=>`（`==` 不算）的宣告裡、括號深度 0 的 `{` 配對的 `}`（參數列裡的 `{int days = 30}` 的 `=` 在括號裡，不算）。
  - 名稱：跳過註解標記（`@x`、`@x(...)`）後，依文字裡最先出現的那一個決定：括號深度 0 的 `get 識別字`、括號深度 0 的 `識別字 =`（不是 `==`／`=>`）、括號深度 0 的 `識別字(` 或 `識別字<…>(`（泛型方法；`Function(` 是函式型別，不算）。所以 `get foo => ref.read(...)` 是 `foo`、`final x = foo(...)` 是 `x`。
- 樣式：
  - 方法呼叫：`\b(?:<名稱>)\s*\(`，名稱＝登記表裡「原始列的來源與宣告」、檔案是 `institutional_dao.dart` 的宣告名。
  - Drift 四條照設計原文。
  - raw SQL：`(?<!\bDELETE\s+)\b(?:FROM|JOIN)\s+(?:["`\[]?daily_institutional\b|\$\{\s*dailyInstitutional\b)`，不分大小寫。
- 登記表：設計「分類與檢查」那張表，加上 Task 1 的 `getInstitutionalMarketDates`（只讀日期）與 Task 4 的 `institutionalSurgeCandidates`（SQL 裡補零）。
- 「測試另外檢查」在第二種視圖上比：補零類的宣告含 `InstitutionalZeroFill\s*\.\s*(?:forSymbol|byMarket)\s*\(`；`loadBatchData` 含 `\bfillNoActivityDays\s*\(`；`tool/replay_calibrator.dart` 整檔含 `\bfillNoActivityDays\s*\(`。

- [ ] **Step 1：寫測試**：樣式命中／不命中樣本（設計列的每一個）、位置樣本（設計列的九個，加上 getter `Future<X> get foo => …`、欄位初始值 `final x = foo(…)`、泛型方法 `foo<T>(`，各斷言歸到的宣告名）、「測試另外檢查」的樣本（一個宣告只在註解裡寫了半形的 `fillNoActivityDays(`，要判成沒呼叫）、每個檔案的自我檢查、雙向比對（`expect(未登記, isEmpty)`、`expect(登記了但沒掃到, isEmpty)`）、另外檢查；檔頭說明寫「掃不到的」三項；`files.length > 100` 當 sanity floor。

- [ ] **Step 2：跑測試**
  Run: `flutter test test/data/database/institutional_reader_guard_test.dart`
  Expected: PASS。若有未登記的讀取點，先查清楚是不是設計漏列：是就照它的行為登記並記 Ruling，不是就修掃描器。

- [ ] **Step 3：看四種紅（複本）**：加一個沒登記的讀取點（例如在某個 provider 呼叫 `getInstitutionalHistory(`）；刪一筆登記；拔掉 `_load` 的 `InstitutionalZeroFill.forSymbol(` 呼叫；拔掉 `loadBatchData` 的 `fillNoActivityDays(` 呼叫但留下那行註解。四次都要紅。另外各弄壞一次掃描器的字串處理（插值裡的引號、raw string 的大括號）看自我檢查或位置樣本紅。

- [ ] **Step 4：全套檢查** `flutter analyze`、`flutter test` → 0 issue、全綠。

- [ ] **Step 5：送審，審完停下等「提交」**（type `test`）

### Task 6: 實際資料核對與文件

**Files:**
- Modify（帳本，不進 git）: `measure/inst_display_measure.py`；Create: `measure/real_data_check.dart`
- Modify（有需要時）: 設計文件的影響表與它的說明

- [ ] **Step 1：改 `inst_display_measure.py`**：快照路徑改用第二個參數、以 `mode=ro` 開；「市場當天有法人資料」（`cover`）改用整個 `stock_master`（含已下市）判斷，抽樣仍只算上市櫃中的股票。

- [ ] **Step 2：寫 `measure/real_data_check.dart`**（從 repo 根目錄 `dart run`；`openToolDatabase` 開快照，相對路徑 import `tool/tool_db.dart` 與 `test/domain/services/surge_reference.dart`）：
  - 跟 Python 同樣的 60 個資料日、同樣的抽樣條件，用 `forSymbol`＋`tradedDates`＋`getInstitutionalMarketDates` 算 `a_stale`／`a_days`、`b_diff`／`b_total`、`c_diff`／`c_total`；`surge_now` 用沒補的列、`surge_fix` 用 `surgeRatiosFromRows`（資料讀一次、逐日呼叫），都只算抽樣範圍內的股票。
  - 逐日比 `institutionalSurgeCandidates(day)` 與 `surgeRatiosFromRows(day)` 扣掉處置股（`DISPOSAL`、日期 ≥ day−30、沒有上界）的 `{代號: 倍率}`，範圍是整個 `stock_master`；印「不同的天數」。
  - 結尾 `close()`；只印計數。

- [ ] **Step 3：跑**：做新快照（同 Task 4 Step 1）；確認沒有其他 dart／flutter 行程後跑 Dart 腳本；它結束後跑 `python3 measure/inst_display_measure.py 5 <快照>`。
  Expected: 三組分子分母、`surge_now`、`surge_fix` 兩邊完全相同；SQL 與參考算法不同的天數 0。不同就查清楚規則、腳本或資料格式哪裡錯再往下。跑完刪快照。

- [ ] **Step 4：更新設計文件**：Python 的新數字跟影響表不同時，更新那幾列與它下面的說明（量測腳本跟補零規則的差異第一點不再成立；差異原因寫實際查到的）。其他列不重量。

- [ ] **Step 4b：實機**（Task 2 提交、CLI 重編之後）：
  - 用唯讀查詢挑幾檔「今天有收盤價、市場當天有法人列、這檔沒有法人列」的股票，上市、上櫃各挑，代號只在對話裡給 user，不寫進文件。
  - 請 user 開新版 GUI（不替 user 點畫面；要截圖先問）看：OHLCV 卡的日期是今天、籌碼分頁法人表格最新一列是今天的 0；頁頭的日期列沒有紅字、沒有同步警示。
  - 觀察時點：OHLCV 與法人表格在該市場那輪更新之後（上櫃 15:30、上市 21:30）；頁頭要在 21:30 那輪之後（上市股）、隔天開盤前或非交易日看，收盤後到午夜這段頁頭顯示即時報價、修之前也看不到紅字。
  - 結果記進帳本；不符就停下查。這一步要等實際的更新時點，Step 5～7 不等它；它的結果在總審查之後才回來也照樣記，不符時另開修法。

- [ ] **Step 5：文件檢查**：`.claude/rules/update-pipeline.md` 的 `BatchDataBuilder` 敘述、`CLAUDE.md` 關鍵路徑表要不要加 `institutional_zero_fill.dart`；要改 CLAUDE.md 時用 claude-md-management skill、先問 user。

- [ ] **Step 6：全套檢查** `flutter analyze`、`flutter test`、`dart compile kernel tool/daily_update.dart -o build/daily_update.dill`。

- [ ] **Step 7：總審查**：送 opus 審整段（Task 1 起點到現在）的 diff，含設計文件；Critical／Important 修完（每個修法先有紅的測試）；停下等「提交」（設計文件有改時 type `docs`，修法另一個 commit）。
