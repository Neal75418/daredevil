# 個股頁各區塊標資料時間 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 個股頁各區塊在資料日期跟頁頭價格不同時標出日期；週、月、季的資料一律標期間；開高低收卡標題改寫實際日期。

**Architecture:** 一個純規則（`DataAsOfRule`）決定每個區塊要不要標、標什麼；一個小字元件（`DataAsOfLabel`）負責顯示；基準日由一個 provider（`stockDetailAsOfBasisProvider`）提供，跟頁頭共用「是否用即時報價」的判斷。各分頁把 `AsOfContext`（基準日、現在、民國年設定）傳給各區塊，區塊用自己最新一筆的日期算標籤。

**Tech Stack:** Flutter / Dart 3、Riverpod 3、easy_localization、Drift。

**Spec:** `docs/plans/2026-12-09-data-as-of-labels-design.md`

## Global Constraints

- implementer 不 commit。每個 Task 完成後送 `pr-review-toolkit:code-reviewer`（opus）審，Critical／Important 修完再審，不設輪數上限，第 3 輪還有 Critical／Important 先停下報告；審完停下，等 user 說「提交」才 commit（Conventional Commits，英文前綴、繁中描述，feat／fix 要有內文，不加 Co-Authored-By）。
- 標籤樣式：`theme.textTheme.labelSmall`，顏色 `theme.colorScheme.onSurfaceVariant`；不加圖示、不用警示色、不用紅綠。
- 日期格式：`'${d.month}/${d.day}'`（不補零，同頁頭）；年份與 `now` 不同時前面加年份：`2025/12/31`，民國年設定開啟時 `114/12/31`（`TaiwanDateFormatter.toROCYear`）。
- 季別格式同 EPS 表：`'2026 Q3'`，民國年設定開啟時 `TaiwanDateFormatter.formatQuarter(year, quarter)`；季別 = `((date.month - 1) ~/ 3) + 1`。
- 文字（zh／en，key 固定）：
  - `dataAsOf.daily`：`{date} 資料`／`As of {date}`
  - `dataAsOf.weekly`：`{date} 資料・每週`／`As of {date} · weekly`
  - `dataAsOf.monthlyPublished`：`{date} 公布・每月`／`Published {date} · monthly`
  - `stockDetail.tradingOn`：`{date} 交易`／`Trading · {date}`
- 比日期不比時刻：`DateContext.normalize` 後相等即同一天；比基準日舊或新都標。
- 「現在」在分頁 build 時取 `DeviceTime.now()`（同頁頭 `_formatDataDate`），以 `AsOfContext.now` 往下傳；元件與規則本身不直接讀時間。
- 註解寫現在式，不寫改動歷史、日期、審查編號。
- `flutter analyze` 0 issue（info 也擋）；全套 `flutter test` 綠。每條新測試都要先看到它紅。
- 公開 repo：測試與文件不寫能反推持股的內容；代號沿用既有測試的 `2330`。

## Review Focus

1. 頁面開著時即時報價開始或結束（盤中第一輪報價進來、收盤後官方資料寫入）→ 基準日要跟著變，標籤跟著出現或消失。Task 1 的 provider 測試涵蓋。
2. 跨年：1/2 看 12/31 的資料 → 日期要帶年份，民國年設定要生效。Task 1 的規則測試涵蓋。
3. 資料是空的（新上市、ETF 沒籌碼）→ 不出現標籤、不當掉；頁面日期是 null → 每日資料照標。Task 1 規則測試＋Task 2、3 各區塊的空資料測試涵蓋。
4. 窄螢幕加大字級：標題列放不下標籤時換到下一行，不溢位。Task 2 的窄螢幕測試涵蓋。
5. 獲利能力的股東權益報酬率季別比損益表舊 → 那一格另標季別；相同時不標。Task 3 涵蓋。

---

### Task 1: 標籤規則、元件、基準日，與技術分頁

**Files:**
- Create: `lib/presentation/widgets/data_as_of_label.dart`
- Create: `lib/presentation/screens/stock_detail/widgets/stock_detail_as_of.dart`
- Modify: `lib/domain/services/live_quote/live_quote_merge.dart`（`MergedPrice`）
- Modify: `lib/presentation/screens/stock_detail/widgets/stock_detail_header.dart`（`StockHeaderLive.from`）
- Modify: `lib/presentation/providers/live_price_provider.dart`
- Modify: `lib/presentation/screens/stock_detail/tabs/technical/ohlcv_card.dart`、`technical_tab.dart`
- Modify: `assets/translations/zh-TW.json`、`assets/translations/en.json`
- Test: `test/presentation/widgets/data_as_of_label_test.dart`（新）、`data_as_of_label_zh_test.dart`（新）、`data_as_of_label_en_test.dart`（新）
- Test: `test/domain/services/live_quote/live_quote_merge_test.dart`、`test/presentation/providers/stock_detail_as_of_basis_test.dart`（新）
- Test: `test/presentation/screens/stock_detail/tabs/technical/ohlcv_card_test.dart`、`test/presentation/screens/stock_detail/tabs/technical/technical_tab_test.dart`（新）

**Interfaces:**
- Produces（`data_as_of_label.dart`）：
  - `enum DataAsOfKind { daily, weekly, monthlyPublished, quarterly }`
  - `@immutable class DataAsOf { const DataAsOf(this.kind, this.dateText); final DataAsOfKind kind; final String dateText; String text(); }`（含 `==`／`hashCode`／`toString`；`quarterly` 的 `text()` 直接回 `dateText`，其餘走 `dataAsOf.*` 翻譯）
  - `@immutable class AsOfContext { const AsOfContext({required this.basis, required this.now, required this.showRocYear}); final DateTime? basis; final DateTime now; final bool showRocYear; }`
  - `abstract final class DataAsOfRule`：`static DataAsOf? daily(DateTime? date, AsOfContext c)`、`weekly(...)`、`monthlyPublished(...)`、`quarterly(DateTime? quarterEnd, AsOfContext c)`、`static String formatDate(DateTime date, AsOfContext c)`
  - `class DataAsOfLabel extends StatelessWidget { const DataAsOfLabel(this.asOf, {super.key}); final DataAsOf asOf; }`
- Produces（`MergedPrice`）：`bool get showsLivePrice`（`kind == live && live != null && price != null && previousClose != null`），`StockHeaderLive.from` 改用它判斷。
- Produces（`live_price_provider.dart`）：`final stockDetailAsOfBasisProvider = Provider.autoDispose.family<DateTime?, String>`：`showsLivePrice` 時回 `DateContext.normalize(merged.live!.date)`，否則回 `stockDetailProvider(symbol)` 的 `dataDate` 正規化後的值（null 照回 null）。
- Produces（`stock_detail_as_of.dart`）：`AsOfContext watchStockDetailAsOf(WidgetRef ref, String symbol)`：watch 基準日 provider 與 `settingsProvider.select((s) => s.showROCYear)`，`now: DeviceTime.now()`。
- Produces（`OhlcvCard`）：新增 `required AsOfContext asOf` 參數。

- [ ] **Step 1: 寫規則測試（`data_as_of_label_test.dart`，只測 `DataAsOfRule`，不經翻譯）**

```dart
final now = DateTime(2026, 12, 9, 10);
AsOfContext ctx({DateTime? basis, bool roc = false, DateTime? at}) =>
    AsOfContext(basis: basis, now: at ?? now, showRocYear: roc);

test('每日資料與基準日同一天不標', () {
  expect(DataAsOfRule.daily(DateTime(2026, 12, 8), ctx(basis: DateTime(2026, 12, 8, 15))), isNull);
});
test('每日資料比基準日舊時標日期', () {
  expect(DataAsOfRule.daily(DateTime(2026, 12, 8), ctx(basis: DateTime(2026, 12, 9))),
      const DataAsOf(DataAsOfKind.daily, '12/8'));
});
test('每日資料比基準日新時也標', () {
  expect(DataAsOfRule.daily(DateTime(2026, 12, 9), ctx(basis: DateTime(2026, 12, 8))),
      const DataAsOf(DataAsOfKind.daily, '12/9'));
});
test('沒有基準日時每日資料照標', () {
  expect(DataAsOfRule.daily(DateTime(2026, 12, 8), ctx()), const DataAsOf(DataAsOfKind.daily, '12/8'));
});
test('沒有資料日期時不標（四種都是）', () { /* daily/weekly/monthlyPublished/quarterly 傳 null 都回 null */ });
test('週、月資料就算與基準日同一天也標', () {
  expect(DataAsOfRule.weekly(DateTime(2026, 12, 4), ctx(basis: DateTime(2026, 12, 4))),
      const DataAsOf(DataAsOfKind.weekly, '12/4'));
  expect(DataAsOfRule.monthlyPublished(DateTime(2026, 11, 20), ctx(basis: DateTime(2026, 11, 20))),
      const DataAsOf(DataAsOfKind.monthlyPublished, '11/20'));
});
test('季別：季末日期換成 2026 Q3；民國年設定時 115 Q3', () {
  expect(DataAsOfRule.quarterly(DateTime(2026, 9, 30), ctx()), const DataAsOf(DataAsOfKind.quarterly, '2026 Q3'));
  expect(DataAsOfRule.quarterly(DateTime(2026, 9, 30), ctx(roc: true)), const DataAsOf(DataAsOfKind.quarterly, '115 Q3'));
});
test('跨年時日期帶年份；民國年設定時用民國年', () {
  final jan2 = DateTime(2027, 1, 2, 10);
  expect(DataAsOfRule.formatDate(DateTime(2026, 12, 31), ctx(at: jan2)), '2026/12/31');
  expect(DataAsOfRule.formatDate(DateTime(2026, 12, 31), ctx(at: jan2, roc: true)), '115/12/31');
  expect(DataAsOfRule.formatDate(DateTime(2026, 12, 31), ctx(at: DateTime(2026, 12, 31))), '12/31');
});
```

- [ ] **Step 2: 寫翻譯全文測試**：`data_as_of_label_zh_test.dart` 與 `data_as_of_label_en_test.dart`（翻譯寫入全域，所以中英各一檔，照 `live_quote_status_zh_test.dart` 的寫法用 `buildProviderTestApp(..., zhTranslations: true)`／`enTranslations: true`）。斷言 `DataAsOfLabel` 顯示：
  - zh：`12/8 資料`、`12/4 資料・每週`、`11/20 公布・每月`、`2026 Q3`
  - en：`As of 12/8`、`As of 12/4 · weekly`、`Published 11/20 · monthly`、`2026 Q3`
  - 另斷言 `DataAsOfLabel` 的 `Text` 樣式顏色等於 `Theme.of(context).colorScheme.onSurfaceVariant`。

- [ ] **Step 3: 寫 `MergedPrice.showsLivePrice` 測試**（`live_quote_merge_test.dart` 新增 group）：live 且有價、有昨收 → true；official、fallback → false；live 但 `previousClose` 為 null → false。並在 `stock_detail_header_test.dart` 加一條：`showsLivePrice` 為 false 時 `StockHeaderLive.from` 回 null（取同一個 merged）。

- [ ] **Step 4: 寫基準日 provider 測試（`stock_detail_as_of_basis_test.dart`）**：覆寫 `stockDetailProvider`（照 `fundamentals_tab_test.dart` 的 `FakeStockDetailNotifier`）與即時報價中心（照 `test/presentation/providers/watchlist_live_price_test.dart` 的做法），用 `ProviderContainer` 讀 `stockDetailAsOfBasisProvider('2330')`：
  - 沒有今天的即時報價 → 等於 `dataDate`（正規化）。
  - 有今天的即時報價（`showsLivePrice`）→ 等於即時報價的日期，即使 `dataDate` 是前一天。
  - `dataDate` 為 null 且沒有即時報價 → null。
  - 同一個 container 先讀一次（`dataDate` 前一天、沒有報價），再放入今天的即時報價 → 再讀變成今天（Review Focus 1）。

- [ ] **Step 5: 改開高低收卡測試（`ohlcv_card_test.dart`）**：既有建構呼叫補上 `asOf:`；新增
  - 價格日期等於 `asOf.now` 那天 → 標題 `stockDetail.todayTrading`（測試 app 沒載翻譯，找 key 字串）。
  - 價格日期是前一天 → 標題 `stockDetail.tradingOn`，且找不到 `stockDetail.todayTrading`。
  - `latestPrice` 為 null → 標題 `stockDetail.todayTrading`。

- [ ] **Step 6: 寫技術分頁接線測試（`technical_tab_test.dart`，新）**：照 `fundamentals_tab_test.dart` 覆寫 `stockDetailProvider` 與 `settingsProvider`，另覆寫 `stockDetailAsOfBasisProvider('2330')` 為固定日期；`priceHistory` 用 `DeviceTime.now()` 往回推的日期造（撥時間也成立）。選一個副圖指標使「指標數值」出現：
  - 價格歷史最後一天 ≠ 基準日 → 「指標數值」標題列出現 `DataAsOfLabel`，`asOf == DataAsOf(DataAsOfKind.daily, <最後一天 M/D>)`。
  - 相同 → 找不到 `DataAsOfLabel`。
  - 開高低收卡拿到的 `asOf.basis` 等於覆寫的基準日。

- [ ] **Step 7: 執行 Step 1～6 的測試，確認是紅的**

Run: `flutter test test/presentation/widgets/data_as_of_label_test.dart test/presentation/widgets/data_as_of_label_zh_test.dart test/presentation/widgets/data_as_of_label_en_test.dart test/domain/services/live_quote/live_quote_merge_test.dart test/presentation/providers/stock_detail_as_of_basis_test.dart test/presentation/screens/stock_detail/tabs/technical/ test/presentation/screens/stock_detail/widgets/stock_detail_header_test.dart`
Expected: 編譯失敗（`DataAsOfRule`、`showsLivePrice`、`stockDetailAsOfBasisProvider`、`asOf:` 不存在）

- [ ] **Step 8: 實作** Interfaces 列的所有項目與兩份翻譯檔的 key。`TechnicalTab` 用 `watchStockDetailAsOf(ref, widget.symbol)` 取 `AsOfContext`；「指標數值」的 `SectionHeader` 只在 `DataAsOfRule.daily(priceHistory.last.date, ctx)` 非 null 時傳 `trailing: DataAsOfLabel(...)`（null 時不傳，維持原本版面）。

- [ ] **Step 9: 執行 Step 7 的指令**

Expected: 全部 PASS

- [ ] **Step 10: 突變**（在複本跑、還原原始 bytes，不用 git checkout；腳本與紀錄放 `.superpowers/sdd/2026-12-09-data-as-of-labels/`）：`daily` 的同日判斷拿掉、`basis == null` 分支改成不標、`showsLivePrice` 四個子條件各拔一次、跨年判斷拿掉、民國年分支拿掉、provider 的 `showsLivePrice` 分支拿掉、`TechnicalTab` 不傳 trailing、開高低收卡的今天判斷拿掉。每個都要有測試轉紅。

- [ ] **Step 11: 全套與靜態檢查**

Run: `flutter analyze` 與 `flutter test > .superpowers/sdd/2026-12-09-data-as-of-labels/suite1.log 2>&1; tail -5 .superpowers/sdd/2026-12-09-data-as-of-labels/suite1.log`
Expected: `No issues found!`；`All tests passed!`

- [ ] **Step 12: 送審、修完後停下等「提交」**（commit 訊息：`feat: 個股頁技術分頁標資料日期，開高低收卡標題改寫實際日期`）

---

### Task 2: 籌碼分頁與董監分頁

**Files:**
- Modify: `lib/presentation/screens/stock_detail/tabs/chip/chip_tab.dart`、`institutional_section.dart`、`margin_trading_section.dart`、`distribution_section.dart`、`insider_section.dart`
- Modify: `lib/presentation/screens/stock_detail/widgets/shareholding_section.dart`、`day_trading_section.dart`
- Modify: `lib/presentation/screens/stock_detail/tabs/insider_tab.dart`
- Test: `test/presentation/screens/stock_detail/tabs/chip/` 下四個 section 測試、`test/presentation/screens/stock_detail/widgets/shareholding_section_test.dart`、`day_trading_section_test.dart`、`test/presentation/screens/stock_detail/tabs/insider_tab_test.dart`、`test/presentation/screens/stock_detail/tabs/chip/chip_tab_test.dart`（新）

**Interfaces:**
- Consumes: Task 1 的 `AsOfContext`、`DataAsOfRule`、`DataAsOfLabel`、`watchStockDetailAsOf`。
- Produces: 六個 section 都新增 `required AsOfContext asOf` 參數。

| Section | 規則 | 日期取自 |
|---|---|---|
| `InstitutionalSection` | `daily` | 最新一筆（`history.last`，同摘要卡） |
| `ShareholdingSection` | `daily` | 排序後最後一筆（同摘要） |
| `MarginTradingSection` | `daily` | 排序後最新一筆（同摘要） |
| `DayTradingSection` | `daily` | 排序後最後一筆（同摘要） |
| `DistributionSection` | `weekly` | 所有列中最大的日期 |
| `InsiderSection` | `monthlyPublished` | 排序後最新一筆（同摘要） |
| `InsiderTab` 指標卡那一排 | `monthlyPublished` | `insiderHistory.first`（同三張卡） |

- [ ] **Step 1: 改各 section 測試**：既有建構呼叫補上 `asOf:`；每個 section 新增：
  - 每日資料：最新一筆 ≠ 基準日 → 該 section 的 `SectionHeader` 子樹內有 `DataAsOfLabel`，`asOf` 等於預期值；相同 → 沒有 `DataAsOfLabel`。
  - 集保、董監：基準日與資料同一天也有標籤（`weekly`／`monthlyPublished`）。
  - 空資料 → 沒有 `DataAsOfLabel`、不拋例外（Review Focus 3）。
  - `InstitutionalSection`、`MarginTradingSection`：`SectionHeader` 的上緣（`tester.getTopLeft`）在第一張摘要卡之上（設計：摘要卡移到標題下面）。

- [ ] **Step 2: 窄螢幕測試**（`margin_trading_section_test.dart`）：360×800、`textScaler` 2.0、真實中文翻譯（`buildProviderTestApp(..., zhTranslations: true)`，放獨立的 `_zh_test` 檔），斷言 `tester.takeException()` 為 null，且標籤的上緣低於標題文字的下緣（換到下一行）（Review Focus 4）；同一檔再斷言 `find.bySemanticsLabel('12/8 資料')` 找得到一個（標籤沒有被排除在報讀之外）。

- [ ] **Step 3: 董監分頁測試（`insider_tab_test.dart`）**：有資料時指標卡那一排正上方有 `DataAsOfLabel(DataAsOf(DataAsOfKind.monthlyPublished, …))`，其上緣低於前一個元件、下緣高於第一張 `MetricCard` 的上緣；沒有資料時沒有標籤。

- [ ] **Step 4: 籌碼分頁接線測試（`chip_tab_test.dart`，新）**：覆寫 `stockDetailProvider`（`loadChipData` 不做事）、`settingsProvider`、`stockDetailAsOfBasisProvider('2330')`；融資最新一筆比基準日舊、法人與基準日同一天 → 融資區塊有標籤、法人區塊沒有。

- [ ] **Step 5: 執行，確認紅**

Run: `flutter test test/presentation/screens/stock_detail/tabs/chip/ test/presentation/screens/stock_detail/widgets/shareholding_section_test.dart test/presentation/screens/stock_detail/widgets/day_trading_section_test.dart test/presentation/screens/stock_detail/tabs/insider_tab_test.dart`
Expected: 編譯失敗（`asOf:` 不存在）

- [ ] **Step 6: 實作**：各 section 加參數並在 `SectionHeader` 傳 `trailing`（規則回 null 時不傳）；法人與融資把摘要卡移到 `SectionHeader` 之後（內容不變）；`ChipTab`、`InsiderTab` 用 `watchStockDetailAsOf` 取 context 往下傳；董監分頁在指標卡那一排上方放一行靠右的 `DataAsOfLabel`（間距 `DesignTokens.spacing4`）。

- [ ] **Step 7: 執行 Step 5 的指令**，Expected: 全部 PASS

- [ ] **Step 8: 突變**：每個 section 的 trailing 改成永遠不傳、`weekly`／`monthlyPublished` 改成 `daily`、法人與融資的摘要卡搬回標題上方、`ChipTab` 傳固定的 null 基準日。每個都要有測試轉紅。

- [ ] **Step 9: 全套與靜態檢查**（同 Task 1 Step 11，log 寫 `suite2.log`）

- [ ] **Step 10: 送審、修完後停下等「提交」**（commit 訊息：`feat: 個股頁籌碼與董監分頁標資料日期`）

---

### Task 3: 基本面分頁（含獲利能力的季別）與收尾

**Files:**
- Modify: `lib/data/database/dao/financial_data_dao.dart`（`getLatestQuarterMetrics`）
- Modify: `lib/data/loaders/stock_fundamentals_loader.dart`（`FundamentalsResult`、`_loadFinancialStatements`）
- Modify: `lib/presentation/providers/stock_detail_state.dart`（`FundamentalsState`、`StockDetailState.copyWith`）、`stock_detail_provider.dart`（`loadFundamentals`）
- Modify: `lib/presentation/screens/stock_detail/tabs/fundamentals/fundamentals_tab.dart`、`profitability_card.dart`
- Modify: `CHANGELOG.md`
- Test: `test/data/loaders/stock_fundamentals_loader_test.dart`、DAO 測試（`getLatestQuarterMetrics` 既有測試所在檔；沒有就新增 `test/data/database/dao/financial_data_dao_quarter_metrics_test.dart`，用 in-memory DB）、`test/presentation/providers/stock_detail_state_test.dart`、`test/presentation/providers/stock_detail_notifier_test.dart`、`test/presentation/screens/stock_detail/tabs/fundamentals_tab_test.dart`、`test/presentation/screens/stock_detail/tabs/fundamentals/profitability_card_test.dart`

**Interfaces:**
- Consumes: Task 1 的 `AsOfContext`、`DataAsOfRule`、`DataAsOfLabel`、`watchStockDetailAsOf`。
- Produces:
  - `Future<({DateTime? date, Map<String, double> metrics})> getLatestQuarterMetrics(String symbol)`：`date` 是最新一筆 INCOME 的日期；沒有資料時 `(date: null, metrics: {})`。
  - `FundamentalsResult` 新增 `DateTime? quarterDate`、`DateTime? roeQuarterDate`。`roeQuarterDate`：ROE 來自 DAO 的 metrics → 等於 `quarterDate`；來自 `getROEHistoryBatch` → `roe.first.date`；沒有 ROE → null。
  - `FundamentalsState` 新增 `final DateTime? latestQuarterDate`、`final DateTime? roeQuarterDate`（`copyWith` 與 `StockDetailState.copyWith` 同步加）。
  - `ProfitabilityCard({required Map<String, double> metrics, DataAsOf? quarter, DataAsOf? roeQuarter})`：`quarter` 顯示在「獲利能力」標題同一行右側；`roeQuarter` 非 null 時在 ROE 那一格的名稱下面多一行小字。

- [ ] **Step 1: 資料層測試**
  - DAO：同一檔有 2026-06-30 與 2026-09-30 的 INCOME → `date == DateTime(2026, 9, 30)`、metrics 是 09-30 那季的值；沒有 INCOME → `(date: null, metrics: isEmpty)`。
  - loader：既有 `getLatestQuarterMetrics` stub 改回傳 record；新增「ROE 由 `getROEHistoryBatch` 補、那筆日期 2026-06-30、損益表 2026-09-30 → `roeQuarterDate` 是 06-30、`quarterDate` 是 09-30」；「DB 已有 ROE → `roeQuarterDate == quarterDate`」；「沒有 EPS → 兩個都是 null」。
  - state／notifier：`loadFundamentals` 後 `fundamentals.latestQuarterDate`、`roeQuarterDate` 等於 loader 回傳值。

- [ ] **Step 2: 畫面測試**
  - `profitability_card_test.dart`：傳 `quarter: DataAsOf(DataAsOfKind.quarterly, '2026 Q3')` → 標題列有該標籤；`roeQuarter` 為 null → 只有一個 `DataAsOfLabel`；`roeQuarter: DataAsOf(DataAsOfKind.quarterly, '2026 Q2')` → ROE 那一格有第二個標籤（Review Focus 5）。
  - `fundamentals_tab_test.dart`（覆寫 `stockDetailAsOfBasisProvider`）：
    - 估值日期 ≠ 基準日 → 估值那排上方有 `DataAsOfLabel(DataAsOf(DataAsOfKind.daily, …))`；相同 → 沒有。
    - ETF 代號（`StockPatterns.isEtfCode` 為 true 的代號，例如 `0050`）且有估值資料、日期 ≠ 基準日 → 估值那排沒有標籤。
    - `latestPER` 為 null → 沒有標籤。
    - `latestQuarterDate` 與 `roeQuarterDate` 相同 → `ProfitabilityCard.roeQuarter` 為 null；不同 → 非 null。

- [ ] **Step 3: 執行，確認紅**

Run: `flutter test test/data/loaders/stock_fundamentals_loader_test.dart test/presentation/providers/stock_detail_state_test.dart test/presentation/providers/stock_detail_notifier_test.dart test/presentation/screens/stock_detail/tabs/fundamentals_tab_test.dart test/presentation/screens/stock_detail/tabs/fundamentals/profitability_card_test.dart` 加上 DAO 測試檔
Expected: 編譯失敗（record 欄位、`latestQuarterDate`、`quarter:` 不存在）

- [ ] **Step 4: 實作** Interfaces 列的項目。估值日期用 `DateTime.parse(latestPER.date)`；ETF 判斷用 `StockPatterns.isEtfCode(widget.symbol)`；估值那排與董監分頁同樣在上方放一行靠右的標籤。

- [ ] **Step 5: 執行 Step 3 的指令**，Expected: 全部 PASS

- [ ] **Step 6: update 鏈終驗**（DAO 在 CLI 的編譯閉包內）

Run: `dart compile kernel tool/daily_update.dart -o build/daily_update.dill`
Expected: 成功產出，沒有錯誤

- [ ] **Step 7: 突變**：ETF 判斷拿掉、ROE 季別比較改成永遠相同、DAO 的 `date` 改回 null、loader 的 `roeQuarterDate` 一律等於 `quarterDate`、估值標籤規則改成 `weekly`。每個都要有測試轉紅。

- [ ] **Step 8: CHANGELOG**：`[Unreleased]` 的 Added 加一條（照既有寫法、寫使用者看得到的效果）：個股頁各區塊的資料日期跟頁頭價格不同時會標出日期；集保、董監持股、獲利能力一律標期間；開高低收卡標題寫實際日期。CHANGELOG 被測試當原始碼讀，改完跑 `grep -rln "CHANGELOG" test` 找到的測試。

- [ ] **Step 9: 全套與靜態檢查**（同 Task 1 Step 11，log 寫 `suite3.log`）

- [ ] **Step 10: 送審、修完後停下等「提交」**（commit 訊息：`feat: 個股頁基本面標資料日期與獲利能力季別`）

- [ ] **Step 11: 實機檢查**（提交後；App 由 user 操作頁面，我只截圖，關閉或重開 App 前先問）：
  - 盤中：任一檔個股頁 → 籌碼分頁法人、外資持股、融資、當沖與基本面估值都標「前一交易日 資料」；技術分頁卡片標題「M/D 交易」。
  - 收盤後、晚上九點前：融資、外資持股、當沖、估值中還沒更新的會標；法人與頁頭同一天不標。
  - 任何時候：集保「M/D 資料・每週」、董監「M/D 公布・每月」、獲利能力「2026 Q3」。
  - 結果補寫在本計畫檔尾。

## 實作後的修正（與本計畫不同的地方）

- 工作目錄是 `.superpowers/sdd/2026-12-09-data-as-of-labels-plan/`（Task 1 Step 10、11 寫的是 `…-labels/`）。
- Task 1：`MergedPrice.showsLivePrice` 只判斷 `kind == live`（Interfaces 寫四個子條件）。即時報價的價格與昨收都不會是 null，`kind == live` 時一定帶著那一筆報價，其餘三個條件走不到。
- Task 3：估值日期用 `DateTime.tryParse`（Step 4 寫 `DateTime.parse`）：日期解析不了時不標、分頁照常顯示。
- Task 3：獲利能力卡只剩 ROE（三個比率都沒畫）時，標題標 ROE 那一季、那一格不另標；ROE 季別的位置是名稱下面另起一行。設計文件已同步。
- 總審查：`watchStockDetailAsOf` 另外 watch `liveQuoteBoundaryProvider`（Interfaces 只寫基準日與民國年）。基準日沒變時跨過午夜也要重讀「現在」，開高低收卡的「今日交易」才不會過期；原本只靠個股頁本身 watch 這個 provider 帶著分頁重建。

## 實機檢查結果

### 2026-12-10 盤中（約 09:25–13:05，macOS Debug 版，含 dff0317d）

一檔個股，頁頭用當天的即時報價（基準日 12/10）。

| 位置 | 畫面 | 結果 |
|:--|:--|:--|
| 技術分頁：開高低收卡標題 | 「12/9 交易」 | ✓ |
| 技術分頁：指標數值（點選副圖指標後才出現） | 「12/9 資料」 | ✓ |
| 籌碼：法人買賣超、外資持股、融資融券、當沖交易 | 「12/9 資料」 | ✓ |
| 籌碼：股權分散 | 「12/4 資料・每週」 | ✓ |
| 籌碼：董監持股；董監分頁 | 「11/20 公布・每月」 | ✓ |
| 基本面：估值那一排 | 「12/8 資料」 | ✓（見下） |
| 基本面：獲利能力卡 | 「115 Q3」（民國年設定開著）；ROE 與損益表同一季，那一格不另標 | ✓ |

- 估值標 12/8，不是前一交易日 12/9：本機資料庫的上市估值最新就是 12/8。上市估值用 `BWIBBU_ALL`，15:30／21:30 那兩輪拿到的仍是前一交易日（`2026-09-26-market-data-finality-design.md`），標籤照實標出資料日期。
- 沒看到：ROE 季別與損益表不同時「名稱下面另起一行」的版面（這檔兩者同一季），由 widget 測試「ROE 那一格多一行季別時，各格名稱仍在同一行」守。
- 順帶看到：董監分頁「持股歷史」每個月出現兩列（例如 2026/11 兩列）。根因與設計文件「順帶發現」第一條相同（每月兩個出表日期），那一條只寫到「本月持股變化」那張卡，沒寫到歷史表。

### 2026-12-10 收盤後（約 18:10，同一個 Debug 版）

- 15:30 的更新在 App 外完成時，App 一直開著，所以個股頁沒有重讀：開高低收卡仍是前一輪的資料，標題照實標日期。在今日頁下拉重新整理（重讀資料庫、發現 App 外已更新、通知各頁重讀）後再進個股頁才重讀。這是設計文件「已知限制」寫過的行為。
- 重讀後開高低收卡仍標「12/9 交易」，K 線最後一根已是 12/10：卡片顯示的是「對齊法人」的價格，而 15:31 那輪上市法人端點回的還是 12/9（日誌「[TWSE] 法人資料: 1342 筆 (2026-12-09)」），資料庫裡 12/10 只有上櫃的法人。符合設計文件「開高低收卡」一節。
- 「法人與頁頭同一天、不標日期」要等上市法人進來（21:30 那輪）才看得到，移到那輪之後檢查。

### 2026-12-10 晚上（約 22:33–22:45，21:30 那輪之後）

App 從當時的工作樹重編（含 702863ef 與還沒提交的董監畫面修正），同一檔上市個股，在今日頁下拉重新整理後再進個股頁。21:30 那輪抓到的上市法人、融資融券、當沖、外資持股都是 12/10；資料庫裡的估值最新仍是 12/9。

| 位置 | 畫面 | 結果 |
|:--|:--|:--|
| 技術分頁：開高低收卡標題 | 「今日交易」，不標日期 | ✓ |
| 籌碼：法人買賣超、外資持股、融資融券、當沖交易 | 不標日期 | ✓ |
| 籌碼：股權分散 | 「12/4 資料・每週」 | ✓ |
| 籌碼：董監持股；董監分頁 | 「11/20 公布・每月」 | ✓ |
| 基本面：估值那一排 | 「12/9 資料」 | ✓ |
| 基本面：獲利能力卡 | 「115 Q3」 | ✓ |

- 早上順帶看到的「持股歷史每個月兩列」：董監資料修正（`2026-12-10-insider-holding-monthly-plan.md`）之後是一個月一列。
