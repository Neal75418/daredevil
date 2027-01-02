---
paths:
  - "lib/domain/services/update/**"
  - "lib/data/remote/**"
  - "lib/data/repositories/event_repository.dart"
  - "lib/data/repositories/warning_repository.dart"
  - "**/syncer*"
  - "**/Syncer*"
  - "**/BatchData*"
  - "**/rule_accuracy*"
---

# Update Pipeline

```mermaid
flowchart LR
    US(["<b>UpdateService</b><br/>Coordinator"])
    Sync["<b>12 Syncer / Updater</b><br/>StockList<br/>HistoricalPrice<br/>Institutional<br/>MarketData<br/>Fundamental<br/>FinancialStatement<br/>QuarterlyReport<br/>Dividend<br/>MarketIndex<br/>News<br/>TdccHolding<br/>InsiderTransfer"]
    Help["<b>3 Helpers</b><br/>BatchDataBuilder<br/>BatchDataLoader<br/>CandidateSelector"]
    Post["<b>Post-Update</b><br/><i>fail-safe</i><br/>RuleAccuracy<br/>ThesisMonitor<br/>TrailingMaAlert<br/>NewsMentionSnapshot<br/>ZeroingImpact<br/>CalendarEvents"]

    US ==> Sync ==> Help
    US -.->|錯誤不中斷更新| Post

    classDef coord fill:#4F46E5,stroke:#3730A3,stroke-width:2px,color:#FFFFFF
    classDef sync fill:#F59E0B,stroke:#78350F,stroke-width:2px,color:#FFFFFF
    classDef help fill:#10B981,stroke:#065F46,stroke-width:2px,color:#FFFFFF
    classDef post fill:#8B5CF6,stroke:#4C1D95,stroke-width:2px,color:#FFFFFF

    class US coord
    class Sync sync
    class Help help
    class Post post
```

## 網址改名或下架

證交所與櫃買的網址不存在時**不回 404**，而是轉到一個 200 的一般網頁（`ApiEndpoints.missingPages`，四頁）。
連線層（`MarketClientMixin.createDio` 的攔截器）認出來後拋 `ApiException`（404），只有那個來源失敗、其他照常。

- 只認這四頁。轉址迴圈一律當成限流、中止整輪；原網址直接回 HTML、轉到別的網頁時，回 Map 的端點也當成限流
  （分不出來時寧可停手），回清單的端點拋 `ParseException`、只有那個來源失敗
- 回清單的端點用 `MarketClientMixin.requireList`、回物件的用 `requireMap`，內容不對時不要回空的：呼叫端會
  當成今天沒有資料，股東會事件還會因此少掉那個市場的（除權息與停券另外擋，見「行事曆的自動事件」）。
  `stat` 不是 OK 時照舊回空的：休市與還沒公布時官方就是這樣回，分不出來
- 直接 `Dio()` 建的連線沒有這個攔截器，下架會被當成限流或內容不對。打這兩站一律用 `createDio`
- 逐日或逐月抓的迴圈要自己停：每一次都是同一個網址，再打也一樣。有「連續失敗幾次就停」或次數很少的
  不用另外處理，其他的用 `isMissingEndpoint(e)` 判斷後停掉。`tool/backfill.dart` 的法人例外：
  一次抓兩個市場，一個市場的網址不存在時另一個還抓得到，繼續抓

## 來源文字裡的字元參照

證交所、櫃買與新聞 RSS 會把 Big5 以外的字寫成 `&#NNNNN;`（「犇」是 `&#29319;`），新聞還有 `&amp;` 這類。其中一部分是
部首字元（康熙部首、部首補充），跟一般漢字長得一樣、碼位不同。解析時一律過 `UpstreamText.clean`：字元參照解成字、
部首換成一般的漢字。

- 現在有過的欄位：上櫃股東會的開會地點、轉讓申報的姓名（兩個市場）、重大訊息的主旨與說明、RSS 的標題與內文。
  新接由公司或記者自己填的文字欄位（地點、人名、主旨、說明）時照做。公司名稱沒有過：量到 0 筆（股票清單裡
  4527 的「堃」是拆成「方土」寫的）
- 存下的舊列不會自己好：新聞用 `insertOrIgnore`，存了就不重寫；轉讓申報的主鍵含姓名，解開後的列是另一筆、
  蓋不掉舊的。`NewsSyncer.syncNews` 與 `InsiderTransferSyncer.sync` 每輪寫入前各改一次舊列，失敗只記 warning、
  不擋同步。只找含 `&…;` 的列：直接存成部首字元的舊列不改（量到只有新聞內文 1 列，30 天後清掉）。股東會事件
  每輪整批重建，不用另外改
- 部首對照表 `cjk_radical_equivalents.dart` 由 Unicode 的 `EquivalentUnifiedIdeograph.txt` 產生，不要手改
- 沒處理的：使用者造字區的字解開後沒有字型可畫（畫面是問號框）；相容字（U+F900–FAFF）畫得出來，沒有換成一般的字

## Update 元件

### Coordinator

`UpdateService` — 協調所有 syncer 執行順序 + 錯誤處理。
住在 `lib/domain/services/`，**不在 `update/` 底下**（`update/update.dart` 只是 barrel export）。
`market_day_refetcher`／`financial_statement_syncer`／`news_mention_snapshot_service`／`history_coverage`／`history_catch_up`／`zeroing_impact_reporter`／`dividend_backfiller`／`dividend_coverage` 刻意不進 barrel，由使用者直接 import。

### 12 Syncer / Updater

stock list、price、institutional、market data、fundamental、financial statement、news、
market index、TDCC holding、dividend、insider transfer、quarterly report。
以下七個有非顯而易見的行為，其餘照名稱理解即可（dividend 的除權除息部分見下方
「步驟 6.6」）。

**`StockListSyncer`** — 步驟 2：每週一（或強制更新、主檔不到 500 檔）用兩份官方公司名冊
（上市 t187ap03_L、上櫃 mopsfin_t187ap03_O）更新股票主檔，邏輯在 `StockRepository.syncStockList`

- **公司**：在名冊上的寫入名稱、產業並標在市；不在名冊上、也沒有行情的停用（下市、下櫃、興櫃）。不能只看
  名冊：剛上市的公司名冊會晚幾天才收，由每日行情先建檔，收錄後的下一次同步才有產業
- **ETF 不在名冊上**：由每日行情建檔，產業標「ETF」「上櫃ETF」（`processDailyPrices`）——推薦、熱力圖、
  產業排行靠這個字樣排除 ETF。沒有行情的停用
- **「沒有行情」**：最後行情日比同市場最新的完整交易日（`kMinSymbolsForCompleteTradingDay`）舊超過
  `DataFreshness.companyDelistedAfter`（7 天）／`etfDelistedAfter`（30 天），或從來沒有
- 認得產業代碼的家數低於下限（`ApiConfig.twseCompanyRosterFloor`／`tpexCompanyRosterFloor`）視為不完整，那個市場的公司
  不寫也不停用。一個市場失敗時另一個照寫，寫完才拋錯（本輪 PARTIAL）；限流也不中止整輪

**`HistoricalPriceSyncer`** — 三道閘，缺一都會讓「該補的沒補」看起來像正常結束

- **Phase 0 市場日快照**：lookback 窗內整市場缺漏的交易日，1 次呼叫補該市場全部股票一天
  （TWSE MI_INDEX／TPEx afterTrading/dailyQuotes 歷史端點）。單次上限與停止條件見
  `ApiConfig.historicalMarketDay*`
- **「缺漏」的定義與「一次抓完」共用**：`history_coverage.dart` 的 `findMissingMarketDays`
  同時決定 Phase 0 要補哪些、今日頁顯示還剩多少——改門檻或窗口兩邊一起變。
  ⚠️ 日曆漏標的休市日（颱風停市、新增國定假日、預估錯的農曆假日）在官方端點回 0 筆，
  **永遠算缺漏**；一次抓完以 `HistoryCatchUpWork.exceedsDailyUpdate`（缺漏 > 一輪上限才跑）容忍，
  回補端則每輪仍會重試（兩個市場各 1 次呼叫回 0 筆，佔掉名額）
- **有沒有開盤要兩個市場一起看**：同一天兩邊都沒有資料＝漏標的休市日，跳過、繼續往舊的補；只有一邊
  沒有（另一邊補到了、或本來就有）才算那個市場失敗，連續
  `ApiConfig.historicalMarketDayMaxConsecutiveZeroDays` 天就只停那個市場。⚠️ 別改回兩個市場共用一個
  「連續零筆」：漏標兩天就會每輪停在同一處、比它們更舊的永遠補不到，一個市場的端點壞掉也會拖住另一個。
  兩邊都空累計 `historicalMarketDayMaxClosedDays` 天才停下記錯：兩邊的端點都壞了，或日曆整年沒更新
- **被限流或連不上也只停那個市場**：兩個市場是不同的主機，為一個市場中止整段的話，另一個也會跟著補不到
- **日曆多列休市日也有害**：那天會被跳過、缺漏永遠不回補（2025-10-07 曾因此只剩
  55 檔價格）。日曆每年核對：`dart run tool/check_twse_holidays.dart <年>`（年度公告）；
  颱風停市不在公告內，以證交所 FMTQIK 每日成交資訊確認。需更新時每日更新摘要會附「交易日曆待更新」
- **Phase 1 per-symbol**：只有上市，補個股殘缺（`TwsePriceSource.fetchMonthlyPrices` 逐月打 TWSE）。
  priority（自選＋熱門）追 250 天、非 priority 180 天早退；主檔查不到市場的照上市處理
- **上櫃沒有逐檔的路徑**，歷史只靠 Phase 0：整個市場一天一個請求。所以剛上櫃的公司從上櫃日開始有價格
  （上櫃前的興櫃是議價、沒有漲跌幅限制，不收）、滿 `RuleParams.swingWindow`＋1 天才分析得出趨勢；
  全新安裝時自選的上櫃股也跟著 Phase 0 的進度補
- **Phase 1 的第三道閘**：覆蓋天數沒長的標的凍結 `DataFreshness.historicalBackfillBackoffDays = 30`
  天並跳過——**「是 needy」不等於「這輪會被同步」**
- Phase 1 限流中止把原始例外放進 `HistoricalPriceSyncResult.rateLimitError`（**不 rethrow**，
  已抓到的資料要保留），caller 據此設 `rateLimitedAbort`
- Phase 0 沒補齊的原因（哪個市場、為什麼停）放進 `marketDayError`，caller 只記錯（本輪 PARTIAL）、不中止
  整輪。連續沒補到、兩邊都空也要記：端點改版時回的是空資料，不會拋錯

**`FundamentalSyncer`** — 步驟 4.6 的全市場估值與月營收，加上步驟 4.7 的最新一季全市場資產負債表

- `syncMarketWideFundamentals`：上市估值、上櫃估值、月營收檔案、上市營收、上櫃營收五個來源，兩市場都寫
  整個市場、每輪都跑。**各自隔離**：一個失敗只記自己的錯（本輪 PARTIAL），其餘照抓；只有限流往上拋、
  中止整輪。來源回空清單也算失敗：端點平常一律有最新的資料，這一步之後也沒有第二次補抓
- **月營收以公開資訊觀測站的每月檔案為主**（`FundamentalRepository.syncRevenueFiles`，一個市場一個月
  一個，2013/1 起）。**抓過的也要重抓**：官方會把補申報、更正、新掛牌公司掛牌之前的月份補進舊檔案。
  一輪抓最新月＋由近到遠最多 `ApiConfig.mopsRevenueMissingPerRun` 個沒抓過的檔案＋最久沒抓的
  `mopsRevenueRefreshPerRun` 個。抓取時間記在 `market_day_fetch`（`monthlyRevenueDataset`，日期＝月初）。
  ⚠️ 別改成「看筆數判斷抓過沒有」：分不出補申報與新掛牌；也別改成「補完才重抓」：有一個檔案一直
  抓不到，重抓就永遠停住
- **歷史要齊才能標「營收創歷史新高」**：只有幾個月資料時，多數公司的最新月都會是「歷史」最高
- openapi 的兩個營收端點只補「那個月還沒有資料」的公司，不覆蓋檔案的值（更正過的比較新）
- 檔案連不上就停下來、改拋不帶原因的 `NetworkException`（限流也是：觀測站不是每日行情的主機）；內容
  不對、沒有任何在市公司或 404 的檔案跳過、不算抓過，其餘照抓，最後拋錯。只有最新月在申報期限（每月
  10 日）以前是空的不算失敗：還沒有人申報的月份，觀測站回的是只有標題列的檔案
- 負營收是真的（證券、投資公司），官方的增減率是除以基期的**絕對值**，所以營收 -1000 變 -100 是 +90%。
  規則、提醒、摘要都把正值當成長，這種增減率寫入時存成空的
- `syncMarketWideBalanceSheets`：六業別 × 兩市場共 12 個 t187ap07 端點，每輪都寫。端點只有
  最新一季。一個市場或幾個業別失敗時其餘照寫（被限流就不再打下一個，已抓到的照寫），寫完才
  拋錯（本輪 PARTIAL）——當季權益沒有別的來源

**`FinancialStatementSyncer`** — 步驟 5.6：單季損益五項（EPS、淨利、營收、毛利、營業利益）與過去各季的
權益總計，寫進 `financial_data`；都是官方來源

- **單季損益**走證交所「財務比較 e 點通」（`FinancialCompareClient`），一次 100 家、一個項目一個請求。
  t187ap06 是年度累計，**不能相減還原單季 EPS**（加權平均股數不同，約一成公司對不上）。網站比公開
  資訊觀測站晚一天，剛申報的公司當晚查不到、隔天才補上
- ⚠️ **網站的「單季」不一定是單季**：公司只申報半年報的年度（多半是上市櫃之前），第二季的數字是上半年
  合計、第四季是下半年合計。判法是同一年的前一季沒有值，這種季寫成**空值**；來源沒有值的季也寫空值，
  蓋掉別的來源留下的半年或全年合計。讀 `financial_data` 的人要能處理空值。第一季有值、第二季卻仍是
  半年合計的判不出來（2025Q2 有 4 家，來源自己的錯）
- **要補誰看來源標記**（`originName`），不看「值對不對」：不是這個來源寫的就換掉。對象是當天有成交的
  四碼公司加上已申報最新一季的公司；已申報的要有最新一季，還沒申報的有前一季就夠。⚠️ 別改成「單季
  加總 ≠ 官方累計就重抓」：約 1% 公司自己申報的單季與累計本來就對不上，會變成每輪白抓
- 先查 EPS，網站有比手上新的季才查其餘四項；一輪最多 `ApiConfig.financialMaxBatchesPerRun` 批，
  自選＋熱門排最前面。整批的單季淨利加總過半與官方累計對不上＝網站的單位或口徑變了，那批不收
  （一批能比對的不到 5 家時不判斷，公布期剛開始、一次只有幾家時就沒有這道核對）
- **停止更新也要有訊號**：已申報的公司網站一家都查不到（5 家以上）→ 拋錯；申報期限過了 7 天、有成交的
  公司不到九成有那一季、這一輪又沒有寫入 → 拋錯（網站或季報清單停在舊的一季時，請求全部成功、也沒有
  公司要補，只有這裡看得出來）。都是本輪 PARTIAL
- 不存在的代號（ETF、下市）網站會**默默略過、後面往前移**：一律用回應裡的代號對應，不靠請求順序
- **過去各季的權益**走公開資訊觀測站 t163sb05（`MopsClient.getTotalEquity`），一個市場一季一個請求，每季
  只抓一次；頁面沒有寫年度，靠「資產＝負債＋權益」逐列驗欄位沒有取錯
- 限流與網路錯誤改拋不帶原因的 `NetworkException`（其餘例外原樣拋），`UpdateService` 只記錯、不中止
  整輪：兩個網站都不是每日行情的主機

**`QuarterlyReportSyncer`**（2026-08-06）

- TWSE/TPEx t187ap06 六業別 × 兩市場共 12 個 openapi 端點，抓「最新一季綜合損益表」
  官方申報快照寫入 `quarterly_report`
- 每次更新都跑：公布期端點逐日填充、平時回最後完整季
- 雙源 per-source 隔離 + 業別 per-variant 隔離；金融業別未申報時回單一全 null 佔位列，
  model 的 null-aware 解析自然拒收。一個市場或幾個業別失敗時其餘照寫，寫完才拋錯、寫出缺哪幾個業別
  （本輪 PARTIAL）——單季財報靠這份清單決定要補誰
- 還沒結束的季不寫：來源的年度填錯會變成「最新一季」，總覽與財報都會停在那一季

**`MarketDataUpdater`** — 除當日籌碼外還有兩類回補

- **當沖／融資缺漏日**：TWSE ~21:00 才發布，早更新錯過的日子掃 40 天窗補回
- **上櫃當沖**（2026-08-23 接上）：走 `/www/zh-tw/intraday/stat`，免費、1 次呼叫拿
  842 檔。端點帶 `date=YYYY/MM/DD` 可取歷史（實測回到 2017-01；要帶
  `type=Daily`，漏了會回「參數輸入錯誤」）；
  每日路徑不帶日期，回最新交易日，寫入日期一律取自回應（即使帶 date 仍須
  比對回應與請求是否相符，不符整批丟棄，與上市 TWTB4U 的守衛對稱）。
  40 天缺漏回補**兩市場都做**（上市 TWTB4U、上櫃同端點皆帶 date），各自
  要求該日價格覆蓋達門檻才回補（分母全缺會寫出一整片假的 0，而 0 在當沖
  語意下是合法值）。**每日路徑除了限流都不往上拋**（網路錯誤也是，跟上市當沖、
  融資融券、上市外資持股不同），不讓最不關鍵的一個來源中止整段；**40 天回補路徑
  限流與網路錯誤都 rethrow**（`_backfillMissingTradingDays` 的
  `canBackfillTpexDayTrading` 分支）。40 天窗以外的缺口用
  `tool/refetch_market_days.dart --dataset dayTrading --market TPEx` 補
- **全市場外資持股**：`ShareholdingRepository.syncAllMarketShareholding`／
  `backfillForeignShareholding` 指定市場、一次抓一整天，完整度也分市場算。
  上市 MI_QFIIS；上櫃股票走櫃買 `/www/zh-tw/insti/qfii`（每天 18:00、22:00 更新），
  ETF 不在那張表裡、另走觀測站 `t13sa150_otc`。觀測站失敗只記 warning、股票照寫——它是
  舊版過渡站，關站後每輪都失敗，往上拋會讓每輪都顯示部分失敗。上櫃由
  `syncTpexForeignShareholding` 獨立一段（`UpdateService._syncTpexForeignShareholding`），
  上市來源斷線不會連帶跳過它
- **每日路徑四個來源各自回報**：沒有往上拋的失敗放進 `MarketDataSyncResult.errors`，
  `UpdateService` 逐則記錯（本輪 PARTIAL）；40 天回補的失敗只記 warning，下一輪會再補
- **per-source 斷路器 + 逐市場門檻 + 價格表當停市 ground truth**，設計取捨見
  `ApiConfig.tradingBackfill*` 註解

**`InstitutionalSyncer`** — **非破壞式** force

- force 只對當日繞快取；歷史回補日走 per-day 完整性檢查（已完整跳過、中斷可續傳）
- 全清僅由**口徑版本檢核**承接（`ensureDataVersion`，bump
  `DataFreshness.institutionalDataVersion` 觸發一次性遷移）
- 遷移由 **pending marker** 驅動（`isDeepBackfillPending` / `markDeepBackfillComplete`）——
  被限流打斷的那輪下次會**接續**，不會靜默退回 15 天淺窗
- 回補逐日 `onProgress` 回報
- 一個市場失敗時另一個照寫，那天算失敗、收進 `InstitutionalSyncResult.errors`，`UpdateService` 合成一則記錯
  （本輪 PARTIAL）；有失敗的那輪不蓋「深回補完成」

### `MarketDayRefetcher`（步驟 5.5：重抓未定案的日子）

- **定案規則**：一筆（資料集, 市場, 資料日）只有在「抓取時間的台北日期 >
  資料日」時才算定案，狀態存在新表 `market_day_fetch`（PK
  `(dataset, market, date)`，`beforeOpen` 補建、不 bump schema fingerprint）
- **ledger 在寫入 transaction 內回報**：`MarketDayFetchLedger.report` 由
  repository 在寫入資料的**同一個 transaction** 內呼叫，回報實際寫入的
  市場、資料日、列數——事實由源頭回報，不由呼叫端回推；只有全市場抓取會
  拿到 ledger，逐檔或部分股票的路徑傳 null 不記錄
- **每輪步驟 5.5**（`UpdateService._refetchNonFinalDays`）發生在步驟
  3.8–5 的並行同步（`_syncAuxiliaryData`／`_syncInstitutionalData`／
  `_syncMarketAndFundamentalData`／`_syncNews` 的 `.wait`）之後，**步驟 6
  篩選候選與評分之前**——5.5 之後仍有 5.6 單季財報與 6.6 除權除息（見下）。
  追蹤起始日（`finality_tracking_since`，第一次執行更新時寫入
  `app_settings`，之後不覆寫）以後、40 個日曆天回補窗
  （`ApiConfig.tradingBackfillLookbackDays`）內、沒有定案狀態列的交易日才
  是候選；每組（資料集×市場）每輪最多重抓 `ApiConfig.finalityRefetchMaxDaysPerRun`
  （10）天，剩下的留給下一輪
- 追蹤 `prices`、`institutional`、`dayTrading`、`margin`、
  `foreignShareholding`，各兩市場共 10 組。每次只抓一組的一天，一組連不上或網址不存在只停那一組；
  法人一天一天輪流抓兩個市場，別改成抓完一個再抓另一個（被限流時 `stoppedAt` 會漏掉另一個市場較新的日子）
- 滑出 40 天窗仍未定案的日子只記 warning（筆數與前 10 筆），不進
  errors——它們不會自己消失，進 errors 會讓之後每一輪 launchd 都 exit 1；
  需用修復工具 `tool/refetch_market_days.dart` 手動處理（重用同一套
  `refetchRange` 抓取邏輯，不受每輪上限、回補窗、追蹤起始日限制）

### 平盤價（2026-10：除權息漲跌修正）

- **欄位** `daily_price.base_price`（`beforeOpen` 補欄、不 bump schema
  fingerprint）。漲跌價差 `price_change` 只在 `PriceDaoMixin.insertPrices` 的
  upsert 與修復工具用的 `applyBasePrices` 裡算（守門
  `price_change_single_writer_guard_test` 只管在哪裡寫；其他放行的寫入點只清成
  空值或刪列，內容由讀程式碼確認）：收盤空 → 空；有平盤價
  （新值優先、否則沿用舊值）→ `ROUND(收盤 − 平盤價, 2)`；都沒有 → 來源的漲跌
  （companion 沒帶漲跌欄時：舊列收盤沒變就沿用舊漲跌，否則空）
- **來源**：上市 TWT84U 每日升降幅度（`TwseClient.getOpeningBasePrices`；`stat`／
  `date`／`total` 不符視為沒抓到），上櫃 exDailyQ 的「開始交易基準價」
  （`TpexClient.getExRightResults` → `ExRightResult.tradingBasePrice`）。MI_INDEX
  的 `X`、STOCK_DAY 的 `X0.00` 解析成空值；上櫃日資料漲跌欄是文字的列標
  `noComparison`
- **三個市場日寫入函式**（`syncAllPricesForDate`、`backfillTwsePricesByDate`、
  `backfillTpexPricesByDate`）先抓價格、再抓同一天的平盤價（上市：價格非空就抓；
  上櫃：這批有 `noComparison` 列才抓），兩者寫進**同一個 transaction**
  （`PriceRepository._writeMarketDay`），網路請求都在 transaction 外。需要平盤價的
  列：上市 `STOCK_DAY_ALL` 漲跌 0、MI_INDEX `X`、上櫃 `noComparison`；
  `STOCK_DAY_ALL` 的 0 列沒拿到平盤價時漲跌改存空值，不暫存 0。逐檔路徑
  （STOCK_DAY 月資料、`tool/backfill.dart` 傳 `withBasePrices: false`）
  不抓，靠 upsert 保留既有平盤價
- **狀態放回傳值、不拋**（`BasePriceStatus`：`fetch` ∈ fetched／failed／
  rateLimited／notNeeded／skipped、`missing`＝寫入後仍缺平盤價的列數 N、
  `withheld`＝這天不回報定案）——平盤價在 transaction 之前抓，價格已抓到、要
  和平盤價寫進同一個 transaction；在這裡拋出，價格也寫不進去、呼叫端也拿不到
  回傳值（CLAUDE.md「錯誤處理」的例外）。`withheld`：`failed`／`rateLimited` 而 N＞0；
  清單整個對不上算 `failed`；缺口來自 `STOCK_DAY_ALL`（每日端點、`fetched` 而
  N＞0）交給隔天 MI_INDEX 重抓
- **呼叫端**：`_syncDailyPrices` → `rateLimited` 設 `rateLimitedAbort`＋
  `recordError`，`withheld` 且非限流 → `recordError`（本輪 PARTIAL）；
  `MarketDayRefetcher.attempt` → 記 `summary.errors`；限流先照常算這天定案再
  `rateLimitAbort`，`stoppedAt` 只在這天沒定案時設成這天（已定案時由價格迴圈設
  成清單上下一個要抓的日子——`days` 新→舊，即前一個交易日；沒有就留 null）；
  Phase 0 → warning 計
  「平盤價缺」天數、限流時那個市場這一輪不再補
- **每輪摘要計數**（`PriceDaoMixin.getBasePriceGap`，post-update fail-safe）：上市
  「收盤非空、漲跌空值」、上櫃「配發表有這檔這天、收盤非空、漲跌空值」的列數與
  日期範圍（exDailyQ 清單不全而配發表也沒有的上櫃列不計，只在寫入當下的 warning
  看得到；主檔已轉上市的股票，掛牌前的 FinMind 空值列會算進上市、修復工具修不
  掉——已知限制，發生時清掛牌前的列）；通知只放短句（「N 筆漲跌缺平盤價」），`UpdateResult.summary` 與 update_run 訊息
  尾巴放完整
- **修復工具** `tool/backfill_base_prices.dart`：既有資料一次補平盤價（上市逐日
  TWT84U、上櫃逐月 exDailyQ；`--db` 對副本彩排、`--dry-run` 只算次數）
- **請求量**：上市每天多 1 個（約 136 KB，前置 `ApiConfig.basePriceCallDelayMs`
  1 秒）、上櫃只在有 `noComparison` 列時多 1 個；Phase 0 每輪上限仍以
  （日, 市場）計 30 個（`historicalMarketDayMaxCallsPerRun`），但上市每一天變成
  2 個請求

### 行事曆的自動事件（`EventRepository`，評分之後）

- 除權息、處置出關、停券、法說會四類，每輪都同步（`UpdateService._syncCalendarEventsFailSafe`）；行事曆頁的
  同步鈕呼叫同樣四個方法。股東會在步驟 3.8 由 `DividendSyncer` 寫。只有行事曆在用，所以排在評分之後；各來源
  各自記錯（本輪 PARTIAL）。那輪已經被限流時只跑處置出關與法說會（只讀資料庫、不連網）
- ⚠️ **不要改回「整類刪掉再照清單重建」**：上市的除權息預告只列明天以後，每天跑的話，除息當天與過去的事件會
  全部消失。`_reconcile` 只動有差異的列：
  - 除權息：今天以前以 `dividend_distribution` 為準、只補不刪；明天以後以兩市場的預告為準
  - 停券：明天以後以預告為準；已經開始的從預告消失後仍留著
  - 處置出關：以 `trading_warning` 的全部處置列為準，含已結束的。那張表每個同步日一列，要去重；前一段還沒
    結束、或次一交易日就接著下一段處置的，那個結束日不列（之後並沒有恢復一般交易）
- 一個市場的除權息預告抓不到時，它明天以後的一筆都不動，另一個市場照寫，寫完才拋（被限流則馬上拋，兩個市場
  明天以後的都等下一輪）。清單是空的、行事曆上卻還有那個市場明天以後的事件，也當成來源異常；只看「清單是
  空的」會誤報，上市在農曆年前後可能真的沒有預告
- 停市日（颱風）的除息，官方結果表仍記在停市當天，不順延
- 法說會從收進來的重大訊息公告解析，只補不刪。公告的來源是單日檔，哪天沒有更新，那天公告的就補不回來
- 官方清單會同時列同一檔的兩段處置（前一段還沒結束、下一段已公告），`trading_warning` 的主鍵一天只放得下
  一列：`WarningRepository` 留結束日最晚的那段，不要改回照清單順序寫入（後寫的會蓋掉）
- `_reconcile` 在 transaction 裡先拿寫鎖才讀（`lockStockEventsForWrite`）：同步鈕（App）與每日更新（launchd）
  是兩個行程，先讀後寫會拋 SQLITE_BUSY_SNAPSHOT，`busy_timeout` 不會重試

### 步驟 6.6：除權除息（`DividendSyncer.syncDistributions`）

- 寫入 `dividend_distribution`（一次除權息一列；`beforeOpen` 補建、不 bump
  schema fingerprint）。範圍＝本月初與今天往前 7 天中較早者～今天，先上櫃
  （exDailyQ）再上市（TWT49U），各 1 次列表
- TWSE「權」「權息」列拆不開現金與配股，逐列查 TWT49UDetail，每次間隔
  `ApiConfig.dividendCallDelayMs`（2 秒，保守值）；列表＋明細每輪合計
  最多 `ApiConfig.dividendSyncMaxCallsPerRun`（30），每筆查到就寫入、沒查完
  的下一輪接續
- ⚠️ **只有現金增資的除權也寫入（金額皆 0）**，當作「已處理」紀錄讓明細只
  查一次；畫面讀取端用 DAO 的 `getDividendDistributions*`（只回有配發的列）；
  52 週還原用 `getDividendEventsBatch`、行事曆用 `getExDatesUntil`，刻意含 0/0 列（現金增資
  也要還原、也是除權日）。直接
  select 這張表會讀到這些 0 列
- 依序執行、不放進並行階段：並行階段還有其他同步器在打 TWSE，疊在一起更
  容易觸發限流、中止整輪。排在 5.5 與 5.6 之後、評分之前：那兩步抓的是本輪
  評分要用的資料，不能被本步驟的限流擋掉；前面撞到限流時本步驟跳過，每輪都
  重掃本月，下一輪補回
- 權／權息明細推算的參考價與列表不符時不寫入、進 errors（與明細抓取失敗
  同一處理）。不符的列沒寫入，下一輪會再查——若持續不符，本月剩下的每一輪
  都 PARTIAL；月份滑出 7 天重疊窗、進入回補範圍後改由回補的失敗紀錄與退避
  接手、不進 errors

**歷史回補（`DividendBackfiller`，同在步驟 6.6、接在本月同步之後）**

- 目標＝今年往前 5 年的 1 月～上個月（`ApiConfig.dividendBackfillYears`），
  單位是（市場, 月）；由新到舊、同月先上櫃。完整度的判定在
  `dividend_coverage.dart`（`DividendCoverage`），每輪摘要與修復工具共用
- 與本月同步**共用**每輪 30 次呼叫：本月同步用剩的才給回補。本月同步撞到
  限流或拋錯時本輪不回補
- 完成紀錄 `dividend_month_ledger`：`completeDividendMonth` 在同一個
  transaction 內核對列表上每一列（在市主檔有的代號）都在庫才寫。⚠️ 月中寫下
  的紀錄在下個月不算完成（`completedAt` 必須晚於該月）；列表上有、當時主檔
  沒有的代號記在 `skipped_symbols`，之後進了主檔該月就重做
- 失敗紀錄 `dividend_month_failure`：列表 0 列、列表日期不在該月、明細失敗或
  參考價核對不符（`ExRightResult.matchesReference`：前收盤推算的參考價與列表
  差超過 0.01）都記失敗，不符時連同 DB 裡同一鍵的舊列一起刪（否則下一輪把
  它當成已處理、不查明細就記完成）；連續失敗 3 次後退避 7 天。網路錯誤只停該市場本輪、
  不記失敗；同一市場連續 3 次一般失敗停掉該市場本輪（斷路器）
- 回補內部的系統性例外（DB 錯誤等）記 `AppLogger.error`、**不進 errors**：
  回補缺一輪只是慢，進 errors 會讓每輪 launchd 都 exit 1。限流照常翻
  `rateLimitedAbort`
- 每輪一行日誌可追收斂：grep「除權除息回補」（本輪完成／失敗、累計、剩餘單位、
  停止原因）；有待重試的失敗時另記 warning。桌機可用修復工具
  `tool/backfill_dividend_distributions.dart` 一次補完（不設上限、不理退避，
  共用同一個 `DividendBackfiller`；逐月呼叫，斷路器計數跨月累計，被斷路器或
  網路錯誤停掉的市場在之後的月份也不再處理）
- 配發表另存列表的**前收盤價與除權息參考價**（`close_before`、`reference_price`；
  還原因子＝參考價 ÷ 前收盤，含現金增資）。完成紀錄的 `prices_recorded` 為 false
  （2026-10 以前寫的）時回補重開該月一次、只打列表補價；明細已在庫的權／權息列以
  `updateDividendDistributionPrices` 補價，不重查
- **完整度事實**：本月同步與回補在列表成功後以一個 transaction 寫
  `dividend_listing`（列表已同步到哪一天；本月同步記 min(今天, 資料日)，只能連續前進）
  與 `dividend_unresolved`（列表上有、不在配發表的列與原因，由 DB 現況推導、範圍內
  整批取代）。明細中斷（預算、網路、限流）也照記，未查的列為 `pendingDetail`；本月
  同步的事實寫入失敗只進 errors。讀取端一律用 `DividendCompleteness`
  （`lib/domain/services/dividend_completeness.dart`）：兩個市場都查，有效列表日把
  完成紀錄算成列到月底。評分的 52 週規則也讀這些事實（`BatchDataLoader` 以
  `BatchDataBuilder.buildDividendContexts` 替每檔建股利情境）：本月同步沒把列表日推進到
  資料日的那一輪，52 週對所有股票都不觸發（評分日誌「52 週：完整度不足 N 檔」），下一輪本月同步成功後恢復
- ⚠️ 五張表（`dividend_distribution`、`dividend_month_ledger`、`dividend_month_failure`、
  `dividend_listing`、`dividend_unresolved`）同生共死：fingerprint reset 一起清空；若之後
  加保留期清理，五張表的規則必須一致——只刪配發資料而留下完成紀錄或事實，缺洞會被
  當成已完成、永遠補不回來

### 一次抓完（`HistoryCatchUp`，不在每日更新裡）

每日更新一輪只補一部分歷史，全新安裝要十幾輪才齊。App 開著時由 `historyCatchUpProvider` 叫 `HistoryCatchUp`，
把**同一批回補函式**接連跑到底；launchd 與 WorkManager 不跑它。

- 階段依序跑：行情 → 近 13 個月除權息 → 月營收 → 單季財報與過去權益 → 大盤指數 → 更早的除權息。前四個評分會
  用到（`feedsScoring`），補到約 60 個交易日、行情補完、四個都補完時各重新評分一次（`UpdateService.rescore`）
- **不記進度**：要補什麼每次從資料庫算。缺的比一輪每日更新補得完的還多才跑（`exceedsDailyUpdate`），沒超過的留給
  每日更新——來源本來就沒有的日子永遠算缺，看「有沒有缺」的話每次打開都會跑
- **只記「還沒評分」**（`DataFreshness.historyCatchUpUnscoredKey`，值是要評的那一天）：補評分要用的資料、或評還沒評過的
  一天之前寫，評分成功才清，下次 `run()` 一開始先評；最近評過的那天已經比它新就不算（那次評分用上了）。手機每次
  只開幾分鐘時，沒有它會補了一堆卻一直沒評分
- **評哪一天**（`_scoringDate`）：最近評過的那天；之後還有兩個市場的行情都到齊的一天時，評那一天。⚠️ 別改成最新的
  行情日：下午上櫃先到、上市未到時，會寫出只有上櫃的清單、蓋掉完整的。也別改成只看最近評過的那天：每日更新寫完
  行情、還沒評分就被關掉時，新的一天要等下一次更新才有人評。從來沒評過時評到齊的最新一天。只看到 `run()`
  開始時的最新行情日，補到一半才寫進來的新一天是排程正在更新，由它自己評。隔幾天才評時 `BatchDataLoader` 的
  新聞窗跟著往回移，否則新聞訊號會全部消失
- 連不上或被限流時先做下一個階段；被交易所限流時，這一次不再打證交所與櫃買，只做另外兩個網站。最後回報
  `blocked`／`stuck`，由 provider 過 `ApiConfig.historyCatchUpRetryMinutes` 分鐘再叫一次
- 給回補函式加上限或停止條件時，兩個呼叫端都要看：這裡傳進去的上限等於沒有上限，每一小步前問 `shouldStop`
- **什麼時候停由 provider 決定**（`HistoryCatchUpNotifier`）：每日更新開始、按暫停、網路種類改變或斷線、手機退到背景、App 要結束。
  App 內的更新在跑時不跑。launchd、WorkManager 的更新，與逾時後還在背景跑的那一輪擋不到，剛好同時跑時一邊
  可能被限流，下一輪補回
- iPhone 開著 VPN 時分不出底下是 Wi-Fi 還是行動網路（`networkKindProvider`），當成行動網路、先問

### 3 Helpers

| Helper              | 職責                                                                                                                   |
|:--------------------|:-----------------------------------------------------------------------------------------------------------------------|
| `BatchDataBuilder`  | 建構外資／董監等評分資料 Map，含衍生欄位；52 週的股利情境                                                              |
| `BatchDataLoader`   | 從 DB 平行載入評分批次資料 → `ScoringBatchData`                                                                        |
| `CandidateSelector` | 選出評分候選。流動性下限＝20 日中位成交值 ≥ 3,000 萬 NTD，**套用於市場候選／熱門股／其餘可分析股票三者**，僅自選股豁免 |

> 步驟 5.5 未定案重抓（`MarketDayRefetcher`，見上）發生在步驟 3.8–5 並行同步
> 之後、步驟 6 篩選候選之前，更在 Post-Update 之前——讓回補到的歷史進得了
> 本輪評分。6.6 除權除息排在 5.5 與 5.6 之後，是為了不擋前兩步。

### 失敗的訊息

`UpdateResult.errors` 會顯示在今日頁「詳情」與更新紀錄，也存進 `update_run.message`（整串上限 500 字）。
有例外時用 `recordFailure`（各 syncer 自己的清單用 `describeFailure`），不把例外接進句子；原文由呼叫端寫進日誌
（守門：`update_failure_text_guard_test`）。例外的訊息有中文就整句顯示、後面補底層原因，其餘只寫原因的種類——所以
例外的訊息不要中英混寫，包例外時把原本的例外放進 `cause`。
是不是被限流看 `hasRateLimitError`，不要比對文字；它看得到 `cause`（連線層包起來的 429 也算），只決定要不要跳說明
視窗，中止整輪看的是 `rateLimitedAbort`。

### Post-Update（fail-safe）

caller 仍 await，但錯誤不會中斷更新。fail-safe 是「不中斷」不是「不留痕跡」：除歸零觀測只記
warning，其餘失敗都 `recordError`（本輪 PARTIAL）。`RuleAccuracyService`、`ThesisMonitorService`、
`NewsMentionSnapshotService` 是可選注入，為 null 時整段靜默跳過；**`TrailingMaAlertService`
刻意不做成可選注入**（`UpdateService` 自己建）——本專案有「自動更新靜默斷 13 天」的前科。

**`RuleAccuracyService`** — 從 `daily_reason` 聚合 per-rule 命中率寫 `rule_accuracy`，
供個股詳情的規則表現顯示。

- ⚠️ **不是 unbiased 統計**：lookahead／survivorship／zero-price 已修，但
  **co-occurrence inflation 仍未修**
- 樣本被限縮在**訊號層**：`_computeUnbiasedRuleStats` 明確再篩一次
  `scoreShort ≥ minScoreThreshold` 或 `scoreLong ≥ minScoreThreshold`（**12**），
  把觀察區 8–11 排除掉。（`daily_reason` 的落庫門檻確實是 `observationScoreThreshold` = 8，
  但那是持久化下限，**不是取樣邊界**。）所以它量到的是「已上榜股票上的規則表現」
- 逐項揭露見 `rule_accuracy_service.dart` class doc

**`ThesisMonitorService`** — 檢查釘選論點失效（timeStop 單條件，全量重算冪等）。

**`TrailingMaAlertService`** — 重算均線階梯提醒。每檔自選股恰好一筆，依現價落在
5／20／60MA 的哪一階決定提醒方向與價位，**只讀寫 `managed_by = TRAILING_MA` 的列**，
使用者手動設的提醒一列不動。均線先還原停牌分割與減資（`PriceRestorer`），除權息不還原。

**收盤後才檢查的提醒**（到價以外的 21 種）— 不在 `UpdateService` 裡判：它只讀好價格放進
`UpdateResult.currentPrices`／`priceChanges`（讀失敗記錯、本輪 PARTIAL）。App 由 `today_provider` 接著判；
launchd 由 `tool/closing_alert_check.dart` 在 `runHeadlessUpdate` 的 `afterUpdate` 判、用 osascript 送，有沒送成的
結束碼 1。到價的兩種這裡不判，由盤中排程負責：均線階梯剛在這輪重設到均線上，再判的話收盤剛好等於均線的會多響
一則。突破支撐壓力、52 週新高新低、漲跌幅、爆量、成交量高於只看資料庫最後一個交易日，下個交易日的資料進來前都
沒判成或沒送成，就不會補響；KD 與均線穿越看最近兩天，補得到前一天。排程不認得的新種類只略過、不停用，那輪
結束碼 1。

**`NewsMentionSnapshotService`** — 回補最近 N 個本地日的提及數快照，**窗內全量覆寫**
（先刪 `[from, to]` 再寫重算結果）而非 upsert。
⚠️ **唯一例外是新聞來源整段為空時 early return 且不碰 DB**——空陣列視為讀取失敗的保守訊號，
否則一次抓取失敗就會清空整個窗。

**`computeZeroingImpact`**（`zeroing_impact_reporter.dart`，由 `UpdateService._reportZeroingImpactFailSafe`
呼叫）— 每日輸出負證據歸零的三個數（`CalibratedScoresRegistry` 沒有被歸零的短線規則時——含分數表沒載入——不算、不輸出），讓「歸零有沒有生效、量級多大」
每天可從 log 驗證（2026-07-29 三態 lookup 的配套觀測）。
