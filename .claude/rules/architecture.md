---
paths:
  - "lib/core/**"
  - "lib/data/**"
  - "lib/domain/**"
  - "lib/presentation/**"
  - "lib/app/**"
  - "lib/main.dart"
---

# 架構分層

> ⚠️ **這裡畫的是實際的 import 方向，不是理想的 clean architecture。**
> 兩者差很多，而差異本身才是這份文件的價值——照理想圖推論會推錯。

```mermaid
flowchart TB
    Pres["<b>presentation/</b>"]
    Domain["<b>domain/</b>"]
    Data["<b>data/</b>"]
    Core["<b>core/</b>"]

    Pres ==> Core
    Pres ==> Data
    Pres ==> Domain
    Domain ==> Data
    Data -.->|反向| Domain
    Domain ==> Core
    Data ==> Core

    classDef core fill:#8B5CF6,stroke:#4C1D95,stroke-width:2px,color:#FFFFFF
    classDef data fill:#F59E0B,stroke:#78350F,stroke-width:2px,color:#FFFFFF
    classDef dom fill:#10B981,stroke:#065F46,stroke-width:2px,color:#FFFFFF
    classDef pres fill:#4F46E5,stroke:#312E81,stroke-width:2px,color:#FFFFFF

    class Core core
    class Data data
    class Domain dom
    class Pres pres
```

| 層 | 子目錄 |
|:--|:--|
| `core/` | constants · exceptions · utils · extensions · l10n · services · theme |
| `data/` | database · remote · repositories · models · loaders · network |
| `domain/` | models · repositories(介面) · services（含 services/rules 的 **70 rules**、services/update） |
| `presentation/` | providers · screens · widgets · mappers（另有只放 `.gitkeep` 的空目錄 `controllers/`） |

**箭頭＝「A import B」**（標準依賴方向），所以最上層是 presentation、最底層是 core。

> 檔數與每條邊的檔案數會隨檔案增減變動，這裡不記數字。要看當下的數字就重新量（會自動列出所有存在的邊，
> 未來新增的依賴方向也會自己冒出來）：
>
> ```bash
> for a in core data domain presentation; do for b in core data domain presentation; do
>   [ "$a" = "$b" ] && continue
>   n=$(grep -rl "package:daredevil/$b/" lib/$a/ 2>/dev/null | wc -l | tr -d ' ')
>   [ "$n" -gt 0 ] && printf '%s → %s: %s 檔\n' "$a" "$b" "$n"
> done; done
> for l in core data domain presentation; do printf '%-14s %s 檔 / %s 子目錄\n' "$l/" \
>   "$(find lib/$l -name '*.dart' | wc -l | tr -d ' ')" "$(ls -d lib/$l/*/ | wc -l | tr -d ' ')"
> done
> ```

三件會讓人推錯的事：

1. **`presentation` 大量直接 import `data/`**，檔案數跟 import `domain/` 的同一個量級（用上面的指令量）。
   Provider 常繞過 domain 直接打 DAO，甚至直接用 remote client。「UI 只跟 domain 講話」是錯的。
2. **`data` 與 `domain` 互相 import**（兩個方向都有檔案，`data → domain` 那邊少很多），是環不是單向。
3. **`domain/repositories/` 的「介面」沒有隔開 Drift**——大多數檔案直接 import
   `data/database/app_database.dart` 拿 row type（`grep -l app_database lib/domain/repositories/*.dart`）。
   那層抽象邊界實際上不存在。

**唯一真正單向的是 `core/`**：它不 import 上面任何一層（守門：
`test/core/core_layer_purity_test.dart`，含 >30 檔的 sanity floor 防假綠）。跨層共用的
純值物件（如 `chip_strength.dart`）下沉 `core/constants/`，計算邏輯歸 `domain/services/`。

## 三條讀取路徑

UI 的資料**不是只有一條路**。畫成單線會讓人以為改 Repository 就能攔截全部。

```mermaid
flowchart TB
    API["外部 API"] -->|syncer| Repo["Repository"]
    Repo --> DB[("Drift SQLite")]
    DB --> Score["Scoring<br/>Isolate.run()"]
    Score --> DB

    DB -->|① Provider| UI["Widget"]
    DB -->|② DAO 直取| UI
    API -->|③ client 直取| UI
    DB -.->|headless<br/>無 Riverpod| CLI["launchd CLI<br/>WorkManager"]

    classDef ext fill:#F59E0B,stroke:#78350F,stroke-width:2px,color:#FFFFFF
    classDef store fill:#8B5CF6,stroke:#4C1D95,stroke-width:2px,color:#FFFFFF
    classDef dom fill:#10B981,stroke:#065F46,stroke-width:2px,color:#FFFFFF
    classDef pres fill:#4F46E5,stroke:#312E81,stroke-width:2px,color:#FFFFFF

    class API,CLI ext
    class Repo,Score dom
    class DB store
    class UI pres
```

| 路徑 | 說明 |
|:---|:---|
| ① Provider | 標準路徑，但**不是多數** |
| ② DAO 直取 | Provider 繞過 domain 直接讀 DAO（法人排行、融券增加排行、營收總覽、季報總覽等） |
| ③ client 直取 | 大盤總覽、產業 EPS 與盤中報價直接打 remote client，不經 DB（產業 EPS 的股名簡稱另外查 DB） |
| headless | `lib/app/headless_update_runner.dart` **完全不建 Riverpod container**——每日更新的 launchd CLI 與 WorkManager 背景 isolate 的唯一入口（盤中提醒 CLI `tool/intraday_alert_check.dart` 不經它，直接用 `IntradayAlertMonitor`）。收盤後才判的提醒由 CLI 從 `afterUpdate` 接著判（`tool/closing_alert_check.dart`），WorkManager 沒有接、不判 |

**Scoring 在獨立 isolate**（`Isolate.run()`）：static 不跨界，曾造成 AOT CLI 的
規則／評分日誌全部靜默，見 `scoring_isolate.dart` 的註解。
