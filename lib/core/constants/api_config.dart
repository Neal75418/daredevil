/// API 設定常數
///
/// 集中管理所有 API 相關的超時、延遲、重試等參數。
abstract final class ApiConfig {
  // ==================================================
  // HTTP 超時設定
  // ==================================================

  /// RSS 解析器連線超時（秒）
  static const int rssConnectTimeoutSec = 15;

  /// RSS 解析器接收超時（秒）
  static const int rssReceiveTimeoutSec = 15;

  /// TWSE 連線超時（秒）
  static const int twseConnectTimeoutSec = 30;

  /// TWSE 接收超時（秒）
  static const int twseReceiveTimeoutSec = 60;

  /// TDCC 快取 TTL（分鐘）— 週資料，60 分鐘已足夠
  static const int tdccCacheTtlMin = 60;

  // ==================================================
  // 請求延遲設定（避免過度請求）
  // ==================================================

  /// 價格資料批次查詢延遲（毫秒）
  static const int priceBatchQueryDelayMs = 250;

  /// 價格資料請求間延遲（毫秒）
  static const int priceRequestDelayMs = 200;

  /// Syncer 批次操作間延遲（毫秒），避免觸發 API rate limit
  static const int syncerBatchDelayMs = 500;

  /// 外資持股「那天算抓齊」的覆蓋率門檻(相對於該市場在市股數)
  ///
  /// 要遠高於零星幾筆、遠低於官方一天的檔數（跟在市股數幾乎一樣多）。
  static const double foreignShareholdingMinCoverageRatio = 0.5;

  /// 上市、上櫃公司名冊的家數下限（四碼、認得產業代碼的公司；2026-12 實際
  /// 1,095、903 家）
  ///
  /// 低於下限視為來源壞了：那個市場的公司這一輪不寫也不停用，並標示部分失敗。
  /// 只算認得產業的，來源改了產業欄位時才看得出來。
  static const int twseCompanyRosterFloor = 1000;
  static const int tpexCompanyRosterFloor = 800;

  /// 公開資訊觀測站（舊版過渡站）：月營收、上櫃 ETF 外資持股、過去各季的權益
  /// 總計。新版的靜態頁已下架，只有這裡有。
  static const String mopsBaseUrl = 'https://mopsov.twse.com.tw';

  /// 觀測站的 WAF 會擋非瀏覽器 UA（回安全頁），需帶一般瀏覽器 UA
  static const String mopsUserAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Safari/537.36';

  /// 證交所「財務比較 e 點通」base URL——上市櫃單季財報
  static const String financialCompareUrl = 'https://mopsfin.twse.com.tw';

  /// 單季財報一次請求幾家公司（實測 100 家多半 5 秒內，偶爾十幾秒）
  static const int financialBatchSize = 100;

  /// 單季財報一輪最多幾批，每批五次請求。全市場約 2,000 家，四輪補完；
  /// 補完後只查新申報的公司。
  static const int financialMaxBatchesPerRun = 5;

  /// 財報歷史留到最新一季的幾年前同一季。EPS 規則讀 8 季，ROE 的平均權益要
  /// 去年同季。
  static const int financialHistoryYears = 2;

  /// 財報來源的請求間隔（毫秒）
  static const int financialRequestDelayMs = 1000;

  /// 某一季的財報，有值的檔數達到有成交公司的這個比例就算齊。官方的權益
  /// 頁面最少的一季（2024 年第三季）約 0.94。
  static const double financialMinCoverageRatio = 0.9;

  /// 過去各季的權益總計一輪最多補幾季，每季兩次請求、每次約 1 MB
  static const int equityHistoryMaxQuartersPerRun = 2;

  /// 觀測站的月營收檔案從這一年的 1 月開始（2012 年 12 月以前回 404）
  static const int mopsRevenueFirstYear = 2013;

  /// 月營收一輪最多補幾個還沒抓過的檔案（一個市場一個月一個檔案，約
  /// 0.2 MB）。全部約 330 個，14 輪補完。
  static const int mopsRevenueMissingPerRun = 24;

  /// 一輪重抓幾個抓過的檔案，最久沒抓的先。全部補完之後約 80 輪輪完一圈。
  static const int mopsRevenueRefreshPerRun = 4;

  /// 上市櫃公司每月申報上個月營收的期限（日）
  static const int mopsRevenueDeadlineDay = 10;

  /// 月營收檔案的請求間隔（毫秒）
  static const int mopsRequestDelayMs = 1000;

  /// TWSE/TPEX 市場 API 最大重試次數
  static const int marketClientMaxRetries = 2;

  /// 重試延遲（毫秒）
  static const int retryDelayMs = 1000;

  /// 上櫃當沖端點在**不帶 `date` 參數**呼叫時，可接受的資料落後天數上限
  ///
  /// 帶 `date` 時走「回應日期 ≠ 請求日期就丟棄」的守衛（與上市對稱，見
  /// `TpexClient.getAllDayTradingData`）；每日路徑不帶日期，此時該端點永遠
  /// 回最新交易日，沒有請求日期可比對，也就少了上述守衛——而那道守衛同時是
  /// 端點凍結偵測器。本專案已有兩個端點靜默凍在某一天的前例，故對「不帶
  /// 日期」這個情況以天數上界補回。放寬到 7 天以涵蓋連假。
  static const int tpexDayTradingMaxStaleDays = 7;

  /// 歷史價格同步連續失敗批次上限（斷路器閾值）
  ///
  /// 連續失敗達此值時中止同步，避免在網路或 API 異常時持續耗費配額。
  static const int historicalPriceMaxConsecutiveFailedBatches = 2;

  /// 歷史價格同步月度 API 呼叫預算
  ///
  /// 用於動態計算單次同步最多可處理的股票數量。
  static const int historicalPriceMaxMonthlyApiCalls = 300;

  /// 歷史價格同步每批並行處理的股票數
  static const int historicalPriceBatchSize = 5;

  /// 歷史價格同步動態上限最大值
  ///
  /// 正常日（每檔平均 1 個月）約同步 200 檔。
  static const int historicalPriceMaxSyncCount = 200;

  /// 歷史價格同步動態上限最小值
  ///
  /// Fresh DB 場景（每檔平均 14 個月）仍至少同步 15 檔。
  static const int historicalPriceMinSyncCount = 15;

  /// 市場日快照回補：單次更新最多補幾個（日, 市場）
  ///
  /// 一個缺漏市場日 = 1 次 TWSE MI_INDEX 或 TPEx afterTrading 呼叫，
  /// 即可補齊該市場**全部**股票當日價格。400 天窗全缺（全新安裝）要約 18 輪；
  /// App 開著時由 `HistoryCatchUp` 接連補完，不受這個上限。
  /// 除權息漲跌修正（2026-10）後上市每一天是 2 個請求（MI_INDEX＋TWT84U
  /// 平盤價，之間等 [basePriceCallDelayMs]）；上櫃只有除權息列才多 1 個。
  /// 上限仍以（日, 市場）計。
  static const int historicalMarketDayMaxCallsPerRun = 30;

  /// 市場日快照回補：單日覆蓋率低於此比例（相對股票主檔市場股數）
  /// 視為缺漏日
  ///
  /// 用 50% 而非高門檻：歷史日的市場規模較今日小（下市股），過高會
  /// 把「已完整的舊日子」誤判為缺漏而反覆重抓（同 tool/backfill 教訓）。
  ///
  /// ⚠️ 隱性耦合：此值必須 > 候選層 per-symbol 同步所能覆蓋的市場比例
  /// （目前 CandidateSelector 流動性下限後約 43% 市場），否則「只有
  /// 候選股有資料的半市場日」會被誤判為完整、永不回補。若候選層
  /// 放寬到過半市場，需同步調高此值。
  static const double historicalMarketDayMinCoverageRatio = 0.5;

  /// 市場日快照回補：一個市場連續幾個開盤日沒補到，這一輪就不再補它
  ///
  /// 開盤日回 0 筆代表端點失效（回應日期 ≠ 請求日期，repository 過濾後全數
  /// 丟棄）。兩個市場都沒有資料的日子當成沒開盤、不算。
  static const int historicalMarketDayMaxConsecutiveZeroDays = 3;

  /// 市場日快照回補：一輪遇到幾天「兩個市場都沒有資料」就停
  ///
  /// 平常是日曆漏標的休市日（颱風停市，最多的 2024 年有 5 天）；到這個天數
  /// 比較可能是兩邊的端點都失效，或日曆整年沒更新。
  static const int historicalMarketDayMaxClosedDays = 10;

  // ==================================================
  // 當沖 / 融資融券缺漏日回補
  //
  // 這兩類資料台交所約 21:00 後才發布，使用者在那之前更新就抓不到；
  // 原本 syncer 只抓「更新當下那一天」，錯過即永久缺漏
  // （2026-07-14 實測：近 30 交易日當沖缺 12 天、融資缺 10 天）。
  // ==================================================

  /// 缺漏日掃描窗（日曆天；內部以 TaiwanCalendar 過濾出交易日）
  static const int tradingBackfillLookbackDays = 40;

  /// 籌碼回補：單日、單市場的覆蓋率門檻（相對該市場在市股票數）
  ///
  /// 低於此比例視為缺漏；回補後跨過此比例才算「有進度」（否則某來源持續回
  /// 「非零但不足額」會無限重試）。**逐市場**判斷——合併門檻
  /// （`DataFreshness.fullMarketThreshold`）是以上市+上櫃合計校準的，
  /// 上市單邊約 1,280 筆低於它，上櫃失效時該日會被永遠判為缺漏。
  ///
  /// ⚠️ 隱含假設：**各市場的融資融券覆蓋率維持在該市場在市股票數的 50% 以上**
  /// （2026-07-14 實測 上市 ~99%、上櫃 ~97%，headroom 約 2×）。分母含 ETF/ETN
  /// （`StockPatterns.isValidCode` 收 00xxx），若日後大量上市**不可融資**的標的，
  /// headroom 會被無聲侵蝕——屆時需調降此值。刻意與價格用的
  /// [historicalMarketDayMinCoverageRatio] 分開（那個綁的是候選層覆蓋率）。
  static const double tradingBackfillMinCoverageRatio = 0.5;

  /// 單次更新最多回補幾個缺漏日
  ///
  /// 每天最多 3 次呼叫（當沖 1 TWSE + 融資 1 TWSE + 1 TPEx），皆為免費
  /// 公開端點。5 天 → ≤15 次呼叫，約 3 次更新即可
  /// 補完目前的積欠，之後穩態每次僅 0-1 天。
  static const int tradingBackfillMaxDaysPerRun = 5;

  /// 一個來源連續幾天沒有進度，這一輪就不再補它（端點失效防護）
  static const int tradingBackfillMaxConsecutiveZeroDays = 3;

  // ==================================================
  // 盤後資料定案（2026-09-26）
  //
  // 設計見 docs/plans/2026-09-26-market-data-finality-design.md。
  // ==================================================

  /// 沒有既有回補門檻可沿用的資料集（上市／上櫃當沖、法人兩市場），其定案
  /// 狀態的記錄門檻比例（相對該市場在市股票數）
  static const double finalityNewDatasetMinCoverageRatio = 0.5;

  /// 未定案日重抓：每組（資料集, 市場）每輪最多幾天
  static const int finalityRefetchMaxDaysPerRun = 10;

  /// 未定案日重抓的呼叫間隔（毫秒）
  static const int finalityRefetchCallDelayMs = 1000;

  /// 平盤價請求（上市 TWT84U、上櫃 exDailyQ 單日）前的等待（毫秒）：市場日
  /// 價格寫入在價格請求之後緊接著打第二個請求。保守值同
  /// [finalityRefetchCallDelayMs]；已知 0.5 秒間隔連打約 50 次會被證交所擋
  /// （2026-07-16）。測試注入 `Duration.zero`。
  static const int basePriceCallDelayMs = 1000;

  /// 修復工具（`tool/backfill_base_prices.dart`）判「那一天做過沒」的門檻：該日
  /// 上市列有平盤價的比例達此值才算做過。不用「有任何一列」——上櫃那一輪會把
  /// 平盤價寫進主檔已轉上市的轉市場列（8908 型），一列就讓那天被當成做過、
  /// 永遠漏修。副本實測套用後覆蓋 1,229/1,230、1,172/1,173，8908 型每天最多
  /// 1 列，門檻不敏感；判錯的方向是「每次都重抓同一天」，看得見。
  static const double basePriceBackfillDoneRatio = 0.5;

  /// 列數未達門檻但達門檻此比例以上時，視為「near miss」升級為 warning
  static const double finalityNearMissWarnRatio = 0.8;

  /// 法人全 0 刪列的安全閥：定案回應明確列出且三法人淨額全 0 的代號比例，
  /// 超過此比例即視為 parser 解析失敗（欄位改版），本輪不刪舊列、只記
  /// warning。106 個交易日實測：上市最高 2.4%，上櫃平均 2.7%、最高 5.5%
  /// （2026-09 量測）。
  static const double institutionalZeroDeleteMaxRatio = 0.1;

  /// 修復工具（`tool/refetch_market_days.dart`）逐日呼叫間隔（毫秒）
  ///
  /// 修復工具是人工一次性執行、範圍可能橫跨數月，比每輪自動重抓用的
  /// [finalityRefetchCallDelayMs] 更保守，降低大範圍重抓觸發限流的風險。
  static const int repairToolCallDelayMs = 3000;

  /// 除權除息呼叫間隔（毫秒）：本月同步的每次明細（TWSE TWT49UDetail）、
  /// 歷史回補的每次列表與明細，呼叫前都等這麼久
  ///
  /// 保守值，不是量測出的安全上限：已知 0.5 秒間隔連打約 50 次會觸發
  /// TWSE 反爬限流（`MarketIndexSyncer` 回補的 2026-07-16 活體驗證）；每輪
  /// 自動重抓的 [finalityRefetchCallDelayMs]（1 秒）2026-09-29 前尚未在
  /// 交易日實際跑過。
  static const int dividendCallDelayMs = 2000;

  /// 除權除息（更新步驟 6.6）每輪呼叫上限：本月同步與歷史回補合計，列表
  /// 與明細都算。回補只用本月同步剩下的份額。
  ///
  /// 以 [dividendCallDelayMs] 間隔計，每輪最多多花約 1 分鐘（2026-09
  /// 交易日更新本身約 30–140 秒）。沒查完的下一輪接續。
  static const int dividendSyncMaxCallsPerRun = 30;

  /// 每日除權除息同步往前涵蓋的天數：範圍取「本月初」與「今天往前這麼多
  /// 天」較早者，月初幾天仍涵蓋上個月底。列表不論範圍長短都只打 1 次。
  static const int dividendSyncOverlapDays = 7;

  /// 除權除息歷史回補的深度：今年往前這麼多個完整年度的 1 月起。個股頁
  /// 股利表的年數直接用這個值（`DividendSummary`：更早的年度沒有回補，列出
  /// 也只會是建置中），其他讀取端最多用 2–3 年。
  static const int dividendBackfillYears = 5;

  /// 某市場在市主檔少於此檔數時，該市場本輪不回補：主檔空或殘缺（新裝機、
  /// 主檔同步失敗）會讓每個月都「完成並略過全部代號」，白打列表。2026-12
  /// 在市（含 ETF）：上市約 1,250、上櫃約 920 檔。
  static const int dividendBackfillMinActiveStocksPerMarket = 500;

  /// 同一（市場, 月）失敗達此次數後進入退避：前兩次失敗下一輪就重試，
  /// 容忍暫時性錯誤。
  static const int dividendBackfillBackoffAfterFailures = 3;

  /// 退避期間（天）：壞掉的月份每 7 天才重試一次，不每輪吃預算。
  static const int dividendBackfillRetryIntervalDays = 7;

  /// 回補斷路器：同一輪、同一市場連續這麼多次一般失敗（列表或明細）就停掉
  /// 該市場，端點整批改版時每輪只白打這幾次；任何一次成功就歸零。修復工具
  /// 逐月呼叫回補，計數跨月累計（`DividendBackfillBreaker`），被停掉的市場在
  /// 之後的月份也不再處理。
  static const int dividendBackfillMaxConsecutiveFailures = 3;

  // ==================================================
  // 指數深度回補（解鎖大盤位階 MA60 長窗深度）
  //
  // MarketIndexSyncer 每日主同步只寫入當日資料；DB 清空後僅剩近期 API
  // 回應窗（實測 ~42 天），不足大盤位階 MA60 所需的 60 個交易日，更遠低於
  // 「52 週」深度目標（~250 交易日）。深度回補從既有最早一筆資料往回走，
  // 逐日呼叫 TWSE MI_INDEX（含 date 參數，2026-07-12 活體驗證支援歷史
  // 日期）分批補齊。僅 TWSE：TPEx 櫃買指數 OpenAPI 不支援 date 參數、
  // 無法逐日回補歷史（見 MarketIndexSyncer class doc）。
  // ==================================================

  /// 指數深度回補：單次更新最多回補幾個交易日
  ///
  /// 曾一次回補 200 天觸發 TWSE 反爬限流（redirect loop）中止同步、已回退
  /// （見 [MarketIndexSyncer] class doc）。分批 60 天/次，多輪逐步收斂：
  /// 由 fresh DB 的 ~42 天回補到 [indexBackfillTargetCalendarDays]
  /// （~250 交易日）約需 4-5 次每日同步；越過 MA60 所需的 60 個交易日
  /// 則僅需 1 次即可解鎖大盤位階。
  static const int indexBackfillMaxDaysPerRun = 60;

  /// 指數深度回補目標深度（日曆天）
  ///
  /// ~370 日曆天涵蓋約 250 個交易日（52 週），與 `AlertParams.week52LookbackDays`
  /// 的日曆/交易日換算慣例一致。
  static const int indexBackfillTargetCalendarDays = 370;

  /// 櫃買指數一個月最多缺幾個交易日而不重抓那個月
  ///
  /// 日曆漏標的休市日（颱風停市）來源沒有資料，永遠算缺；不容忍的話每輪都會
  /// 重抓那個月。
  static const int tpexIndexMonthMaxMissingDays = 2;

  // ==================================================
  // 一次抓完（HistoryCatchUp）
  // ==================================================

  /// 補了幾個（日, 市場）先評分一次：加上第一次更新的約 16 天超過 60 個
  /// 交易日，回檔規則要用的季線才算得出來
  static const int historyCatchUpFirstScoreCalls = 100;

  /// 還缺幾個（市場, 月）的除權息才值得連續補。每個月初本來就會多出兩個，
  /// 每日更新自己補得完。
  static const int historyCatchUpMinDividendUnits = 12;

  /// 連續回補大盤指數的請求間隔（毫秒）。每日更新那種間隔連打 200 天會被
  /// 證交所擋（見 [indexBackfillMaxDaysPerRun]）。
  static const int historyCatchUpIndexDelayMs = 1000;

  /// 來源擋住、連不上或出錯時，隔幾分鐘再接著補
  static const int historyCatchUpRetryMinutes = 5;

  /// 連續幾次什麼都沒補到就不再自動重試，等下一次更新、換網路或使用者再試一次
  static const int historyCatchUpMaxStuckRuns = 3;

  // ==================================================
  // 排程設定
  // ==================================================

  /// 台股收盤時間（時）
  static const int marketCloseHour = 15;

  /// 台股收盤時間（分）
  static const int marketCloseMinute = 0;

  /// 背景更新重試延遲（分鐘）
  static const int backoffDelayMinutes = 15;

  // ==================================================
  // 資料處理設定
  // ==================================================

  /// 民國年轉換偏移量（民國元年 = 西元 1912 年，偏移量 = 1911）
  static const int rocYearOffset = 1911;

  /// 合理西元年下限（日期解析防護）
  ///
  /// 台股集中市場 1962 年開業，2000 為保守下限。早於此年的日期視為解析錯誤
  /// （曾出現 `0000-12-18` 等髒資料），由 [TwParseUtils.parseAdDate] 與
  /// [MarketIndexSyncer] 的寫入防護拒絕。
  static const int minSaneAdYear = 2000;

  /// 寫入日期與請求日期容許的最大偏移天數（指數同步防護）
  ///
  /// TWSE API 偶爾回傳與請求日期無關的髒日期（例如固定 `12-18`）。同步當日
  /// 資料時，若解析出的日期與請求日期相差超過此天數即視為異常並跳過。
  static const int marketIndexDateDriftToleranceDays = 7;

  /// 法人資料「日常更新」的回補天數（涵蓋分析所需的 ~10 天回溯）
  static const int institutionalDailyBackfillDays = 15;

  /// 法人資料「強制同步」的回補天數（calendar，~62 個交易日）
  ///
  /// 強制同步把回補窗拉深以補足下游信號所需的歷史深度：institutionalSurge
  /// baseline（60 日）、自營/外資 streak 深度、情緒法人 Z-score 視窗
  /// （10 日）。已完整的天由 per-day 檢查跳過（非破壞式、中斷可續傳）；
  /// 全缺時以 1 秒/交易日節流，~62 個交易日約 2-3 分鐘。
  static const int institutionalForceBackfillDays = 90;

  /// 新聞內容最大長度（超過截斷以節省儲存空間）
  static const int newsContentMaxLength = 500;

  // ==================================================
  // UI 訊息顯示時間
  // ==================================================

  /// 長訊息顯示時間（秒）- 用於成功訊息
  static const int longMessageDurationSec = 3;

  /// 短訊息顯示時間（秒）- 用於狀態更新
  static const int shortMessageDurationSec = 2;

  /// 提醒對話框顯示時間（秒）
  static const int alertDialogDurationSec = 4;

  // ==================================================
  // 重新整理設定
  // ==================================================

  /// 下拉重新整理超時（秒）
  static const int refreshTimeoutSec = 30;

  /// 大盤總覽載入超時（秒）
  ///
  /// 超過此時間後先顯示 DB 快取資料，API 回應後再更新。
  static const int marketOverviewLoadTimeoutSec = 20;

  /// 更新操作超時（分鐘）
  static const int updateTimeoutMin = 60;

  /// Provider keepAlive 持續時間（分鐘）
  static const int keepAliveMin = 3;
}

/// 資料庫設定常數
abstract final class DatabaseConfig {
  /// App 結束前等資料庫關好的上限。平常幾毫秒就關好；剛開 App 時一次排進
  /// 一百多個查詢，要等排在前面的跑完，用近 1 GB 的資料庫量到最長 6 秒多
  static const Duration exitShutdownTimeout = Duration(seconds: 15);
}

/// 快取設定常數
abstract final class CacheConfig {
  /// 批次查詢快取最大容量
  static const int batchQueryMaxSize = 50;

  /// 批次查詢快取 TTL（秒）
  static const int batchQueryTtlSec = 30;

  /// TWSE/TPEX market client response 快取最大容量
  static const int marketClientCacheMaxSize = 20;

  /// TWSE/TPEX market client 快取 TTL（分鐘）
  static const int marketClientCacheTtlMin = 30;
}
