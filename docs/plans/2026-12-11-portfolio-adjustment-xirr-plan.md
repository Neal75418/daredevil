# 投資組合：股數調整、XIRR、編輯鎖定 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 能補記分割／減資（`ADJUST` 交易），年化改用 XIRR 加投入天數門檻，編輯交易時鎖住股票與類型。

**Architecture:** `ADJUST` 存在既有的交易表（`quantity`＝調整後股數、`price`＝退還股款總額），不改 schema。四個走交易紀錄的地方共用一個 data 層的排序函式。股數分配是 core 的純函式。XIRR 與投入天數放在 domain 的獨立檔，`_PeriodReturnCalculator` 呼叫它們。

**Tech Stack:** Flutter／Dart 3、Drift（日期存 ISO 文字）、Riverpod 3、mocktail、easy_localization。

**Spec:** `docs/plans/2026-12-11-portfolio-adjustment-xirr-design.md`（下稱「設計」）。設計是權威；本計畫跟設計衝突時照設計，並在帳本記 `Ruling:`。

## Global Constraints

- 不改資料表結構、不 bump schema；bundle ID `com.neo.afterclose`、DB 檔名 `afterclose.sqlite` 不動。
- `flutter analyze` 0 個問題（info 也算）。
- 每條新測試、每個新條件至少看過一次紅燈：先寫測試看它紅，或拔掉那個條件看它紅。突變在 rsync 複本做（排除 `.env`、`.env.local`，保留 `.env.example`），還原不用 `git checkout`。
- implementer 不 commit。每個 Task 做完、審完停下，等 user 說「提交」才 commit。不建 worktree，直接在 main。
- Commit：Conventional Commits，型別英文、描述繁體中文；feat／fix／refactor／perf 要有內文；不加 Co-Authored-By 或 Generated with。流程：`git add -- <明列路徑>` → `git -c gc.autoDetach=false commit -q -F <訊息檔>` → `git fsck --no-dangling --connectivity-only`。
- 公開 repo：文件、測試不寫能反推 user 持股的內容。測試用 `2330`、`A`、`B` 這類代號。
- 不開 app 的資料庫（`~/Library/Containers/com.neo.afterclose/...`）。實機核對在最後，先問 user。
- i18n：zh-TW、en 兩個檔都加，key 一致。en 文案不能觸發 `no_investment_advice_copy_test` 的禁用字。
- 測試的「現在」用 `DeviceTime.now()`；Drift 日期比對兩邊都先 `DateContext.normalize`。
- 送審前跑全套：`flutter test`、`TZ=UTC flutter test`、`scripts/test_time_shift.sh 90`。
- 錯誤訊息的 key、文案照設計：
  - `portfolio.adjustWithoutHolding`：「股數調整那天之前沒有持股」
  - `portfolio.adjustDuplicateDay`：「這檔這天已經有股數調整」
  - `portfolio.adjustSharesInvalid`：「調整後股數必須是正整數」
  - `portfolio.adjustRefundInvalid`：「退還股款必須大於或等於 0」
- `PortfolioParams.adjustEffectiveSearchCloses = 10`；`PortfolioParams.investedDaysTolerance = 1e-9`（理由：有手續費時「∫ ÷ 最大值」可能算成 364.99999999999994，剛好滿一年的人會被判成未滿）；`portfolio.yearlyHint`＝「投入的資金累積滿一年才換算成年化報酬」。

## Review Focus

1. **編輯一筆調整，把日期改到第一筆買進之前**：要被 `adjustWithoutHolding` 擋下、整筆 rollback，不能只擋新增。測試放在 Task 3。
2. **同一天有帶時刻的買進（表單預設「現在」）和午夜的調整**：調整要排在買進前面。測試放在 Task 1。
3. **零股批次（買過 10.1 股）遇到調整**：分配後加總剛好是 after、每批都是整數。測試放在 Task 1。
4. **刪掉一筆調整後按「復原」**：要用原本的股數與退款重建。測試放在 Task 6。
5. **編輯既有的調整、只改日期就送出**：股數欄預填不能是「4000.0」（只能填數字的欄位一編輯就變成 400005，整數解析也會失敗），送出時股數與退款要跟原本相同。測試放在 Task 6。

---

## 檔案

| 檔案 | 動作 | 職責 |
|:--|:--|:--|
| `lib/core/constants/transaction_types.dart` | 改 | 加 `adjust = 'ADJUST'` |
| `lib/core/constants/portfolio_params.dart` | 改 | 加 `adjustEffectiveSearchCloses`；`minAnnualizeDays` 註解改成投入天數 |
| `lib/core/utils/share_allocation.dart` | 新 | 整數分股（最大餘數法） |
| `lib/data/repositories/portfolio_transaction_order.dart` | 新 | 交易排序、某天之前的持股數 |
| `lib/data/database/tables/portfolio_tables.dart`（＋`.drift.dart`） | 改 | 類型註解加 `ADJUST`，重跑 build_runner |
| `lib/data/database/dao/portfolio_dao.dart` | 改 | 加 `getTransactionById` |
| `lib/data/repositories/portfolio_repository.dart` | 改 | 新增調整、FIFO 處理調整、拿掉賣出前置檢查、修改與刪除讀原交易 |
| `lib/domain/services/portfolio_xirr.dart` | 新 | 現金流、XIRR、投入天數 |
| `lib/domain/services/portfolio_analytics_service.dart` | 改 | 總報酬加退款、期間報酬處理調整、年化改 XIRR |
| `lib/domain/services/close_summary/holding_checks.dart` | 改 | `holdingEntryDate` 用共用排序、處理調整 |
| `lib/presentation/providers/portfolio_provider.dart` | 改 | `TransactionType.adjust`、`addAdjust`、交易列表排序 |
| `lib/presentation/screens/portfolio/widgets/add_transaction_sheet.dart` | 改 | 編輯鎖定、股數調整模式、窮舉的 switch |
| `lib/presentation/screens/portfolio/position_detail_screen.dart` | 改 | 入口按鈕、調整列、復原 |
| `assets/translations/zh-TW.json`、`en.json` | 改 | 新 key、`yearlyHint` |
| `docs/plans/2026-11-24-portfolio-period-returns.md` | 改 | 「順帶發現」兩條補更正附註 |

---

### Task 1：共用的基礎（類型常數、排序、整數分股）＋文件

**Files:**
- Modify: `lib/core/constants/transaction_types.dart`
- Create: `lib/core/utils/share_allocation.dart`、`test/core/utils/share_allocation_test.dart`
- Create: `lib/data/repositories/portfolio_transaction_order.dart`、`test/data/repositories/portfolio_transaction_order_test.dart`
- Modify: `lib/data/database/tables/portfolio_tables.dart`、`lib/data/database/tables/portfolio_tables.drift.dart`（build_runner 產生）
- Modify: `docs/plans/2026-11-24-portfolio-period-returns.md`

**Interfaces:**
- Produces:
  - `TransactionTypes.adjust`（`'ADJUST'`）
  - `List<int> allocateShares(List<double> weights, int total)`：回傳每個權重分到的整數股數，加總等於 `total`。先取 floor(w × total ÷ Σw)，剩下的依餘數由大到小每份補 1，餘數相同時索引小的優先。所有權重都是整數時，floor 與餘數用整數算（`(w × total) ~/ Σw`、`(w × total) % Σw`）；有任一個非整數時用浮點的小數部分。前置條件：`total >= 0`、`Σw > 0`（用 `assert`）。
  - `int comparePortfolioTransactions(PortfolioTransactionEntry a, PortfolioTransactionEntry b)`：依序比較 `DateContext.normalize(date)` → `ADJUST` 排最前 → 原始 `date` → `createdAt` → `id`。
  - `List<PortfolioTransactionEntry> sortPortfolioTransactions(Iterable<PortfolioTransactionEntry> transactions)`：回傳新的、已排序的 list。
  - `double sharesHeldBefore(Iterable<PortfolioTransactionEntry> transactions, DateTime day, {int? excludeId})`：照排序走 `normalize(date) < normalize(day)` 的交易（排除 `excludeId`）。買進與股票股利加，賣出減，`ADJUST` 把持股設成 `quantity`，現金股利略過。

- [ ] **Step 1：寫 `share_allocation_test.dart`**

```dart
test('同餘數時較早的優先，用整數算（浮點會算成 [1, 27, 72]）', () {
  expect(allocateShares([1, 19, 50], 100), [2, 27, 71]);
});
test('平均分不完時前面的多 1', () {
  expect(allocateShares([3, 3, 3], 10), [4, 3, 3]);
});
test('24 批各 5 股縮成 12 股：前 12 批各 1、後 12 批 0', () {
  expect(allocateShares(List.filled(24, 5), 12),
      [...List.filled(12, 1), ...List.filled(12, 0)]);
});
test('零股權重：加總等於 total', () {
  expect(allocateShares([10.1, 10.2], 41), [20, 21]);
});
test('兩份（買進的部分、股票股利的部分）', () {
  expect(allocateShares([1000, 100], 550), [500, 50]);
});
```

- [ ] **Step 2：寫 `portfolio_transaction_order_test.dart`**（用 `test/helpers/portfolio_data_builders.dart` 的 `createTestPortfolioTransaction`，明給 `id`、`date`、`createdAt`）

```dart
test('同一天的 ADJUST 排在買進、賣出之前，不論 createdAt', () {
  // id1 BUY 11/2 00:00 createdAt t1；id2 SELL 11/2 00:00 t2；id3 ADJUST 11/2 00:00 t3（t1<t2<t3）
  expect(sortPortfolioTransactions(txs).map((t) => t.id), [3, 1, 2]);
});
test('同一天、調整的時刻（18:00）比買進（09:00）晚：仍排在前（先比日曆日，不是時刻）', () { ... [調整, 買進] });
test('沒有 ADJUST 時跟「日期 → createdAt」相同', () {
  // BUY 11/3、SELL 11/2 14:00、BUY 11/2 09:00 → [11/2 09:00, 11/2 14:00, 11/3]
});
test('日期與 createdAt 都相同時依 id', () {
  // 兩筆 BUY，日期與 createdAt 相同，id 5 與 3 → [3, 5]
});
group('sharesHeldBefore', () {
  // id1 BUY 1000 10/1；id2 ADJUST 4000 11/2；id3 SELL 1000 11/10；id4 BUY 50 11/16
  test('調整那天之前', () => expect(sharesHeldBefore(txs, DateTime(2026, 11, 2)), 1000));
  test('調整之後', () => expect(sharesHeldBefore(txs, DateTime(2026, 11, 10)), 4000));
  test('不含同一天的交易，日期帶時刻也一樣', () =>
      expect(sharesHeldBefore(txs, DateTime(2026, 11, 10, 15)), 4000));
  test('賣出之後', () => expect(sharesHeldBefore(txs, DateTime(2026, 11, 16)), 3000));
  test('排除正在編輯的那一筆調整', () =>
      expect(sharesHeldBefore(txs, DateTime(2026, 11, 16), excludeId: 2), 0));
});
```

- [ ] **Step 3：跑測試，確認紅**

Run: `flutter test test/core/utils/share_allocation_test.dart test/data/repositories/portfolio_transaction_order_test.dart`
Expected: 編譯失敗（函式不存在）。

- [ ] **Step 4：實作**：`TransactionTypes.adjust`、`allocateShares`、`portfolio_transaction_order.dart` 三個函式（data 層，參數是 data 層型別，不能放 core，見設計「交易順序」）。`portfolio_tables.dart` 兩處類型註解（類別 doc 與 `txType` 欄）加上 `ADJUST`，並註明 `ADJUST` 的 `quantity`＝調整後股數、`price`＝退還股款總額。跑 `dart run build_runner build --delete-conflicting-outputs`。

- [ ] **Step 5：跑測試，確認綠；`flutter analyze` 0。** 拔掉比較函式的「ADJUST 排最前」那一層、`allocateShares` 的整數路徑（改成一律浮點），各看一次紅。

- [ ] **Step 6：11/24 文件的更正附註**：`docs/plans/2026-11-24-portfolio-period-returns.md`「順帶發現」最後一條（賣出只檢查目前持股）後面加一行附註：「（2026-12-11 更正：正常的新增、修改、刪除都會照日期重走 FIFO，賣出日早於買進會被擋下；只有編輯交易時換股票會留下這種賣出，修法見 `docs/plans/2026-12-11-portfolio-adjustment-xirr-design.md`。）」不改原文。

- [ ] **Step 7：停下等「提交」。** 提交分兩筆：
  - `docs: 投資組合補記分割減資、年化改 XIRR 的設計與實作計畫`：設計文件、本計畫、11/24 文件的附註。
  - `feat: 新增股數調整的交易類型、共用交易排序與整數分股`（內文說明三者給後面哪幾個地方用、還沒有行為改變）。

---

### Task 2：編輯交易鎖住股票與類型，修改與刪除重算原交易的股票

**Files:**
- Modify: `lib/data/database/dao/portfolio_dao.dart`
- Modify: `lib/data/repositories/portfolio_repository.dart`（`updateTransaction`、`deleteTransaction`、`_wrapTransaction`）
- Modify: `lib/presentation/screens/portfolio/widgets/add_transaction_sheet.dart`（只動編輯鎖定）
- Modify: `test/data/repositories/portfolio_repository_test.dart`（`deleteTransaction` 群組那條、I5 那條）
- Create: `test/data/repositories/portfolio_repository_adjust_test.dart`（真的 in-memory DB：`AppDatabase.forTesting()`，`setUp` 插入 `stock_master` 的 `2330`、`2317`）
- Create: `test/presentation/screens/portfolio/widgets/add_transaction_sheet_test.dart`

**Interfaces:**
- Produces: `Future<PortfolioTransactionEntry?> getTransactionById(int id)`（`PortfolioDaoMixin`）。`updateTransaction`、`deleteTransaction` 的簽章不變；呼叫端傳的 `symbol` 跟原交易不同、或交易不存在時拋 `ArgumentError`。

- [ ] **Step 1：寫 repository 測試（in-memory）**

```dart
group('編輯與刪除', () {
  test('改交易時傳別的股票：ArgumentError，資料不變', () async {
    // 2330 BUY 100 12/1、SELL 50 12/5；用 symbol '2317' 改那筆賣出、日期 11/20
    await expectLater(() => repo.updateTransaction(txId: sellId, symbol: '2317', ...),
        throwsA(isA<ArgumentError>()));
    // 那筆賣出的日期仍是 12/5；2330 持股 50
  });
  test('改成早於買進的日期：重算原股票，被 FIFO 擋下並 rollback', () async {
    // 同上資料，用 symbol '2330' 把賣出改到 11/20 → sellExceedsHolding；日期仍是 12/5
  });
  test('刪除時傳別的股票：ArgumentError', ...);
  test('交易不存在：修改與刪除都拋 ArgumentError（不是 DatabaseException）', ...);
});
```

- [ ] **Step 2：改 mock 測試**：`portfolio_repository_test.dart` 的 `deleteTransaction` 群組那條（`deleteTransaction(1, '2330')`）與 I5 那條（`deleteTransaction(99, '2330')`），各補 `when(() => mockDb.getTransactionById(<id>))` 回傳 `symbol: '2330'` 的交易。I5 仍期待 `portfolio.sellExceedsHolding`。

- [ ] **Step 3：寫表單的 widget 測試**（`add_transaction_sheet_test.dart`；照 `test/CLAUDE.md` 的 widget 慣例；`stockRepositoryProvider` 用 mocktail mock，`getStock` 回 null；`portfolioProvider` 用假的 notifier 記錄呼叫）

```dart
testWidgets('編輯模式：股票不能清除、類型不能切換', (tester) async {
  // existingTx：2330 BUY
  expect(find.byIcon(Icons.close), findsOneWidget); // 只剩標題列的關閉鈕
  final seg = tester.widget<SegmentedButton<TransactionType>>(find.byType(SegmentedButton<TransactionType>));
  expect(seg.onSelectionChanged, isNull);
});
testWidgets('新增模式：股票可以清除、類型可以切換', ...); // 對照組，兩個 close 圖示、onSelectionChanged 不是 null
```

- [ ] **Step 4：跑，確認紅**（`flutter test test/data/repositories/ test/presentation/screens/portfolio/widgets/add_transaction_sheet_test.dart`）。Expected：ArgumentError 的測試失敗（現在不拋），編輯模式的 widget 測試失敗。

- [ ] **Step 5：實作**
  - DAO：`getTransactionById`（`getSingleOrNull`）。
  - `updateTransaction`、`deleteTransaction`：transaction 內先 `getTransactionById`；`null` 或 `symbol` 不同 → `throw ArgumentError(...)`；重算用 `original.symbol`。
  - `_wrapTransaction`：在 `on ValidationException { rethrow; }` 旁加 `on ArgumentError { rethrow; }`，doc 註解一起改。
  - 表單：`widget.isEditing` 時，已選股票那塊不顯示清除按鈕，`SegmentedButton` 的 `onSelectionChanged` 傳 `null`。

- [ ] **Step 6：跑全部 portfolio 相關測試，確認綠；`flutter analyze` 0。** 拔掉 symbol 比對、拔掉 `on ArgumentError`，各看一次紅。

- [ ] **Step 7：停下等「提交」。** `fix: 編輯交易時鎖住股票與類型，修改與刪除改用原交易的股票重算`（內文：原本換股票會在原股票留下早於買進的賣出、之後那檔新增都被擋；改類型不會存）。

---

### Task 3：Repository 支援股數調整

**Files:**
- Modify: `lib/data/repositories/portfolio_repository.dart`
- Modify: `assets/translations/zh-TW.json`、`en.json`（Global Constraints 那 4 個錯誤 key）
- Modify: `test/core/l10n/app_strings_keys_test.dart`（加一條守門）
- Modify: `test/data/repositories/portfolio_repository_test.dart`（`addSellTransaction` 的兩條前置檢查測試、第 691 行起的註解）
- Modify: `test/data/repositories/portfolio_repository_adjust_test.dart`
- Modify: `docs/plans/2026-11-24-portfolio-period-returns.md`（「FIFO 的浮點誤差」那條補附註）

**Interfaces:**
- Consumes: Task 1 的 `TransactionTypes.adjust`、`allocateShares`、`sortPortfolioTransactions`。
- Produces: `Future<void> addAdjustTransaction({required String symbol, required DateTime date, required int sharesAfter, required double refund, String? note})`。寫入 `txType: ADJUST`、`date: DateContext.normalize(date)`、`quantity: sharesAfter`、`price: refund`、`fee: 0`、`tax: 0`。

- [ ] **Step 1：寫 in-memory 測試**（同一個 adjust 測試檔；買進、賣出都明給 `fee: 0`、`tax: 0`）

```dart
group('股數調整：持股重算', () {
  test('1 拆 4：股數 ×4、均價 ÷4、已實現不變', () async {
    // BUY 1000 @100 10/1；ADJUST 11/2 → 4000、退 0
    // position: quantity 4000、avgCost 25、realizedPnl 0
  });
  test('減資退款：均價＝(總成本 − 退款) ÷ 新股數', () async {
    // BUY 1000 @50；ADJUST → 900、退 1000 → avgCost closeTo(49000 / 900, 1e-9)、realized 0
  });
  test('退款大於總成本：成本歸 0，多的記已實現', () async {
    // BUY 1000 @1；ADJUST → 500、退 1500 → avgCost 0、realized 500
  });
  test('只剩股票股利的股數時，退款全部記已實現', () async {
    // BUY 1000 @10 10/1；DIVIDEND_STOCK 100 10/5；SELL 1000 @10 10/6；ADJUST 11/2 → 50、退 200
    // quantity 50、avgCost 0、realized 200
  });
  test('同餘數時較早的批次多分：[1,19,50] → [2,27,71]', () async {
    // BUY 1@100、19@200、50@300（日期各不同）；ADJUST → 100；SELL 2 @100
    // realized closeTo(100, 1e-9)（第一批每股成本 100/2=50）；quantity 98
  });
  test('中間連續分到 0 股的批次，成本併進往後第一個有股數的批次', () async {
    // BUY 5@10、1@20、1@30、5@40；ADJUST → 2（分成 [1,0,0,1]）
    // avgCost×quantity closeTo(300, 1e-9)；SELL 1 @100 → realized closeTo(50, 1e-9)
  });
  test('含最後一批分到 0 股：成本併進往前最近的批次，總成本不變', () async {
    // 24 次 BUY 5 股 @ (100+i)；ADJUST → 12 → quantity 12、avgCost×12 closeTo(13380, 1e-6)
  });
  test('賣光後持股剛好是 0', () async {
    // BUY 3000；ADJUST → 190；SELL 190 → quantity == 0（不是 closeTo）。浮點等比例算法是 3000 × (190 / 3000) ＝ 190.00000000000003，會留殘量
  });
  test('同一天的調整排在買進之前，不論建立順序', () async {
    // BUY 1000 10/1；先新增 BUY 100 11/2，再新增 ADJUST 11/2 → 2000 → quantity 2100
  });
  test('修改較早的買進股數：after 不變、均價跟著變', () async {
    // BUY 1000 @100；ADJUST → 500；把那筆買進改成 2000 股 → quantity 500、avgCost 400
  });
  test('調整後的賣出照新股數檢查', () async {
    // BUY 1000；ADJUST → 500；SELL 600 → sellExceedsHolding；SELL 500 → 成功
  });
  test('買 → 賣 → 調整，刪掉賣出再復原能成功（前置檢查已拿掉）', () async {
    // BUY 10000 10/1；SELL 5000 10/10；ADJUST 11/2 → 2000；刪 SELL；再 addSell 同一筆 → 成功、quantity 2000
  });
  test('零股：買 10.1、10.2，賣 20.3 現在能賣', () async { ... quantity closeTo(0, 1e-9) });
});
group('股數調整：擋下的情況', () {
  test('那天之前沒有持股', ...);                            // adjustWithoutHolding，沒有留下列
  test('刪掉調整之前唯一的買進', ...);                       // adjustWithoutHolding
  test('新增日期在調整之前、把當時持股賣光的賣出', ...);         // adjustWithoutHolding
  test('把調整改到第一筆買進之前（修改路徑）', ...);             // adjustWithoutHolding，日期不變
  test('刪掉調整、後面有照新股數的賣出', ...);                 // BUY 1000；ADJUST → 4000；SELL 3000；刪 ADJUST → sellExceedsHolding
  test('同一天第二筆調整：新增被擋', ...);                     // adjustDuplicateDay
  test('把另一筆調整改到同一天：被擋', ...);                    // adjustDuplicateDay
  test('改這筆調整自己的股數（同一天只有它）：不被擋', ...);
  test('調整後股數 0、2.5（修改路徑）都被擋', ...);             // adjustSharesInvalid
  test('退款 -1、NaN、infinity，新增與修改都被擋', ...);         // adjustRefundInvalid
  test('寫入的日期是當天午夜', ...);                           // addAdjust 傳 11/2 14:30 → 讀回 normalize 後相等、時分秒為 0
});
```

- [ ] **Step 2：改 mock 測試**：`addSellTransaction` 的兩條前置檢查測試，改成 stub `insertTransaction` 回 1、`getTransactionsForSymbol('2330')` 回 `[BUY 500, SELL 1000]`（第二條只有 `[SELL 1000]`），期待 `sellExceedsHolding`，並 `verifyNever` `updatePortfolioPosition`／`upsertPortfolioPosition`。第 691 行起「addSellTransaction 會在寫入前驗證」的註解改成：賣出、修改、刪除都由 FIFO 守衛擋。

- [ ] **Step 3：加 i18n 守門**：`app_strings_keys_test.dart` 加一條「lib/ 裡每個 `ValidationException('<key>')` 的字面 key 都存在於 zh-TW 與 en」（掃 `lib/**/*.dart`，regex 抓 `ValidationException\(\s*'([^']+)'`）。先跑一次：既有的 key 若有缺，記進帳本並回報，不在這個 Task 補。

- [ ] **Step 4：跑，確認紅。** Expected：調整相關測試編譯失敗（`addAdjustTransaction` 不存在），守門測試報 4 個新 key 缺。

- [ ] **Step 5：實作 `portfolio_repository.dart`**
  - `addAdjustTransaction`：先驗值（`sharesAfter < 1` → `adjustSharesInvalid`；`refund < 0` 或非有限數 → `adjustRefundInvalid`），寫入後 `_recalculatePosition`。
  - `updateTransaction`：原交易是 `ADJUST` 時，同樣驗 `quantity`（必須是 ≥ 1 的整數值）與 `price`，日期正規化成午夜。其他類型照舊。
  - `addSellTransaction`：拿掉前置檢查（讀 position 比數量那段）。
  - `_recalculatePosition`：`transactions` 先 `sortPortfolioTransactions`；switch 的 case 改用 `TransactionTypes` 常數；`_FifoLot` 改存每批總成本（或保留每股成本，只要能做下面的事）。走到 `ADJUST`：
    1. 同一個日曆日已走過一筆 `ADJUST` → `adjustDuplicateDay`。
    2. before＝所有批次股數合計；`before <= 1e-9` → `adjustWithoutHolding`。
    3. 退款：全部總成本 > 0 時各批依成本比例扣，退款大於總成本時各批歸 0、多的加進已實現；總成本是 0 時退款全加進已實現。
    4. `allocateShares(各批股數, after)`；分到 0 股的批次移除，成本併進往後第一個有股數的批次，後面沒有就併進往前最近的一個。
  - 加 4 個 i18n key（zh-TW、en，文案見 Global Constraints；en 見下）：
    - `adjustWithoutHolding`: "No shares were held before the adjustment date"
    - `adjustDuplicateDay`: "This stock already has a share adjustment on this day"
    - `adjustSharesInvalid`: "Shares after adjustment must be a positive whole number"
    - `adjustRefundInvalid`: "Capital returned must be zero or more"

- [ ] **Step 6：跑，確認綠；`flutter analyze` 0。** 突變各看一次紅：拿掉重複日檢查、`<= 1e-9` 改 `< 0`、成本併進改成「往前」、退款超額不記已實現、排序改回只依日期。

- [ ] **Step 7：11/24 文件「FIFO 的浮點誤差」那條補附註**：「（2026-12-11：賣出的前置檢查已拿掉，改由 FIFO 判斷，這個例子現在能賣；`PortfolioState` 的 `quantity > 0` 沒有容差仍是原狀。）」

- [ ] **Step 8：停下等「提交」。** `feat: 投資組合能補記分割與減資（股數調整交易）`（內文：存法、FIFO 的整數分配與退款處理、拿掉賣出前置檢查的理由、四種錯誤）。

---

### Task 4：總報酬、期間報酬、收盤摘要處理股數調整

**Files:**
- Modify: `lib/core/constants/portfolio_params.dart`（`adjustEffectiveSearchCloses = 10`）
- Modify: `lib/domain/services/portfolio_analytics_service.dart`
- Modify: `lib/domain/services/close_summary/holding_checks.dart`
- Test: `test/domain/services/portfolio_analytics_service_test.dart`、`test/domain/services/close_summary/holding_checks_test.dart`

**Interfaces:**
- Consumes: `TransactionTypes.adjust`、`sortPortfolioTransactions`、`comparePortfolioTransactions`、`allocateShares`。

期間報酬測試共同設定：`asOf` 依各測試；`B` 只給收盤（每個平日 1000，沒有交易），讓 `_tradingDays` 含 A 停止買賣的那幾天；A 的買進都在 10/1；`ADJUST` 的 `quantity`／`price` 寫在括號裡。日期都是 2026 年。

- [ ] **Step 1：寫測試**

```dart
test('總報酬加上退還股款', () {
  // BUY A 1000 @50 fee 0；ADJUST A → 900、退 1000；position 900 @ 49000/900；現價 49000/900
  expect(result.totalReturn, closeTo(0, 1e-9)); // 沒加退款是 -2%
});
group('期間報酬遇到股數調整', () {
  test('調整之後才開始的窗口，期初用調整後股數（設定，不是加上去）', () {
    // A：ADJUST 11/2 → 4000；A 收盤 11/2–11/20 是 25、11/23 是 30
    // B：BUY 100 @1000，收盤一律 1000；asOf 11/23
    expect(r.weekly, closeTo(10, 1e-9)); // 加上去的寫法是 11.11
  });
  test('補記偏晚（1 拆 4 在 11/9 恢復，補記 11/19）：週報酬「—」、日報酬照算', () {
    // A 收盤 11/2–11/6 是 100、11/9 起 25（中間沒停牌）；ADJUST 11/19 → 4000；asOf 11/23
    expect(r.weekly, isNull);
    expect(r.daily, closeTo(0, 1e-9));
  });
  test('補記在停止買賣期間（填減資基準日）：小額減資的窗口是「—」', () {
    // A 收盤 11/2–11/9 是 50，11/10–11/13 沒有，11/16 是 54.44；ADJUST 11/11 → 900、退 1000；asOf 11/16
    expect(r.daily, isNull); // 沒有這條規則是 +8.88%
  });
  test('恢復買賣日是補記日起第 10 個收盤：找得到', () {
    // ADJUST 11/2；A 收盤 11/2–11/12（9 個）50，11/13、11/16 沒有，11/17 是 54.44；asOf 11/17
    expect(r.daily, isNull);
  });
  test('恢復買賣日是第 11 個收盤：找不到，照算（已知限制）', () {
    // ADJUST 11/2；A 收盤 11/2–11/13（10 個）50，11/16 沒有，11/17 是 54.44；asOf 11/17
    expect(r.daily, closeTo((54.44 - 50) / 50 * 100, 1e-9));
  });
  test('補記之後前 10 個收盤以外才缺一天：不擋', () {
    // 同上但 11/17 也是 50
    expect(r.daily, closeTo(0, 1e-9)); // 往後找不設上限的寫法是 null
  });
  test('冷門股在補記與真正停止買賣之間有一天沒成交：取最後一個停止買賣點', () {
    // ADJUST 11/2；A 收盤 11/2、11/3、11/5、11/6、11/9、11/10 是 50（11/4 沒成交），
    // 11/11、11/12 沒有，11/13 是 54.44；asOf 11/13
    expect(r.daily, isNull); // 取第一個的寫法是 +8.88%
  });
  group('補記日期早於讀到的日線（第一天 11/2）', () {
    // A 收盤 11/2–11/6 是 50，11/9、11/10 沒有，11/11（讀到的第 6 個）是 54.44；asOf 11/11
    // 補記 10/26（休市，到 11/2 有 4 個交易日）→ 加起來第 10 個，r.daily 是 null
    // 補記 10/23（5 個交易日）→ 第 11 個，r.daily 是 +8.88%（已知限制）
    // 補記 2025/3/3、A 11/5 沒成交 → r.weekly 照算
  });
  test('讀到的日線裡沒有收盤的日子不扣額度', ...);
  test('調整後已賣光的股票，賣光後有一天沒成交不擋', ...);
  test('期初沒有持股、窗口內買進後又調整：「—」', ...);
  test('期初還沒有收盤的股票（新上市）期初前有調整：「—」', () {
    // B 收盤 11/2–11/20；A 收盤只有 11/18–11/20（10）；A BUY 1000 @10 11/4、ADJUST 11/5 → 500；asOf 11/20
    // A 只有這一筆買進，不套共同設定的 10/1 買進：有早於讀到的第一天的交易時，既有檢查會先回 null，這條就釘不住迴圈的 adjust case
    expect(r.weekly, isNull);
  });
});
```

`holding_checks_test.dart`：

```dart
test('1 拆 4 後賣掉一半，仍在持有（進場日不變）', () {
  // BUY 1000 10/1；ADJUST 11/2 → 4000；SELL 2000 11/10
  expect(holdingEntryDate(txs), DateTime(2026, 10, 1)); // 沒處理調整會是 null
});
test('調整後賣光再買，進場日換成新的買進', () {
  // 再加 SELL 2000 11/12、BUY 100 11/16 → DateTime(2026, 11, 16)
});
```

- [ ] **Step 2：跑，確認紅。** Expected：總報酬拿到 -2；第 1 條拿到 0（現在的 `_holdings` 不認 `ADJUST`）；第 2 條的週報酬、第 3、4、7、8、9 條該是 null 的拿到數字；`holdingEntryDate` 兩條回 null。第 2 條的日報酬、第 5、6 條在實作前就是綠的，要靠 Step 4「拿掉上限」的突變看紅。

- [ ] **Step 3：實作**
  - `calculatePerformance`：迴圈多累計 `ADJUST` 的 `price`，加進總報酬分子（式子見設計「總報酬」），註解一起改。
  - `_PeriodReturnCalculator`：建構時把 `transactions` 依 `sortPortfolioTransactions` 排好存起來（欄位仍叫 `transactions`）。
  - `_holdings`：`ADJUST` → `held[symbol] = tx.quantity`。
  - 在建構式算好每筆 `ADJUST`（日期 ≤ 資料日）的 [補記日期, 生效日]。生效日：這檔收盤裡日期 ≥ 補記日期的前 `PortfolioParams.adjustEffectiveSearchCloses` 個；每個用 `lastKeyBefore` 找前一個收盤（沒有就不是候選），`_suspendedBetween(前一個, 這個)` 為真就是候選；取最後一個候選，沒有就是補記日期。這檔沒有收盤列時生效日就是補記日期。
  - 補記日期早於讀到的第一天時，先從 N 扣掉補記日期（含）到讀到的第一天（不含）之間的交易日數，最低 0。
  - `_windowReturn` 算出期初持股後：期初持有的股票有一筆 `生效日.isAfter(start)` → 回 null（生效日不早於補記日期，所以窗口內補記的也含在內）。期初沒有持有、窗口內才買進又調整的，由現金流迴圈擋。
  - `_windowReturn` 的現金流迴圈加 `case TransactionTypes.adjust: return null;`（迴圈只會走到窗口內、或期初還沒有收盤的股票的交易，兩種都是「含調整的窗口」）。
  - 類別 doc 的「算不出來」清單補上股數調整。
  - `holdingEntryDate`：改用 `sortPortfolioTransactions`；另外累計含股票股利的 `total`；`ADJUST` 且 `total > 0` 時 `[held, total - held] = allocateShares([held, total - held], after)`、`total = after`，`held <= 0` 時 `entry = null`；賣出時 `total` 也扣、最低 0。註解補上兩份分配是已知近似（設計「收盤摘要的持股列」）。

- [ ] **Step 4：跑，確認綠（含既有的 analytics、close summary 全部測試）；`flutter analyze` 0。** 突變：`_holdings` 改回加上去、生效日取第一個、拿掉上限、迴圈的 `adjust` case 拿掉、退款不加進分子，各看一次紅。

- [ ] **Step 5：停下等「提交」。** `feat: 總報酬、期間報酬與收盤摘要納入股數調整`。

---

### Task 5：年化改用 XIRR，門檻改成投入天數

**Files:**
- Create: `lib/domain/services/portfolio_xirr.dart`、`test/domain/services/portfolio_xirr_test.dart`
- Modify: `lib/domain/services/portfolio_analytics_service.dart`（`calculate`、`_annualized`、`PeriodReturns.yearly` 註解）
- Modify: `lib/core/constants/portfolio_params.dart`（`minAnnualizeDays` 註解、加 `investedDaysTolerance`）
- Modify: `assets/translations/zh-TW.json`、`en.json`（`yearlyHint`；en："Annualized once invested capital adds up to a full year"）
- Modify: `test/domain/services/portfolio_analytics_service_test.dart`

**Interfaces:**
- Consumes: `sortPortfolioTransactions`、`TransactionTypes`。
- Produces（`portfolio_xirr.dart`）：
  - `class DatedCashFlow { const DatedCashFlow(this.date, this.amount); final DateTime date; final double amount; }`
  - `List<DatedCashFlow> xirrCashFlows({required List<PortfolioTransactionEntry> transactions, required double marketValue, required DateTime end})`：買進 −(股數×價格＋手續費)、賣出 +(股數×價格−手續費−稅)、現金股利 +金額、`ADJUST` 退款 >0 時 +退款、資料日 +`marketValue`；日期晚於 `end` 的當成 `end`。
  - `double? solveXirr(List<DatedCashFlow> flows, DateTime end)`：回小數（0.1＝10%）。式子、搜尋與停止條件照設計「解法」：沒有正現金流回 −1；F(0)＝0 回 0；照設計的方向找不到變號回 null。日期晚於 `end` 的現金流，指數的天數當成 0（跟 `xirrCashFlows` 一樣夾到資料日，兩邊都夾，呼叫端怎麼組都不會錯）。
  - `double investedDays(List<PortfolioTransactionEntry> transactions, DateTime end)`：照設計「門檻」：∫ 在場成本 ÷ 每個日曆日收盤後在場成本的最大值；晚於 `end` 的交易全部算在 `end` 那天。最大值是 0 時回 0。

測試日期：`d(n) = DateTime(2025, 1, 1 + n)`；手續費、稅都是 0。

- [ ] **Step 1：寫 `portfolio_xirr_test.dart`**

```dart
group('solveXirr', () {
  final end = DateTime(2026, 11, 23);
  test('只買一次：跟現在的公式相同', () => expect(
      solveXirr([DatedCashFlow(DateTime(2024, 11, 23), -100000), DatedCashFlow(end, 121000)], end),
      closeTo(0.1, 1e-10)));
  test('分批：兩年前 1 萬、30 天前 100 萬、市值 102 萬', () => expect(solveXirr([
      DatedCashFlow(DateTime(2024, 11, 23), -10000),
      DatedCashFlow(DateTime(2026, 10, 24), -1000000),
      DatedCashFlow(end, 1020000)], end), closeTo(0.10036508653, 1e-9)));
  test('大漲：366 天漲 20 倍', () => expect(solveXirr([
      DatedCashFlow(DateTime(2025, 11, 22), -100000), DatedCashFlow(end, 2000000)], end),
      closeTo(math.pow(20, 365 / 366) - 1, 1e-9)));
  test('F(0) > 0 時只往上找：往上找不到變號回 null（根在 -50%，照設計不往下找）', () => expect(solveXirr([
      DatedCashFlow(DateTime(2025, 11, 23), 100), DatedCashFlow(end, -50)], end), isNull));
  test('沒有正的現金流：-1', () => expect(solveXirr([
      DatedCashFlow(DateTime(2025, 11, 23), -100000), DatedCashFlow(end, 0)], end), -1));
  test('F(0) = 0：0', () => expect(solveXirr([
      DatedCashFlow(DateTime(2025, 11, 23), -100), DatedCashFlow(end, 100)], end), 0));
  test('日期晚於資料日當成資料日', () => expect(solveXirr([
      DatedCashFlow(DateTime(2025, 11, 23), -100000),
      DatedCashFlow(DateTime(2026, 12, 3), 5000),
      DatedCashFlow(end, 100000)], end), closeTo(0.05, 1e-9)));
});
test('xirrCashFlows：各類型的金額與日期', () {
  // BUY 1000 @100 fee 10 d(0)；SELL 100 @120 fee 5 tax 36 d(10)；DIVIDEND_CASH 500 d(20)；
  // ADJUST → 900 退 300 d(30)；DIVIDEND_STOCK 50 d(40)；SELL 10 @100 d(500)；end = d(400)、marketValue 90000
  // 期待（不論順序）：(d0,-100010)、(d10,11959)、(d20,500)、(d30,300)、(d400,1000)、(d400,90000)；股票股利沒有現金流
});
group('investedDays', () {
  test('沒有賣出：等於買進金額加權的天數', ...);       // BUY 100000 d0、BUY 300000 d200；end d400 → 250
  test('例 2：大額短進短出、小額長抱', ...);            // BUY A 1,000,000 與 BUY B 10,000 d0；SELL A 全部 @+5% d30；end d730 → closeTo(37300000 / 1010000, 1e-9)
  test('賣出扣的是平均成本，不是 FIFO 成本', ...);      // BUY 100@100、BUY 100@200 d0；SELL 100 d100；end d400 → 250（FIFO 是 300）
  test('股數調整扣退款', ...);                         // BUY 1000@100 d0；ADJUST → 900 退 10000 d100；end d400 → 370
  test('同一天換股，先記買進或先記賣出結果相同', ...);    // BUY A 1000@100 d0；d100 SELL A 1000@100 與 BUY B 1000@100（兩種 createdAt 順序）；end d400 → 兩種都是 400
  test('長期持有中做過一次大額當沖：不變小', ...);        // BUY A 1000@100 d0；d500 BUY B 10000@100 與 SELL B 10000@100；end d1095 → 1095
  test('晚於資料日、分散在幾天的交易：最大值取全部走完後', ...); // BUY A 1000@100 d0；end d400；BUY B 1000@100 d401、SELL A 1000@100 d402 → 400
});
```

- [ ] **Step 2：改寫與新增 `portfolio_analytics_service_test.dart` 的年化測試**
  - 「持有天數從第一筆交易算起（之後加碼不重算）」改名「分批加碼：每筆錢只算投入後的天數（XIRR）」，資料不變，期待 `closeTo(17.2410784552, 1e-6)`（投入天數 416），註解改寫。
  - 新增「分批投入未滿一年：兩年前 1 萬、30 天前 100 萬 → 年化 null」（投入天數 37）。
  - 新增「門檻先判：只買一次、100 天、市值 0 → null，不是 -100」。
  - 其他年化測試不改，必須照樣綠。

- [ ] **Step 3：跑，確認紅。** Expected：`portfolio_xirr_test` 編譯失敗；改寫的那條拿到 10 而不是 17.24；分批未滿一年那條拿到數字而不是 null。

- [ ] **Step 4：實作**
  - `portfolio_xirr.dart` 三個函式，doc 註解寫清楚式子、單位、晚於資料日的處理。
  - `_PeriodReturnCalculator.calculate({required double marketValue, required bool hasBuyCost})`：`yearly: hasBuyCost ? _annualized(marketValue) : null`。`_annualized`：`investedDays(...) + PortfolioParams.investedDaysTolerance < PortfolioParams.minAnnualizeDays` 回 null，否則 `solveXirr(xirrCashFlows(...))`，null 照回 null，否則 ×100。`calculatePerformance` 傳 `totalMarketValue`。
  - `PeriodReturns.yearly`、`minAnnualizeDays`、類別 doc 的年化說明改成 XIRR＋投入天數門檻＋找不到根是 null。
  - `yearlyHint` 兩個語系。

- [ ] **Step 5：跑，確認綠；`flutter analyze` 0。** 突變：最大值改成取走訪中途的值、賣出改扣 FIFO 成本、晚於資料日的交易照自己的日期取最大值、先判 −100% 再判門檻，各看一次紅。

- [ ] **Step 6：停下等「提交」。** `feat: 年化報酬改用 XIRR，投入的資金累積滿一年才顯示`（內文：為什麼舊門檻擋不住外推、投入天數的定義、定期定額要約 24 個月）。

---

### Task 6：畫面：記錄分割／減資

**Files:**
- Modify: `lib/presentation/providers/portfolio_provider.dart`
- Modify: `lib/presentation/screens/portfolio/widgets/add_transaction_sheet.dart`
- Modify: `lib/presentation/screens/portfolio/position_detail_screen.dart`
- Modify: `assets/translations/zh-TW.json`、`en.json`
- Test: `test/presentation/screens/portfolio/widgets/add_transaction_sheet_test.dart`、`test/presentation/screens/portfolio/position_detail_screen_test.dart`、`test/presentation/providers/portfolio_provider_test.dart`

**Interfaces:**
- Consumes: `addAdjustTransaction`、`sortPortfolioTransactions`、`sharesHeldBefore`、`TransactionTypes.adjust`。
- Produces:
  - `TransactionType.adjust('ADJUST')`，`i18nKey`＝`portfolio.txAdjust`。
  - `PortfolioNotifier.addAdjust({required String symbol, required DateTime date, required int sharesAfter, required double refund, String? note})`。
  - `AddTransactionSheet({..., bool adjustMode = false})`；`existingTx` 是 `ADJUST` 時也進股數調整模式。
  - `PortfolioNotifier.latestCloseDate(String symbol)` → `Future<DateTime?>`：用 `getLatestPrice` 讀這檔最新一列，正規化後的日期；沒有列或那一列沒有收盤時回 null（不放進 `portfolioProvider` 的狀態，理由見設計「畫面」的驗證）。
  - `positionTransactionsProvider` 回傳照 `sortPortfolioTransactions` 排好的 list。

i18n（zh-TW／en）：

| key | zh-TW | en |
|:--|:--|:--|
| `txAdjust` | 股數調整 | Share Adjustment |
| `recordAdjustment` | 記錄分割／減資 | Record split / capital reduction |
| `adjustTitle` | 記錄分割／減資 | Record Split / Capital Reduction |
| `adjustDate` | 生效日（恢復買賣日或新股上市日） | Effective date (trading resumes or new shares list) |
| `adjustDatePlaceholder` | 請選擇日期 | Select a date |
| `adjustDateRequired` | 請選擇生效日 | Select the effective date |
| `adjustDateNoClose` | 這檔到這天還沒有收盤，等恢復買賣、收盤更新後再記 | No closing price up to this date yet. Record it after trading resumes and prices update |
| `adjustSharesAfter` | 調整後股數 | Shares after adjustment |
| `adjustSharesBefore` | 這天交易前持有 {} 股 | Held {} shares before this day's trades |
| `adjustRefund` | 退還股款（選填） | Capital returned (optional) |
| `adjustRowShares` | → {} 股 | → {} sh |
| `adjustRowRefund` | ・退 {} | · refund {} |

- [ ] **Step 1：寫測試**
  - `portfolio_provider_test.dart`：`positionTransactionsProvider` 在 DB 回 `[BUY 11/2（createdAt 早）, ADJUST 11/2（createdAt 晚）]` 時回 `[ADJUST, BUY]`。
  - `add_transaction_sheet_test.dart`（股數調整模式，`positionTransactionsProvider` override 成固定交易；假 notifier 也覆寫 `updateTransaction` 並記錄參數）：
    - 不顯示類型選擇；股票不能清除；日期顯示「請選擇日期」（en：Select a date）。
    - 沒選日期就送出：顯示 `adjustDateRequired`，notifier 的 `addAdjust` 沒被呼叫。
    - 這檔最新收盤的日期早於選的日期（選本月 1 號、假 notifier 的 `latestCloseDate` 回上個月最後一天）：顯示 `adjustDateNoClose`，`addAdjust` 沒被呼叫；等於選的日期、或回 null 時照常送出。編輯既有調整時同樣會擋。
    - 股數欄輸入 `12.5` 只留下 `125`。
    - 選日期（點日期欄 → 對話框點 `1` → OK）、填 4000、退款留空、送出：`addAdjust` 收到 `symbol 2330、date DateTime(now.year, now.month, 1)、sharesAfter 4000、refund 0`，`now` 用 `DeviceTime.now()`。點 1 號是因為對話框開在本月、`lastDate` 是今天，1 號一定選得到；點其他日子會隨執行日期變成不能選。
    - 編輯既有調整（股數 4000、退款 1000），不改任何欄位就送出：`updateTransaction` 收到 `quantity: 4000`、`price: 1000`；股數欄顯示「4000」，不是「4000.0」。
    - 編輯既有調整（交易 `[BUY 1000 2026/10/1 id1, ADJUST 4000 2026/11/2 id2]`，編輯 id2）：對話框開在 2026 年 11 月，點 `16` → OK，提示是「Held 1000 shares…」，不是 4000。
  - `position_detail_screen_test.dart`（`FakePortfolioNotifier` 加 `addAdjust` 並記錄參數）：
    - 有「記錄分割／減資」按鈕，點了開出股數調整模式的表單。
    - 調整列顯示類型標籤、「→ 4000」與退款（`price` 1000 時有退款那段，0 時沒有）。
    - 刪掉調整後按復原：`addAdjust` 收到原本的股數與退款。
    - 列表順序：同一天的調整顯示在買進下方（列表是新到舊，調整發生在當天交易之前）。

- [ ] **Step 2：跑，確認紅。**

- [ ] **Step 3：實作**
  - provider：enum 值、`addAdjust`、`positionTransactionsProvider` 排序。加 enum 值後，編譯器會指出 `i18nKey` 與持股明細頁復原的 switch，兩處都補上。
  - 表單：
    - 股數調整模式：編輯時股數欄預填 `tx.quantity.round().toString()`、退款欄 `tx.price > 0` 才預填，整數不帶「.0」；標題 `adjustTitle`；不顯示類型選擇；股票鎖住；日期 `DateTime?`、新增時不預設；股數欄 `FilteringTextInputFormatter.digitsOnly`，`helperText` 是 `adjustSharesBefore`（選了日期、交易讀到時才顯示，用 `sharesHeldBefore(..., excludeId: widget.existingTx?.id)`；整數不帶小數，有零股時到小數第 2 位）；退款欄選填、`TWD`；備註。
    - 驗證：沒日期 → `adjustDateRequired`；`PortfolioNotifier.latestCloseDate(symbol)` 不是 null、且早於選的日期 → `adjustDateNoClose`（新增與編輯都驗，送出時才讀）；股數用 `int.tryParse` 解析，解析不了或小於 1 → `adjustSharesInvalid`；退款填了但解析不了 → `invalidInput`。
    - `_submit`：編輯照舊呼叫 `updateTransaction`（股數調整傳 `quantity: 股數`、`price: 退款`）；新增改成對 `_txType` 的窮舉 `switch`，含 `adjust` → `addAdjust`。
    - `showDatePicker` 補 `currentDate: DeviceTime.now()`。
  - 持股明細頁：
    - 交易紀錄標題那列右側加 `TextButton.icon`（`Key('recordAdjustmentButton')`），開 `AddTransactionSheet(initialSymbol: symbol, adjustMode: true)`，關閉後 `ref.invalidate(positionTransactionsProvider(symbol))`。
    - `_TransactionRow`：`adjust` 用主色標籤，右側 `adjustRowShares`，`price > 0` 時接 `adjustRowRefund`（`AppNumberFormat.currency(price)`）。
    - 復原：`case TransactionType.adjust` → `addAdjust(sharesAfter: deletedTx.quantity.round(), refund: deletedTx.price, ...)`。

- [ ] **Step 4：跑全套（含 `test/core/l10n/`），確認綠；`flutter analyze` 0。** 突變：預填改回 `toString()`、提示不排除編輯中的那筆、復原少了 adjust 的處理、`_submit` 的 adjust case 拿掉，各看一次紅。

- [ ] **Step 5：停下等「提交」。** `feat: 持股明細頁能記錄分割與減資`。

---

## 收尾

- [ ] 全套：`flutter test`、`TZ=UTC flutter test`、`scripts/test_time_shift.sh 90`、`flutter analyze`、`dart format --set-exit-if-changed lib test`。
- [ ] 總審查（opus），範圍是這個計畫的所有 commit。Critical／Important 修完才算完成。
- [ ] 實機核對，**先問 user**：唯讀備份 app 資料庫後，對一檔持股補記一筆過去日期的調整，看持股、總報酬、交易紀錄列，再刪掉。
- [ ] 刪掉 `.superpowers/sdd/2026-12-11-portfolio-display-errors/`（查證用的 probe）與本計畫的帳本目錄。
- [ ] 檢查 `CLAUDE.md`、`.claude/rules/` 有沒有寫到交易類型只有四種或年化門檻，有就照 claude-md-management skill 更新。
