import 'package:flutter/material.dart';

import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/utils/logger.dart';

/// 啟動時失敗的是哪一步；決定錯誤畫面怎麼說
enum StartupStage {
  /// 等資料庫結果以外的步驟
  prepare,

  /// 第一個要等資料庫結果的步驟：檔案打不開、升級失敗都在這裡拋出來。
  /// 快取預熱可能更早就碰了資料庫，但它不被等待、失敗只記 log
  database,
}

/// 跑第一個畫面出來之前的一步 [step]。
///
/// 這些步驟拋例外的話 `runApp` 不會被呼叫，視窗是空白的、沒有任何說明；
/// 所以失敗時記錄、畫出 [StartupErrorApp]，回傳 false 讓呼叫端停在這裡。
Future<bool> guardStartup(
  StartupStage stage,
  Future<void> Function() step, {
  void Function(Widget app) show = runApp,
  void Function(Object error, StackTrace stack)? onError,
}) async {
  try {
    await step();
    return true;
  } catch (e, stack) {
    AppLogger.error('Startup', '啟動失敗（${stage.name}）', e, stack);
    try {
      onError?.call(e, stack);
    } catch (reportError) {
      AppLogger.warning('Startup', '回報啟動失敗時又出錯', reportError);
    }
    show(StartupErrorApp(stage: stage, error: e));
    return false;
  }
}

/// 帶著錯誤回報啟動。[init] 準備好之後要呼叫交給它的 `appRunner`（Sentry 的
/// 用法），App 由 [run] 開起來。
///
/// [init] 還沒呼叫 `appRunner` 就失敗時，照樣用 [run] 把 App 開起來：錯誤回報
/// 起不來，不該讓視窗是空白的。`appRunner` 已經跑過才失敗的照原樣往外丟。
Future<void> runWithErrorReporting({
  required Future<void> Function(Future<void> Function() appRunner) init,
  required Future<void> Function() run,
}) async {
  var started = false;
  Future<void> appRunner() {
    started = true;
    return run();
  }

  try {
    await init(appRunner);
  } catch (e, stack) {
    if (started) rethrow;
    AppLogger.error('Startup', '錯誤回報起不來，App 照常啟動', e, stack);
    await run();
  }
}

/// 啟動失敗時的畫面。
///
/// 不靠翻譯檔與 provider：它們可能就是失敗的那一步。文字寫在這裡，依系統
/// 語言顯示中文或英文。
class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({
    super.key,
    required this.stage,
    required this.error,
    this.locale,
  });

  final StartupStage stage;
  final Object error;

  /// 沒給就看系統語言
  final Locale? locale;

  @override
  Widget build(BuildContext context) {
    final language =
        (locale ?? WidgetsBinding.instance.platformDispatcher.locale)
            .languageCode;
    final text = language == 'zh' ? _StartupErrorText.zh : _StartupErrorText.en;

    return MaterialApp(
      title: 'Daredevil',
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      debugShowCheckedModeBanner: false,
      home: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          return Scaffold(
            body: SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.error_outline,
                          size: 48,
                          color: theme.colorScheme.error,
                        ),
                        const SizedBox(height: 16),
                        Text(text.title, style: theme.textTheme.headlineSmall),
                        const SizedBox(height: 12),
                        Text(
                          stage == StartupStage.database
                              ? text.database
                              : text.prepare,
                          style: theme.textTheme.bodyLarge,
                        ),
                        const SizedBox(height: 8),
                        Text(text.advice, style: theme.textTheme.bodyMedium),
                        const SizedBox(height: 24),
                        Text(
                          text.detailLabel,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: SelectableText(
                            '$error',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _StartupErrorText {
  const _StartupErrorText({
    required this.title,
    required this.database,
    required this.prepare,
    required this.advice,
    required this.detailLabel,
  });

  final String title;
  final String database;
  final String prepare;
  final String advice;
  final String detailLabel;

  static const zh = _StartupErrorText(
    title: 'Daredevil 無法啟動',
    database: '資料庫打不開，App 讀不到資料。',
    prepare: '啟動途中發生錯誤。',
    advice: '請把 App 完全關掉再開一次。還是一樣的話，下面的錯誤訊息可以用來查原因。',
    detailLabel: '錯誤訊息',
  );

  static const en = _StartupErrorText(
    title: "Daredevil couldn't start",
    database:
        "The database couldn't be opened, so the app can't load its data.",
    prepare: 'Something went wrong during startup.',
    advice:
        'Quit the app completely and open it again. If it keeps happening, '
        'the error message below can help find the cause.',
    detailLabel: 'Error message',
  );
}
