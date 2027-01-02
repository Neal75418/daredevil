# Daredevil

收盤後把上市、上櫃股票掃一遍，列出今天有異常的，並寫明是哪裡異常。

[![CI](https://github.com/Neal75418/daredevil/actions/workflows/flutter.yml/badge.svg)](https://github.com/Neal75418/daredevil/actions/workflows/flutter.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

| 今日訊號 | 個股的規則摘要 | K 線與指標 | 大盤熱力圖 |
|:--:|:--:|:--:|:--:|
| <img src="docs/images/today.png" width="200" alt="今日訊號：大盤摘要，以及強勢觀察清單，每檔列出觸發的規則"> | <img src="docs/images/stock.png" width="200" alt="個股頁：趨勢、支撐，以及規則摘要卡"> | <img src="docs/images/chart.png" width="200" alt="個股頁的 K 線圖、均線與成交量"> | <img src="docs/images/heatmap.png" width="200" alt="市值前 30 檔的熱力圖，紅漲綠跌"> |

<sub>畫面是開發中的版本、2026-12-29 收盤的資料，自選股與持股是示範用的。圖上的大盤熱力圖和收盤摘要，要等下一版安裝檔才有。</sub>

## 每天收盤後可以看什麼

**今天哪些股票有動靜。** App 用 70 條規則檢查價格、成交量、法人、董監、營收與財報，把剛轉強、正強勢、拉回中的股票分成三張清單：

| 清單 | 收哪些股票 |
|:--|:--|
| 起漲候選 | 在上升趨勢裡、離均線不遠，剛出現轉強訊號 |
| 強勢觀察 | 已經在強勢段，看動能能不能延續 |
| 回檔觀察 | 強勢股拉回均線附近，趨勢還沒破壞 |

每張最多 30 檔，不含 ETF 和處置股。成交太冷清的股票（當天成交金額，或近 20 日的中位數，不到 3,000 萬元）不檢查，加入自選的例外。跌破支撐、法人賣超這類警訊不進清單，在個股頁和掃描頁看。

**一檔股票為什麼被列出來。** 個股頁把主要的規則寫成句子，多半附上數字，例如「近 5 日價格上漲但量能較 5 日均量萎縮 55%」。最主要的那條規則，下面會列出它過去的命中率和平均報酬，成績差的照樣寫出來；命中指之後 5 個交易日漲 1.5% 以上。往下還有 K 線、法人與籌碼、董監持股、營收、財報和新聞。

**大盤和族群怎麼走。** 漲跌家數、熱力圖、族群排行、法人與融券排行，以及整個市場的月營收和季報。

**自己的股票有什麼事。** 自選股、持股損益與報酬率、收盤摘要、到價和條件提醒、除權息等事件的行事曆。

它不會告訴你該買還是該賣，分數也不是漲跌預測。

## 下載

**Android**：到 [Releases](https://github.com/Neal75418/daredevil/releases/latest) 下載 `.apk`，在手機上打開安裝；系統會先請你允許「安裝未知來源的應用程式」。沒有上架 Google Play 和 App Store。iPhone 和 Mac 要自己從原始碼建置，見[開發](#開發)。

目前的安裝檔是 v0.7.0（2026 年 9 月），比這份說明舊：畫面上沒有盤中報價、大盤熱力圖和收盤摘要，也還會用到 FinMind 的資料；過去的資料不會一次補齊，要多更新幾次才會齊。其他差別列在 [CHANGELOG](CHANGELOG.md) 的 Unreleased。

**第一次打開**

1. 看完並同意免責聲明後會開始抓資料，需要幾分鐘。這時只有最近三週左右的行情，多數股票還判斷不出訊號（至少要 21 個交易日）。
2. 接著會自動把過去的資料往回補，今日頁會顯示補到哪一天、還要多久。全部補完約一小時、下載約 150 MB。前幾分鐘補到夠算季線的行情，訊號就會開始出現；約半小時後，52 週新高這類要用到一整年資料的才算得出來。
3. 補的時候照常使用，也可以按暫停；關掉 App 不會白抓，下次打開接著補。手機要讓 App 開著，切走會先停；用行動網路時會先問你，接上 Wi-Fi 才自己開始。

## 使用前要知道的

- **盤後用的**。盤中看得到報價，但訊號只在收盤更新後計算。
- **資料分批公布**。價格收盤後就有，上市的法人買賣超要到傍晚，融資融券要到晚上九點以後；還沒到的，畫面上會標明資料是哪一天的。
- **怎麼更新**。打開 App 時，資料落後就會自動更新。手機可以在設定打開「每日自動更新」，收盤後在背景跑。
- **提醒要開著 App 才會通知**。到價的盤中約每 5 分鐘查一次，其他條件在收盤後更新時查。Mac 要另外裝排程（`ops/launchd/install.sh`），兩種都由排程檢查、通知，不用開著 App。
- **有些東西要從安裝那天開始累積**。集保股權分散與董監持股，官方只提供最新一期；規則的命中率用你裝置上的訊號算，至少一週多才會出現。
- **不用註冊**。沒有帳號，也沒有伺服器；自選股、持股和計算都在你的裝置上，資料由 App 直接向下列公開來源抓。
- **另外兩種連線**。App 每天從 jsDelivr 檢查一次這個專案的規則分數檔有沒有新版。Releases 的安裝檔在你同意免責聲明後，從下次開啟起會把錯誤報告、每次開啟的紀錄和一部分效能紀錄送到 Sentry；自己建置的不會，除非你填了 Sentry 的 DSN。

## 資料來源

| 資料 | 來源 | 多久更新 |
|:--|:--|:--|
| 每日行情、大盤指數 | 證交所、櫃買中心 | 每個交易日 |
| 法人買賣超、融資融券、當沖、外資持股 | 證交所、櫃買中心（上櫃 ETF 的外資持股來自公開資訊觀測站） | 每個交易日 |
| 本益比、月營收、財報、股利 | 證交所、櫃買中心、公開資訊觀測站 | 官方公布後 |
| 董監持股 | 證交所、櫃買中心 | 每月 |
| 股權分散表 | 集保結算所 | 每週 |
| 盤中報價 | 證交所基本市況報導 | App 開著時約每 15 秒，股票多時會拉長 |
| 新聞 | 各家財經媒體的 RSS；自選與持股另外抓證交所的重大訊息 | 每次更新時 |

---

## 開發

需要 Flutter 3.38.7 以上（內附 Dart 3.10.7）。

```bash
git clone https://github.com/Neal75418/daredevil.git
cd daredevil
flutter pub get
flutter run
```

各平台的正式建置與簽署見 [RELEASE.md](RELEASE.md)。

```bash
flutter analyze   # 靜態分析（全專案、info 也擋；同 pre-commit hook 與 CI）
dart format .     # 格式化程式碼
```

主要套件：Riverpod（狀態）、Drift（SQLite）、Dio（網路）、GoRouter（路由）、fl_chart 與 k_chart_plus（圖表）、Sentry（當機回報，建置時有給 DSN 才啟用）。

### 規則

70 條規則的觸發條件見 [docs/RULE_ENGINE.md](docs/RULE_ENGINE.md)，分數怎麼用歷史資料校準見 [docs/CALIBRATION.md](docs/CALIBRATION.md)。可調的參數集中在 `lib/core/constants/rule_params_*.dart`。

### 資料流

簡化圖：省略 Presentation 直接讀 DAO／API client 的路徑（這類路徑不少，Provider 常繞過 Repository 直接打 DAO）。

```mermaid
flowchart LR
    subgraph EXT["外部資料源"]
        API["TWSE · TPEx<br/>TDCC · MOPS"]
        RSS["RSS 新聞"]
    end

    subgraph DATA["Data Layer"]
        CLI["API Clients"]
        REPO["Repositories"]
        DB[("SQLite")]
    end

    subgraph DOM["Domain Layer"]
        ANA["Analysis / Scoring"]
        RULE["Rule Engine"]
    end

    subgraph PRES["Presentation"]
        PROV["Riverpod Providers"]
        UI["Screens"]
    end

    API --> CLI
    RSS --> CLI
    CLI --> REPO --> DB
    DB --> ANA --> RULE
    RULE -->|訊號寫回| DB
    DB --> PROV --> UI

    classDef ext fill:#F59E0B,stroke:#78350F,stroke-width:2px,color:#FFFFFF
    classDef data fill:#8B5CF6,stroke:#4C1D95,stroke-width:2px,color:#FFFFFF
    classDef dom fill:#10B981,stroke:#065F46,stroke-width:2px,color:#FFFFFF
    classDef pres fill:#4F46E5,stroke:#312E81,stroke-width:2px,color:#FFFFFF

    class API,RSS ext
    class CLI,REPO,DB data
    class ANA,RULE dom
    class PROV,UI pres
```

### 目錄結構

```
lib/
├── core/
│   ├── constants/       # RuleParams (8 param 檔) + 閾值 / 設定常數
│   ├── exceptions/      # AppException sealed hierarchy
│   ├── services/        # NotificationService
│   ├── theme/           # AppTheme, DesignTokens, IndicatorColors
│   └── utils/           # Logger, TaiwanCalendar, DateContext, RequestDeduplicator, LruCache
├── data/
│   ├── database/        # Drift SQLite (tables + DAOs) + CacheWarmup
│   ├── remote/          # TWSE, TPEX, TDCC, MOPS, 盤中報價, RSS clients
│   ├── repositories/    # Repository 實作 + price source / filter helpers
│   └── models/          # API DTOs（JSON serialization）
├── domain/
│   ├── models/          # Domain 模型
│   ├── repositories/    # 抽象介面
│   └── services/
│       ├── rules/       # 規則引擎（權威數字見 RuleRegistry.defaultRules）
│       ├── update/      # syncers + helpers（coordinator UpdateService 在上一層 services/）
│       ├── analysis/    # 分析子服務
│       └── ...          # Scoring / Screening / RuleAccuracy 等服務
└── presentation/
    ├── providers/       # Riverpod Notifiers / Loaders / State
    ├── screens/         # 各功能頁面
    ├── mappers/         # DTO → UI model 轉換
    └── widgets/         # 共用 UI 元件
```

### 測試

測試數量與覆蓋率以 [CI](https://github.com/Neal75418/daredevil/actions/workflows/flutter.yml) 與
[Codecov](https://codecov.io/gh/Neal75418/daredevil) 為準；各層覆蓋率目標見
[CLAUDE.md](CLAUDE.md) 的「測試」章節。

```bash
flutter test                       # 全部
flutter test --coverage            # 含覆蓋率報告
flutter test test/domain/services/ # 特定目錄
scripts/flutter_test_ramdisk.sh    # 同 flutter test（參數照傳），macOS 上暫存檔改寫記憶體磁碟；整套測試直接跑會寫上百 GB 到 SSD
scripts/flutter_test_ramdisk_scenarios.py    # 改了上面那支之後跑：中斷、寫滿、清舊磁碟時有沒有留下東西（約一分鐘，macOS；大多用假的磁碟指令）
scripts/test_time_shift.sh 90      # 把 lib／tool 的「現在」往後撥 90 天跑全部，找過了某天才會紅的測試
```

推到 main 或對 main 開 PR 時，CI 除了一般測試，也會撥 +90 天再跑一次同樣的測試（`test (+90 days, …)`
那組 job）。只有那組紅、一般測試那組沒紅，多半代表有測試會在 90 天內開始紅（不一定是該次改動造成的）；
本機 `TZ=UTC scripts/test_time_shift.sh 90 <測試檔>` 重現不出來時，先排除下載失敗或偶發失敗的測試。

### 文件

| 文件                                       | 說明                     |
|:-------------------------------------------|:-------------------------|
| [CLAUDE.md](CLAUDE.md)                     | AI 開發指引              |
| [RELEASE.md](RELEASE.md)                   | 發布建置指南             |
| [CHANGELOG.md](CHANGELOG.md)               | 版本變更紀錄             |
| [docs/RULE_ENGINE.md](docs/RULE_ENGINE.md) | 規則引擎定義 (70 條規則) |
| [docs/CALIBRATION.md](docs/CALIBRATION.md) | 規則分數校準管線         |

---

## 免責聲明

本應用程式僅供資訊參考，不構成任何投資建議。所有資料來源為公開 API，不保證即時性與準確性。投資決策應由使用者自行判斷。

## 授權

[MIT License](LICENSE) © 2026 Neal Chen
