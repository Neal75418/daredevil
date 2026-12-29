import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:daredevil/core/utils/desktop_scroll_behavior.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:daredevil/app/app_lifecycle_coordinator.dart';
import 'package:daredevil/app/legacy_api_token_cleanup.dart';
import 'package:daredevil/app/router.dart';
import 'package:daredevil/app/screen_awake.dart';
import 'package:daredevil/app/sentry_redaction.dart';
import 'package:daredevil/app/startup_guard.dart';
import 'package:daredevil/core/constants/app_routes.dart';
import 'package:daredevil/core/constants/calibrated_scores/calibrated_scores_registry.dart';
import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:daredevil/app/background_update_service.dart';
import 'package:daredevil/core/constants/reason_type.dart';
import 'package:daredevil/core/constants/sentry_config.dart';
import 'package:daredevil/core/services/notification_service.dart';
import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/dao/calibration_cache_dao.dart';
import 'package:daredevil/data/database/database_exit_shutdown.dart';
import 'package:daredevil/presentation/providers/app_visibility_provider.dart';
import 'package:daredevil/presentation/providers/history_catch_up_provider.dart';
import 'package:daredevil/presentation/providers/intraday_monitor_provider.dart';
import 'package:daredevil/presentation/providers/live_quote_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/providers/today_provider.dart';
import 'package:daredevil/presentation/widgets/market_status_bar.dart';
import 'package:daredevil/core/utils/device_time.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  late final ProviderContainer container;
  final prepared = await guardStartup(StartupStage.prepare, () async {
    container = await _prepare();
  });
  if (!prepared) return;

  // 同意免責聲明（裡面寫明會送出什麼）之後才送，從同意後的下次開啟起
  if (reportsToSentry && isDisclaimerAccepted) {
    await runWithErrorReporting(
      init: (appRunner) => SentryFlutter.init((options) {
        options.dsn = sentryDsn;
        options.environment = kDebugMode ? 'development' : 'production';
        options.sendDefaultPii = false;
        options.beforeSend = (event, hint) => redactSentryEvent(event);
        options.beforeBreadcrumb = (crumb, hint) => redactBreadcrumb(crumb);
        options.tracesSampleRate = kDebugMode ? 1.0 : 0.2;
      }, appRunner: appRunner),
      run: () => _runApp(container),
    );
  } else {
    await _runApp(container);
  }

  // C 方案 refactor 2026-06-19：logger.dart 已純 Dart 化，不再直接 import
  // sentry_flutter。Flutter app startup 注入 Sentry bridging closures；
  // CLI 路徑（tool/）不注入，Sentry 段成 no-op。
  AppLogger.setSentryDelegates(
    breadcrumb: (message, category, level, data) {
      Sentry.addBreadcrumb(
        Breadcrumb(
          message: message,
          category: category,
          level: switch (level) {
            'debug' => SentryLevel.debug,
            'info' => SentryLevel.info,
            'warning' => SentryLevel.warning,
            'error' => SentryLevel.error,
            _ => SentryLevel.info,
          },
          data: data,
        ),
      );
    },
    capture: (error, stackTrace, tag, message) {
      Sentry.captureException(
        error,
        stackTrace: stackTrace,
        withScope: (scope) {
          scope.setTag('logger.tag', tag);
          scope.setContexts('logger', {'message': message, 'tag': tag});
        },
      );
    },
  );
}

/// 第一個畫面出來之前、不必等資料庫結果的準備；回傳整個 App 共用的 container
Future<ProviderContainer> _prepare() async {
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await EasyLocalization.ensureInitialized();

  // C 方案 refactor 2026-06-19：CalibratedScoresRegistry 已純 Dart 化，
  // 不直接 import flutter/services。Flutter app startup 注入
  // rootBundle.loadString 當 asset loader；CLI 走 File.readAsString。
  CalibratedScoresRegistry.instance.assetLoaderOverride = rootBundle.loadString;

  // 設定通知點擊導航 — 必須在 initialize() 之前，避免 init 期間若 plugin
  // dispatch 到 _onNotificationTapped，callback 還是 null 而 silently 丟掉
  // payload。callback 是 plugin singleton 上的 property，在 init 前先 assign
  // 不影響 init 流程；init 內部註冊 onDidReceiveNotificationResponse 時
  // 屬性已就位。
  NotificationService.instance.onTapCallback = (symbol) {
    router.push(AppRoutes.stockDetail(symbol));
  };

  // Initialize notification service (權限請求延遲到使用者啟用通知時)
  await NotificationService.instance.initialize();

  // 初始化背景更新服務
  await BackgroundUpdateService.instance.initialize();

  // 建立 Container 以在 runApp 前初始化 Provider
  final appVersion = await _loadAppVersion();
  final container = ProviderContainer(
    overrides: [currentAppVersionProvider.overrideWithValue(appVersion)],
  );

  // B-lite cold-start auto-update（review 2026-06-18）：macOS dev 機沒有
  // workmanager 路徑，使用者開 app 時自動跑 update 是最務實的累積 calibration
  // forward data 方法。預設關閉（給測試），production startup 顯式打開。
  // 資料落後交易日 + 嘗試節流 + isUpdating 等 short-circuit 在 TodayNotifier
  // 內處理（見 shouldTriggerColdStartUpdate）。
  TodayNotifier.autoColdStartUpdateEnabled = true;
  HistoryCatchUpNotifier.enabled = true;

  // 不等它：清除慢或失敗都不該擋住啟動
  unawaited(purgeLegacyApiToken());

  // 檢查是否已完成引導流程
  await initOnboardingStatus();

  // 快取預熱（非阻塞）
  container
      .read(cacheWarmupServiceProvider)
      .warmup()
      .then((_) {
        AppLogger.info('Main', '快取預熱完成');
      })
      .catchError((error) {
        AppLogger.warning('Main', '快取預熱失敗（不影響使用）', error);
      });

  return container;
}

Future<void> _runApp(ProviderContainer container) async {
  // Stage 5a + OTA: 載入 calibrated scores JSON（放在 Sentry init 之後，
  // 讓 asset 載入錯誤能被 Sentry 捕獲上報）。
  //
  // 載入優先順序（design doc §3.2 fallback chain）：
  //   1. AppSettings DB cache（last successful OTA fetch）
  //   2. Bundled asset（最後一次 release 時 commit 進 repo 的 JSON）
  //   3. Empty table → hardcoded RuleScores
  //
  // loadWithOverride 會在 DB cache 有效時直接使用，否則自動 fall through
  // 到 loadFromAssets（原 Stage 5a 路徑）。
  //
  // 這兩步失敗就畫錯誤畫面。在這裡接：從這裡丟出去的例外外層沒有人接
  // （runWithErrorReporting 在 appRunner 跑過之後原樣往上丟），視窗會是空白
  void report(Object error, StackTrace stack) =>
      unawaited(Sentry.captureException(error, stackTrace: stack));

  late final CachedCalibration cached;
  final opened = await guardStartup(StartupStage.database, () async {
    cached = await container.read(databaseProvider).getCachedCalibration();
  }, onError: report);
  if (!opened) return;

  final loaded = await guardStartup(
    StartupStage.prepare,
    () => CalibratedScoresRegistry.instance.loadWithOverride(
      shortJsonOverride: cached.shortJson,
      longJsonOverride: cached.longJson,
      knownRuleIds: ReasonType.values.map((r) => r.code).toSet(),
      hardcodedScores: {for (final r in ReasonType.values) r.code: r.score},
    ),
    onError: report,
  );
  if (!loaded) return;

  runApp(
    EasyLocalization(
      supportedLocales: const [Locale('zh', 'TW'), Locale('en')],
      path: 'assets/translations',
      fallbackLocale: const Locale('zh', 'TW'),
      child: UncontrolledProviderScope(
        container: container,
        child: const DaredevilApp(),
      ),
    ),
  );

  // OTA calibration check — fire-and-forget（design doc §2 Q7 = A）
  //
  // 在 runApp 之後呼叫，不阻塞 UI。24h gate 在 CalibrationUpdater 內部
  // 處理，大部分 cold start 不會實際打網路。新 JSON 寫入 AppSettings
  // 但不 invalidate provider（Q5 = B, deferred swap），下次 cold start
  // 才會走 Tier 1 DB cache 路徑讀到新版本。
  unawaited(
    container
        .read(calibrationUpdaterProvider)
        .checkAndUpdate()
        .then((result) {
          AppLogger.info(
            'CalibrationUpdater',
            'OTA check: ${result.describe()}',
          );
        })
        .catchError((Object error) {
          // CalibrationUpdater.checkAndUpdate 內部已全 try/catch，這裡
          // 是最外層保底，理論上不會觸發。
          AppLogger.warning(
            'CalibrationUpdater',
            'OTA check outer error',
            error,
          );
        }),
  );
}

/// 取得當前 app version 字串，注入 [currentAppVersionProvider]
///
/// PackageInfo 取不到時 fallback `'0.0.0-fallback'`：所有 manifest 的
/// `minimum_app_version` 都會把這個值判定為不足，OTA gate 保守拒推
/// （與其風險「未知版本下載未知 calibration」相比，這側更安全）。
/// 用 `-fallback` 後綴讓 ELK / Sentry breadcrumb 能分辨「真版本不足」
/// vs 「PackageInfo 壞掉」。
Future<String> _loadAppVersion() async {
  try {
    return (await PackageInfo.fromPlatform()).version;
  } catch (e) {
    AppLogger.warning('Main', 'PackageInfo 取得 app version 失敗，OTA 將保守拒推', e);
    return '0.0.0-fallback';
  }
}

class DaredevilApp extends ConsumerStatefulWidget {
  const DaredevilApp({super.key});

  @override
  ConsumerState<DaredevilApp> createState() => _DaredevilAppState();
}

class _DaredevilAppState extends ConsumerState<DaredevilApp>
    with WidgetsBindingObserver {
  /// 生命週期的副作用規則都在 coordinator 裡（有測試）；這裡只負責接線
  late final _lifecycle = AppLifecycleCoordinator(
    staleAfter: const Duration(minutes: DataFreshness.appStaleThresholdMinutes),
    reload: () {
      AppLogger.info('Lifecycle', '離開超過門檻，重新載入資料');
      ref.read(todayProvider.notifier).reloadAfterResume();
    },
    onPaused: () {
      ref.read(intradayMonitorProvider.notifier).stop();
      ref.read(historyCatchUpProvider.notifier).enterBackground();
    },
    onResumedFromPause: () {
      ref.read(intradayMonitorProvider.notifier).start();
      ref.read(historyCatchUpProvider.notifier).leaveBackground();
    },
    closeDatabase: () {
      ref.read(historyCatchUpProvider.notifier).shutDown();
      return shutDownDatabaseForExit(ref.read(databaseProvider));
    },
    onAppVisibilityChanged: (visible) {
      ref.read(liveQuoteCenterProvider.notifier).setAppVisible(visible);
      ref.read(appVisibilityProvider.notifier).set(visible);
    },
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 啟動時的生命週期狀態:observer 掛上之前若已送過 hidden(以隱藏狀態
    // 啟動),報價中心預設「可見」就會在背景照抓
    final initialLifecycle = WidgetsBinding.instance.lifecycleState;
    if (initialLifecycle != null) {
      ref
          .read(liveQuoteCenterProvider.notifier)
          .setAppVisible(AppLifecycleCoordinator.isVisible(initialLifecycle));
    }
    // 盤中提醒輪詢:僅前景執行(iOS/macOS 不保證背景常駐,見 provider 註解)
    ref.read(intradayMonitorProvider.notifier).start();
    // 在這裡聽：補過去的資料跟開著哪一頁無關
    ref.listenManual(keepScreenOnProvider, (_, on) => keepScreenOn(on));
  }

  @override
  void dispose() {
    // ⚠️ 不要在這裡 ref.read:Riverpod 3.x 會拋 StateError,而且因為它是
    // 第一行,removeObserver 與 super.dispose() 都不會執行 → 死掉的 State
    // 繼續掛在生命週期觀察者上(2026-08-08 二次審查實測)。計時器的釋放
    // 由 provider 的 ref.onDispose 負責,本來就涵蓋。
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _lifecycle.onStateChanged(state, DeviceTime.now());

  @override
  Future<AppExitResponse> didRequestAppExit() => _lifecycle.onExitRequested();

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp.router(
      title: 'Daredevil',
      onGenerateTitle: (context) => 'app.name'.tr(),
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      locale: context.locale,
      supportedLocales: context.supportedLocales,
      localizationsDelegates: context.localizationDelegates,
      routerConfig: router,
      // 🚨 桌面的預設 dragDevices **不含 mouse**,橫向卡列在 macOS 上完全
      // 拖不動(2026-08-11 實機:族群排行「轉向」的卡片超出寬度但滑不到)。
      // 全專案有 8 處 `scrollDirection: Axis.horizontal`,而先前只有
      // `upcoming_events_section` 自己包了一層 ScrollConfiguration ——
      // 修一處等於留七個同樣的坑。設在這裡一次涵蓋全部。
      scrollBehavior: const DesktopDragScrollBehavior(),
      // 市場狀態列包住導覽器：三個分頁之外另外開的頁面也看得到
      builder: (context, child) =>
          MarketStatusFrame(child: child ?? const SizedBox.shrink()),
      debugShowCheckedModeBanner: false,
    );
  }
}
