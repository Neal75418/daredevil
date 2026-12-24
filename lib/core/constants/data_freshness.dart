/// 資料新鮮度判斷參數
///
/// 集中管理 Repository 層使用的批次資料快取門檻、
/// 時效性判斷天數和回溯緩衝天數。
abstract final class DataFreshness {
  /// 歷史回補退避:app_settings key,值為 JSON {symbol: 'yyyy-MM-dd'}
  /// (最後一次「成功抓取但覆蓋無成長」的日期)。
  ///
  /// 動機(2026-08-14,8291 尚茂實錄):窗內交易密度天生低於
  /// minAcceptableDataRatio 的股票,FinMind 已無更多資料仍每天被重打
  /// (2026-07-27 起每天白燒 1 個配額)。「count 比對」式標記會被滑動
  /// 窗的 ±1 抖動打穿,故用時間退避:期內跳過、期滿重試一次(新上市
  /// 補檔或除牌復牌時自癒),浪費有上界=1 次/退避期。
  static const String historicalBackfillBackoffKey =
      'historical_backfill_backoff_v1';

  /// 退避天數:30 天重試一次的浪費(1 次呼叫)可忽略,而真有新資料時
  /// 最多晚 30 天補上——歷史資料的時效壓力本來就低。
  static const int historicalBackfillBackoffDays = 30;

  /// TDCC 股權分散表的公布週期（日曆天）。最新一期未滿這個天數就不重抓。
  static const int tdccIssueIntervalDays = 7;

  /// 財報申報期限後幾天，還缺那一季才算來源有問題：財務比較網站比公開資訊
  /// 觀測站晚一天，期限遇到假日會順延。
  static const int financialReportGraceDays = 7;

  /// 交易日幾點起，當天收盤資料「應該已在」（台灣時間，時）。
  ///
  /// launchd 排程 15:30 更新、實測約 1 分鐘完成（2026-09 日誌 52–93s）；
  /// 取 16 點留餘裕，避免排程剛跑完前就被提示「資料落後」。
  static const int dailyDataReadyHour = 16;

  // ==================================================
  // 批次資料快取門檻
  // ==================================================

  /// 上市（TWSE）批次資料新鮮度門檻
  ///
  /// 若該日期已有超過此數量的資料，則跳過 API 呼叫。
  static const int twseBatchThreshold = 100;

  /// 全市場批次資料新鮮度門檻
  ///
  /// 上市 + 上櫃約 1800+ 家，用 1500 作為快取判斷門檻。
  static const int fullMarketThreshold = 1500;

  /// 營收資料快取門檻
  ///
  /// 全市場通常有 ~1800+ 檔股票，超過此數量視為該月已有資料。
  static const int revenueRecordThreshold = 1000;

  // ==================================================
  // 時效性判斷
  // ==================================================

  /// 上櫃估值資料新鮮天數
  ///
  /// 3 天內視為新鮮，不需重複同步。
  static const int otcValuationFreshDays = 3;

  /// 每月最少交易日數
  ///
  /// 少於此數量表示該月資料不完整，需要重新同步。
  static const int minTradingDaysPerMonth = 10;

  // ==================================================
  // 回溯緩衝天數
  // ==================================================

  /// 當沖資料回溯緩衝天數
  static const int dayTradingBufferDays = 10;

  /// 融資融券資料回溯緩衝天數
  static const int marginTradingBufferDays = 10;

  /// 董監持股預設回溯月數
  static const int insiderDefaultMonths = 12;

  /// 董監持股近期查詢月數
  static const int insiderRecentMonths = 6;

  // ==================================================
  // 當沖比例顯示門檻
  // ==================================================

  /// 高當沖比例「診斷日誌」門檻（%）——僅供 extended_market_rules 的
  /// debug log 閘門用；真正的規則判定門檻是
  /// `InstitutionalParams.dayTradingHighThreshold`（50），別混用。
  static const double dayTradingHighRatio = 30.0;

  /// 高當沖比例顯示門檻（%）— 用於日誌統計
  static const double dayTradingHighDisplayRatio = 60.0;

  /// 極高當沖比例顯示門檻（%）— 用於日誌統計
  static const double dayTradingExtremeDisplayRatio = 70.0;

  /// 當沖比例驗證上限（%）
  static const double dayTradingMaxValidRatio = 100.0;

  // ==================================================
  // App Lifecycle
  // ==================================================

  /// App 回到前景後，超過此時間（分鐘）視為資料過期，自動重新載入
  static const int appStaleThresholdMinutes = 30;

  /// 桌面結束 App（Cmd+Q）時配額落盤的等待上限（秒）。engine 等回覆才結束，
  /// 落盤萬一卡住也不能讓結束 App 沒反應。
  static const int exitFlushTimeoutSec = 2;

  /// 冷啟動自動更新的**重試節流**（分鐘）：距上次「嘗試」（不分成功與否）
  /// 未滿此時間就不再觸發
  ///
  /// 與「資料夠不夠新」（資料日是否落後交易日）是兩個不同問題，必須分開判斷：
  /// 本常數只問「是不是在狂打 API」→ 看上次**嘗試**（不分成功與否）。
  /// 不節流的話，資料抓不到時（例如來源尚未公布）每開一次 app 就打一次 API。
  static const int coldStartRetryThrottleMinutes = 60;

  /// 孤兒 RUNNING run 的收斂門檻:`started_at` 超過此時長的 RUNNING 才視為
  /// 孤兒(app 被殺/崩潰遺留),由 DB beforeOpen 收斂成 FAILED。單輪更新
  /// 正常 2-5 分鐘、極端回補 <30 分鐘,2 小時保守涵蓋。**必須有 age
  /// cutoff**:macOS CLI(tool/daily_update.dart,launchd 排程)與 GUI 共用
  /// 同一份 DB 各開獨立連線,CLI 的 beforeOpen 無條件清 RUNNING 會誤殺
  /// GUI 正在進行的 run;真孤兒通常隔數小時至數天才被下次開啟收斂,
  /// 門檻不影響收斂效果。
  static const orphanRunningCutoff = Duration(hours: 2);

  /// 提醒認領的租約時效(2026-08-08 五次審查 I-1)。
  ///
  /// 認領(寫 `triggeredAt`)之後、消費或釋放之前 process 若被殺/斷電,
  /// 該筆會卡在 `(isActive=true, triggeredAt≠null)`:盤中路徑因
  /// `triggeredAt != null` 跳過、收盤路徑再認領也拿不到,**兩條都撿不
  /// 到**,而 UI 的開關還顯示 ON(看起來仍在盯盤)。與 update_run 的
  /// 孤兒 RUNNING 是同一個形狀,解法照抄:超過時效就回收成待監控。
  ///
  /// 15 分鐘:盤中輪詢是 5 分鐘一輪,留三輪餘裕;**必須有 cutoff**,
  /// 否則會誤殺另一個 process 正在處理中的認領。
  static const alertClaimLease = Duration(minutes: 15);

  /// 股票清單初始化最低股票數
  ///
  /// 低於此數量表示股票清單尚未完整初始化，需要從 TWSE/TPEx 同步。
  static const int minInitialStockCount = 500;

  /// 不在官方名冊上的公司，超過這麼久沒有行情就停用
  ///
  /// 名冊會晚幾天才收錄新股，那段期間它每天都有行情。
  static const Duration companyDelistedAfter = Duration(days: 7);

  /// ETF 超過這麼久沒有行情就停用
  ///
  /// 官方公司名冊沒有 ETF，只能從行情判斷下市。2025-06～2026-12 仍在交易的
  /// ETF 最長中斷 12 天（春節）。停用後只要再有行情，每日行情寫入時就會恢復。
  static const Duration etfDelistedAfter = Duration(days: 30);

  // ==================================================
  // 歷史價格資料估算
  // ==================================================

  /// 交易日佔日曆天的比例（台股約 71%）
  ///
  /// 用於由上市天數估算預期應有的交易日筆數。
  static const double tradingDayRatio = 0.71;

  /// 歷史資料可接受比例
  ///
  /// 實際資料達預期交易日的 50% 即視為足夠，不需重複同步。
  static const double minAcceptableDataRatio = 0.5;

  /// 某市場某日的法人列數達到「同一天有價格的檔數 × 此比例」才算到了
  ///
  /// 2026-07-15～12-23 每個交易日的最低比例：上市 0.95、上櫃 0.79。還沒
  /// 到的那天是 0，上櫃轉上市當天也只多一檔，離門檻都很遠。
  static const double institutionalArrivedMinRatio = 0.5;

  // `historicalPartialSyncMonths`（早期固定 4）已於 2026-06 移除：partial 場景
  // 的 API 呼叫數實際取決於 cached 資料的月份分佈，由 estimator 動態計算，
  // 而非靠單一常數估算。詳見 `HistoricalPriceSyncer._estimateAvgMonthsNeeded`。

  // ==================================================
  // 法人資料估算
  // ==================================================

  /// 每個交易日的法人資料估計筆數（上市 + 上櫃約 1000 檔）
  ///
  /// 用於由同步天數估算已處理的資料量。
  static const int estimatedDailyInstitutionalRecords = 1000;

  /// 法人資料口徑版本（來源 + 欄位語意）
  ///
  /// 與 app_settings 的 `institutional_data_version` 比對，不符即一次性
  /// 清空重建（[InstitutionalRepository.ensureDataVersion]）。日後若更換
  /// 資料來源或欄位口徑（如 dealer_self_net 計算方式），bump 此值即可
  /// 觸發遷移——這取代了原本 force 同步每次 clearAllData 的破壞式全清
  /// （中斷會留下殘缺深度，且日常 15 天回補補不回 62 天）。
  static const String institutionalDataVersion = 'twse-batch-1';

  // ==================================================
  // 篩選器查詢回溯天數
  // ==================================================

  // ==================================================
  // 籌碼資料載入回溯天數
  // ==================================================

  /// 籌碼 API 查詢回溯天數（融資融券、法人）
  static const int chipDataLookbackDays = 20;

  /// 籌碼短期資料回溯天數（當沖 DB 查詢）
  static const int chipTradingLookbackDays = 15;

  /// 融資融券 DB 查詢回溯天數。
  ///
  /// 融資扣分需完整 5 日增幅（6 列，見 ChipScoringParams.marginIncreasePctThreshold），
  /// 窗口要跨得過春節長假。以 2025-06～2026-09 交易日、每個日曆日開 App 計，
  /// 並照 loader 實際切法（起點帶當下時刻、起點當天的列被排除；當日融資晚上
  /// 才同步、不計入），最少列數：15 天 3 列、21 天 6 列、22 天 7 列（最差都在
  /// 2026 春節期間到節後）。取 22 天多留 1 列，容許窗內缺一天資料。
  ///
  /// 個股頁融資圖表固定顯示最近 10 列，不受此值影響。
  static const int chipMarginLookbackDays = 22;

  /// 籌碼持股比例回溯天數（外資持股 DB 查詢）
  static const int chipShareholdingLookbackDays = 90;

  // ==================================================
  // 估值資料查詢回溯天數（詳細頁面）
  // ==================================================

  /// 個股詳細頁估值 DB 查詢回溯天數
  static const int valuationDbLookbackDays = 30;

  /// 個股詳細頁估值 API fallback 查詢回溯天數
  static const int valuationApiLookbackDays = 5;

  // ==================================================
  // 新聞資料保留天數
  // ==================================================

  /// 舊新聞清理保留天數
  static const int newsRetentionDays = 30;

  // ==================================================
  // 當沖資料查詢回溯天數
  // ==================================================

  /// 當沖資料回溯查詢天數（無目標日期資料時的 fallback 窗口）
  static const int dayTradingFallbackDays = 5;

  // ==================================================
  // 月營收顯示月數
  // ==================================================

  /// 比較頁面與批次載入的月營收顯示月數
  static const int revenueDisplayMonths = 6;

  // ==================================================
  // 含息報酬指數查詢回溯天數
  // ==================================================

  /// 含息報酬指數每輪往前抓幾個日曆天（證交所一次給一整個月，實際抓涵蓋到
  /// 的每個月）
  ///
  /// 等於股息貢獻徽章讀的範圍：`getIndexHistoryBatch(days: 30)` 另加 10 天。
  static const int totalReturnIndexLookbackDays = 40;

  // ==================================================
  // 大盤位階歷史查詢回溯天數
  // ==================================================

  /// 大盤位階（均線乖離）歷史查詢回溯天數（日曆天）
  ///
  /// MA60 至少需 60 個交易日；台股交易日約佔日曆天 71%，120 日曆天約
  /// 涵蓋 85 個交易日，足以計算 MA60 並留有緩衝。與走勢圖的 30 點窗口
  /// 分離載入，避免拉長 sparkline。
  static const int marketStageHistoryLookbackDays = 120;

  // ==================================================
  // 當沖資料刪除視窗（UTC 偏移補償）
  //
  // 寫入日 X 前先刪 [X−before, X+after]（含端點），清理歷史上 UTC/本地
  // 時間不一致造成的同日變體時間戳。
  //
  // ⚠️ 不變式：before 與 after 都必須 < 24——資料列存於本地午夜，窗一旦
  // 碰到 X±1 的午夜就會把**鄰日整天刪光**。每日路徑只寫「今天」（隔天必
  // 為空）故無症狀；缺漏日回補寫歷史日時，鄰日通常有完整資料，after=36
  // 曾使回補每補一天就毀掉後一天，缺漏沿日曆往前遷移、永不收斂
  // （2026-07-14 實戰事故）。
  // ==================================================

  /// 當沖資料刪除視窗前緣（小時）— 涵蓋 UTC 偏移
  static const int dayTradingDeleteWindowBeforeHours = 12;

  /// 當沖資料刪除視窗後緣（小時）— 涵蓋 UTC 偏移
  static const int dayTradingDeleteWindowAfterHours = 12;

  // ==================================================
  // 日曆事件預覽
  // ==================================================

  /// 日曆頁面「近期事件」預覽天數
  static const int upcomingEventsDays = 14;

  // ==================================================
  // 警示資料新鮮度
  // ==================================================

  /// 警示資料同步新鮮度門檻（小時）
  ///
  /// 最近一次同步距今不超過此時間，則跳過重新同步。
  static const int warningSyncFreshnessHours = 6;

  // ==================================================
  // 警示價格歷史
  // ==================================================

  /// 價格警示觸發判定的歷史價格回溯天數
  static const int alertPriceHistoryDays = 2;

  // ==================================================
  // 資料修復
  // ==================================================

  /// 內部人轉讓解析改以「預定轉讓總股數」為準的生效日（見
  /// `TpexInsiderTransfer`）。申報日在此日前的「兩種方式擠在同一格」列（舊規則寫入）股數不可信
  /// （被接成一個大數或解析失敗成 0），同步時清除；申報日在此日後的
  /// 同類列以總股數寫入、是對的，不能一起刪。
  static final DateTime insiderMultiMethodLegacyCutoff = DateTime(2026, 9, 26);
}
