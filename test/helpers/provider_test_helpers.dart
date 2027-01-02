import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/providers/connectivity_provider.dart';
import 'package:daredevil/presentation/providers/live_quote_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:flutter_riverpod/misc.dart';

/// 測試用共享 in-memory DB（整個 test process 只建立一次）
///
/// 避免每個 testWidgets 都 new 一個 AppDatabase，
/// 消除 Drift 的 "multiple database" runtime warning。
///
/// WARNING: 此 DB 跨所有測試共用 — 每個 widget test 必須 override
/// 所有可能寫入 DB 的 provider，否則會造成跨測試汙染。
final _testDb = AppDatabase.forTesting();

/// 建立需要 Riverpod Provider 的測試用 MaterialApp 包裝
///
/// 適用於依賴 Provider 的 Widget 測試（如 Screen 子元件）。
/// [overrides] 傳入 mock provider override 列表。
/// 預設覆寫 [databaseProvider] 為共享 in-memory DB；要放自己的資料時傳
/// [database]，不要放進 [overrides]（會重複 override）。
///
/// 網路預設為連線中：測試裡沒有平台外掛，真的去聽會丟 MissingPluginException。
///
/// 報價中心預設為 [InertLiveQuoteCenter];要即時資料時傳 `liveQuoteCenter:`,
/// 不要放進 [overrides](會重複 override)。
///
/// [zhTranslations] 為 true 時載入真實 zh-TW 翻譯（`.tr()` 回中文而非
/// key），語系為 zh_TW。版面寬度相關的斷言要用它：key 字串通常比中文長，
/// 會造成假性水平溢位。需先 `await setupTestLocalization()`，pump 後翻譯
/// 才載入完成。⚠️ 翻譯寫入全域 `Localization.instance` 且不會還原，同檔
/// 之後依賴 key 字串的測試會被污染——用到它的測試放在獨立檔案（每個測試
/// 檔各自一個 isolate）。
///
/// [enTranslations] 同上，但載入 en 翻譯、語系 en_US（驗英文字串的版面）。
///
/// [switchableTranslations] 兩種翻譯都支援，從 zh_TW 開始；測試裡對畫面的
/// context 呼叫 `setLocale` 換成 en_US（驗同一頁換語系之後的行為）。三者只能
/// 選一個。
Widget buildProviderTestApp(
  Widget child, {
  List<Override> overrides = const [],
  Brightness brightness = Brightness.light,
  GoRouter? router,
  bool zhTranslations = false,
  bool enTranslations = false,
  bool switchableTranslations = false,
  LiveQuoteCenter Function()? liveQuoteCenter,
  AppDatabase? database,
}) {
  assert(
    [
          zhTranslations,
          enTranslations,
          switchableTranslations,
        ].where((on) => on).length <=
        1,
    '只能選一種載入翻譯的方式',
  );
  if (zhTranslations || enTranslations || switchableTranslations) {
    const zh = Locale('zh', 'TW');
    const en = Locale('en', 'US');
    final start = enTranslations ? en : zh;
    return EasyLocalization(
      supportedLocales: switchableTranslations ? const [zh, en] : [start],
      path: 'assets/translations',
      fallbackLocale: start,
      startLocale: start,
      saveLocale: false,
      assetLoader: switchableTranslations
          ? _BilingualAssetLoader()
          : zhTranslations
          ? _ZhTwAssetLoader()
          : _EnAssetLoader(),
      child: Builder(
        builder: (context) => _buildProviderApp(
          child,
          overrides: overrides,
          brightness: brightness,
          router: router,
          liveQuoteCenter: liveQuoteCenter,
          database: database,
          locale: context.locale,
          supportedLocales: context.supportedLocales,
          localizationsDelegates: context.localizationDelegates,
        ),
      ),
    );
  }
  return _buildProviderApp(
    child,
    overrides: overrides,
    brightness: brightness,
    router: router,
    liveQuoteCenter: liveQuoteCenter,
    database: database,
  );
}

class _ZhTwAssetLoader extends AssetLoader {
  static final _zhTw =
      json.decode(File('assets/translations/zh-TW.json').readAsStringSync())
          as Map<String, dynamic>;

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async => _zhTw;
}

class _EnAssetLoader extends AssetLoader {
  static final _en =
      json.decode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>;

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async => _en;
}

/// 依要求的語系給翻譯：英文給 en，其餘給 zh-TW
class _BilingualAssetLoader extends AssetLoader {
  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async =>
      locale.languageCode == 'en' ? _EnAssetLoader._en : _ZhTwAssetLoader._zhTw;
}

Widget _buildProviderApp(
  Widget child, {
  required List<Override> overrides,
  required Brightness brightness,
  required GoRouter? router,
  required LiveQuoteCenter Function()? liveQuoteCenter,
  required AppDatabase? database,
  Locale? locale,
  List<Locale> supportedLocales = const [Locale('en', 'US')],
  Iterable<LocalizationsDelegate<dynamic>>? localizationsDelegates,
}) {
  final theme = brightness == Brightness.light
      ? AppTheme.lightTheme
      : AppTheme.darkTheme;
  return ProviderScope(
    overrides: [
      databaseProvider.overrideWithValue(database ?? _testDb),
      connectivityProvider.overrideWith((_) => Stream.value(true)),
      liveQuoteCenterProvider.overrideWith(
        liveQuoteCenter ?? InertLiveQuoteCenter.new,
      ),
      ...overrides,
    ],
    // Riverpod 3 預設對失敗的 FutureProvider 自動重試（指數退避，最多
    // 10 次、單次延遲上看 6.4s，總計可達 ~38s）。Widget 測試需要錯誤狀態
    // 立即、確定性地呈現，故關閉重試——與正式環境的 ProviderScope（main.dart）
    // 各自獨立，不影響正式行為。
    retry: (_, _) => null,
    // 需要驗證 context.push 等導頁時傳入 [router]（此時 [child] 不使用，
    // 由 router 的路由決定畫面）
    child: router == null
        ? MaterialApp(
            theme: theme,
            locale: locale,
            supportedLocales: supportedLocales,
            localizationsDelegates: localizationsDelegates,
            home: Scaffold(body: child),
          )
        : MaterialApp.router(
            theme: theme,
            locale: locale,
            supportedLocales: supportedLocales,
            localizationsDelegates: localizationsDelegates,
            routerConfig: router,
          ),
  );
}

/// 不發請求、不登記的報價中心(預設用它):畫面測試不可隨執行時間是否在
/// 盤中而不同。需要即時資料的測試用 [buildProviderTestApp] 的
/// `liveQuoteCenter:` 傳入假的報價中心。
class InertLiveQuoteCenter extends LiveQuoteCenter {
  @override
  LiveQuoteState build() => const LiveQuoteState();

  @override
  void register(Object owner, List<LiveQuoteRegistration> entries) {}

  @override
  void unregister(Object owner) {}

  @override
  void setAppVisible(bool visible) {}
}
