<div align="center">

# Daredevil

**Local-First 盤後台股掃描 App**

收盤後，把整個市場掃一遍，只留下「今天跟平常不一樣的地方」。

_See what changed, without noise._

[![Flutter](https://img.shields.io/badge/Flutter-3.38-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-3.10-0175C2?logo=dart&logoColor=white)](https://dart.dev)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![CI](https://github.com/Neal75418/daredevil/actions/workflows/flutter.yml/badge.svg)](https://github.com/Neal75418/daredevil/actions/workflows/flutter.yml)
[![codecov](https://codecov.io/gh/Neal75418/daredevil/branch/main/graph/badge.svg)](https://codecov.io/gh/Neal75418/daredevil)

</div>

---

## 核心理念

> 收盤後自動掃描全市場，找出「今天跟平常不一樣」的股票

| 原則          | 說明                             | 優勢               |
|:--------------|:---------------------------------|:-------------------|
| **On-Device** | 所有運算在裝置端完成             | 隱私保護、離線可用 |
| **零成本**    | 免費公開 API + 本地 SQLite       | 無月費、無訂閱     |
| **盤後批次**  | 收盤後一次更新                   | 省電、省流量       |
| **異常提示**  | 只說「發生什麼」不說「該怎麼做」 | 客觀、不帶立場     |

---

## 功能

| 頁面                   | 功能                                                    |
|:-----------------------|:--------------------------------------------------------|
| **Today**              | 市場摘要 + 三模式選股（起漲候選 / 強勢觀察 / 回檔觀察） |
| **Close Summary**      | 收盤摘要：一頁看完持股與自選股當天的事件（入口在 Today）  |
| **Market**             | 大盤總覽 + 大盤熱力圖（市值前 30 檔、市值面積、漲跌配色） |
| **Scan**               | 上市櫃全市場掃描，依評分排序                            |
| **Watchlist**          | 自選清單狀態追蹤 + 無限滾動分頁                         |
| **Stock Detail**       | 頁首：趨勢、關鍵價位、觸發訊號；分頁：技術面、籌碼、董監、基本面、新聞、提醒 |
| **Comparison**         | 多檔股票並列比較                                        |
| **Portfolio**          | 持倉與交易紀錄、損益、日／週／月報酬、年化報酬（以 XIRR 為基礎）；可補記分割／減資 |
| **News**               | 多源 RSS 新聞彙整                                       |
| **Alerts**             | 23 種提醒（價格、成交量、技術指標、基本面、注意／處置股、董監與質押）+ 自選股的均線階梯自動提醒 |
| **Calendar**           | 事件行事曆                                              |
| **Industry**           | 產業概覽                                                |
| **Industry EPS**       | 產業別 EPS 排名                                         |
| **Short Sell Ranking** | 融券排行                                                |
| **Institutional**      | 法人買賣超                                              |
| **Quarterly**          | 季報財務                                                |
| **Revenue**            | 月營收                                                  |
| **Settings**           | 偏好設定                                                |
| **Onboarding**         | 首次使用引導 + 免責聲明同意（既有安裝也會看到一次）     |

---

## 技術棧

| 類別            | 技術                     |
|:----------------|:-------------------------|
| Framework       | Flutter 3.38 + Dart 3.10 |
| State           | Riverpod 3               |
| Database        | Drift (SQLite) 2         |
| Network         | Dio 5                    |
| Navigation      | GoRouter 17              |
| Crash Reporting | Sentry 9                 |
| Charts          | fl_chart + k_chart_plus  |
| Code Gen        | Drift Dev                |
| Testing         | Flutter Test + Mocktail  |
| CI/CD           | GitHub Actions + Codecov |

---

## 資料來源

| 資料     | 來源                                                   | 頻率 |
|:---------|:-------------------------------------------------------|:-----|
| 台股日價 | TWSE / TPEX 官方 API；FinMind 做上櫃個股與櫃買指數的歷史回補 | 每日 |
| 股票清單 | TWSE / TPEX 公司名冊；ETF 由每日行情建檔               | 每週 |
| 法人籌碼 | TWSE T86 / TPEX（免費全市場）                          | 每日 |
| 外資持股 | TWSE / TPEX（免費全市場）；上櫃 ETF 用公開資訊觀測站   | 每日 |
| 基本面   | TWSE / TPEX / 公開資訊觀測站；營收與估值的個股回補用 FinMind | 每日 |
| 集保分布 | TDCC                                                   | 每週 |
| 新聞     | 多源 RSS                                               | 即時 |
| 盤中報價 | TWSE MIS：App 開著時抓畫面上顯示的股票；有還沒觸發的到價提醒（高於／低於）時另查那些股票——App 開著時由 App 查，macOS 另有 launchd 排程（App 關著也跑） | 畫面約 15 秒一輪（股票多時拉長）；到價提醒每 5 分鐘 |

---

## 架構

### 資料流

簡化圖：省略 Presentation 直接讀 DAO／API client 的路徑（這類路徑不少，Provider 常繞過 Repository 直接打 DAO）。

```mermaid
flowchart LR
    subgraph EXT["外部資料源"]
        API["TWSE · TPEx<br/>FinMind · TDCC"]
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
│   ├── remote/          # TWSE, TPEX, FinMind, TDCC, MOPS, 盤中報價, RSS clients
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

---

## 效能設計

- **快取預熱** — App 啟動時預載自選股的分析資料與歷史價格
- **Request Deduplication** — Repository 層合併同時發出的相同 API 呼叫
- **無限滾動分頁** — Watchlist 和 Scan 畫面採用虛擬化列表
- **Isolate 並行運算** — 評分引擎使用 Isolate，typed DTO 序列化通訊
- **資料庫索引** — 依查詢路徑在關鍵表格加複合索引

---

## 推薦系統

70 條異常偵測規則（產生 72 種 reason type），涵蓋技術型態、價量訊號、籌碼面、
基本面、風險警示與強股回檔六大類——各類的規則明細與觸發條件見
[docs/RULE_ENGINE.md](docs/RULE_ENGINE.md)。

- 每日掃描上市 + 上櫃全市場，依「股票在趨勢中的階段」分流到**三個觀察模式**
  （當前可交易檔數隨新股上市／下市浮動，更新日誌的 `CandidateSelector` 會印出實際候選數）
- 卡片顯示最多 **2 條理由**（compact 佈局 1 條，詳情頁 3 條），落庫分數上限 **80 分**
- 可調參數集中於 `lib/core/constants/rule_params_*.dart` 的 typed param classes

---

## 開始使用

### 環境需求

- Flutter 3.38+ / Dart 3.10+
- Android Studio 或 VS Code
- macOS（iOS 開發，選配）

### 安裝與啟動

```bash
git clone https://github.com/Neal75418/daredevil.git
cd daredevil
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter run
```

### 開發指令

```bash
flutter analyze   # 靜態分析（全專案、info 也擋；同 pre-commit hook 與 CI）
dart format .     # 格式化程式碼
```

---

## 測試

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

---

## 文件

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

---

## 授權

[MIT License](LICENSE) © 2026 Neal Chen

---

<div align="center">

**Daredevil** — _See what changed, without noise._

Made with ❤️ for Taiwan Stock Market

</div>
