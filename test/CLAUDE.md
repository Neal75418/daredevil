# 測試慣例（test/）

## 跑測試

- 本機一律用 `scripts/flutter_test_ramdisk.sh [flutter test 的參數…]`，突變迴圈與臨時腳本也是；`scripts/test_time_shift.sh` 在 macOS 已經走它。原因：`flutter test` 替每個測試檔在 `$TMPDIR` 寫約 170 MB 的編譯結果，腳本把 `TMPDIR` 指到記憶體磁碟、跑完卸載。
- 結束碼 75＝記憶體磁碟快寫滿、中途收掉，那次結果不能用（突變腳本不能把它當成「突變被抓到」），用 `FLUTTER_TEST_RAMDISK_MB` 加大再跑。
- 每次執行掛自己的一顆，可以同時跑幾個；每顆一掛上就佔 `FLUTTER_TEST_RAMDISK_MB`（預設 2048）的記憶體，跟用了多少無關，跑完才還。同時跑時用 `-j` 把並行數分掉；只跑幾個檔時可以設小（最小 1024）。
- 改了 `scripts/flutter_test_ramdisk.sh` 之後跑 `scripts/flutter_test_ramdisk_scenarios.py`（約一分鐘；驗中斷、寫滿、清舊磁碟時有沒有留下東西）。大部分情境用假的磁碟指令，真的掛磁碟的只留幾個、一次一個：一直掛、卸會讓系統的磁碟服務與開著的 IDE 不停重掃。加情境時照這個分法；驗改壞的版本加 `--fake-only`。
- 判定通過要看最後一行 `All tests passed!`，不能只看結束碼：`flutter test` 自己收到 SIGTERM 時會以 0 結束。
- 呼叫端設逾時要先送 SIGTERM、等它卸載。`kill -9` 會留下掛著的磁碟與還在跑的測試（磁碟由下一次執行清掉，包含已經卸載、裝置還在的；剛掛上還沒格式化的沒有卷名、不會清，要自己從 `hdiutil info` 找出來 `hdiutil detach`；磁碟不會出現在桌面與 Finder，要看用 `mount`）；Python 的 `subprocess.run(timeout=…)` 逾時送的就是 SIGKILL，改用 `Popen`＋`terminate()`。

## Widget 測試慣例

```dart
import '../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    await setupTestLocalization(); // 使用 .tr() 的 widget 必須呼叫
  });

  void widenViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(5000, 4000);
    addTearDown(() => tester.view.resetPhysicalSize());
  }

  testWidgets('example', (tester) async {
    widenViewport(tester); // 避免 RenderFlex overflow
    await tester.pumpWidget(buildTestApp(MyWidget(), brightness: Brightness.light));
  });
}
```

**注意事項**：
- `SectionHeader` 使用 `flutter_animate`，需 `await tester.pump(const Duration(seconds: 1))` 推進動畫
- `buildTestApp` 預設語系 en_US：依語系分級的數字（`Localizations.localeOf(context)` → `LocalizedNumberFormat`／各畫面格式函式）在 widget 測試走英文路徑（K/M/B）。要驗中文輸出或中文長字串版面（溢位）時傳 `locale: const Locale('zh', 'TW')`
- `buildProviderTestApp` 的 `zhTranslations`／`enTranslations`（互斥）載入真實翻譯：驗中文或英文字串的版面（溢位、截斷）用它；key 字串比實際文字長，會造成假溢位
- 測試預設字型 FlutterTest 每個字（含數字、「…」）都是字級見方的方塊，量不出真實文字寬度；沒指定 `fontFamily` 的文字一律用它，`FontLoader` 載同名字型也換不掉。要量真實寬度時，用 `FontLoader` 把系統字型載成 `'Roboto'`（測試主題的字族），並讓被測文字從 `Theme` 取字族（熱力圖 painter 即如此）
- go_router：`context.push` 之後 `router.routerDelegate.currentConfiguration.uri` 仍是底層位置；驗 push 後的位置用 `router.state.matchedLocation`
- `TechnicalIndicatorService` 為 plain class，直接 `new` 使用，不需 mock
- `FinMindRevenue.date` 型別為 `String`（非 `DateTime`）
- `PortfolioPositionData.quantity` 型別為 `double`（非 `int`）
- 每個測試檔案自行宣告 mock classes，不使用共享 mock 檔案

## mocktail 與 DB mock

- **具名參數沒寫＝期望預設值（通常 null）**：`when`／`verify` 裡沒列的具名參數會拿來比對。生產碼開始傳新的具名參數（例如 `ledger:`、`date:`）時，既有 stub／verify 要同一次補上 `any(named: '...')`，否則 stub 對不上、回 null 拋 `TypeError`。nullable 參數的 `any` 不需要 `registerFallbackValue`。
- **`MockAppDatabase` 的 transaction**：要在 mock 上 stub 的 transaction 呼叫，生產碼必須寫明型別參數（例如 `transaction<void>(...)`）——mocktail 用 `==` 比對 type arguments，沒寫時推論出的型別對不上 `<void>` stub。stub 寫 `when(() => mockDb.transaction<void>(any())).thenAnswer((inv) async { await (inv.positionalArguments[0] as Future<void> Function())(); });`。有回傳值的照型別 stub，例如 `transaction<int>`（見 `warning_repository_test.dart`）。
- **`thenThrow` 是同步拋出**：被測程式先啟動多個 Future 再一起等（`awaitPairSettled` 等）時，同步拋出會在掛上 handler 之前就被外層 catch 接走，測不到配對邏輯、還可能剛好綠。模擬 client 失敗用 `thenAnswer((_) async => throw e)`（真的 client 是 async，錯誤走 Future）。
- **Drift 日期欄**存成 ISO 文字（`build.yaml` 的 `store_date_time_values_as_text`）：本地 DateTime 附裝置 offset（台北機器上是 `+08:00`，CI runner 上是 `+00:00`），讀回是本地時間；`DateTime.utc` 存成 `Z`，讀回仍是 UTC。`DateContext.normalize` 是**裝置本地午夜**，不是 UTC。用真 in-memory DB 比對日期時兩邊都先 normalize，不要寫死 offset 字串。
- **跨連線等鎖（busy_timeout）**：握鎖的連線開在另一個 isolate（同一個 isolate 會卡住 event loop）。Linux 的 flutter_tester 開著 VM profiler，SIGPROF 打斷 SQLite busy handler 的 usleep，busy_timeout 5 秒實際約 80ms 就放棄（`dart --profiler` 可重現），這類測試在 Linux 跳過（見 `insider_holding_monthly_migration_test` 的 `_skipLockWaitOnLinux`）。

## 時間（DeviceTime 與撥時間）

- `scripts/test_time_shift.sh N [檔…]` 把 lib／tool 的「現在」往後撥 N 天跑測試；CI 每次推送另跑 +90（`test (+90 days, …)`）。不要手打 `--dart-define`。
- 測試要「現在」（造相對日期資料、算預期、傳給被測程式的 `now:`／clock）一律用 `DeviceTime.now()`，不用 `DateTime.now()`：後者撥時間時與程式分岔（+90 假紅），傳進去的 now 也撥不動、會藏住真炸彈。
- 固定日期資料＋被測程式從「現在」往回推窗口 → 注入固定時鐘（`AppClock` fake、`now:`，或 `TaiwanTime.debugNowOverride`＋tearDown 還原）。
- 斷言不依賴今天的月份、星期、是否交易日（`tw_parse_utils_test` 的 02/30 曾斷言「月份不是 3」，每年三月紅）。
- 撥不到的：SQLite 填的欄位（`withDefault(currentDateAndTime)`）、新 isolate、子行程、套件內部預設的 `DateTime.now()`（`TableCalendar.currentDay`、`showDatePicker.currentDate` 要明傳）。比較的一邊是 SQLite 填的時間時用 `skip: skipWhenTimeShifted`（`testWidgets` 寫 `skipWhenTimeShifted != null`），其他原因的紅燈不得用它略過。
- 測試自己撥時間：先存 `original = DeviceTime.debugShift`、`addTearDown` 還原，再設 `original + Δ`（相加，不覆蓋整套的平移）。
