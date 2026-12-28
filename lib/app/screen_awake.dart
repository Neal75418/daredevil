import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/presentation/providers/history_catch_up_provider.dart';
import 'package:daredevil/presentation/providers/today_provider.dart';

/// 要不要讓螢幕保持開著：正在更新、補過去的資料，或來源擋住、等著再試時。
///
/// 手機螢幕自己關掉後 App 會被凍結、連線會斷，補一年的資料要幾十分鐘，等不到
/// 那麼久；等著再試時關掉的話，時間到了也不會接著補。
final keepScreenOnProvider = Provider<bool>((ref) {
  // 兩個都要 watch 到，不能用 || 串：少聽一個，它就會被暫停
  final isUpdating = ref.watch(todayProvider.select((s) => s.isUpdating));
  final isCatchingUp = ref.watch(
    historyCatchUpProvider.select(
      (s) =>
          s.phase == HistoryCatchUpPhase.running ||
          s.phase == HistoryCatchUpPhase.retrying,
    ),
  );
  return isUpdating || isCatchingUp;
});

const _channel = MethodChannel('daredevil/screen');

/// 只有手機需要；原生端在 `MainActivity.kt` 與 `AppDelegate.swift`
Future<void> keepScreenOn(bool on) async {
  if (defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS) {
    return;
  }
  try {
    await _channel.invokeMethod<void>('keepOn', on);
  } catch (e) {
    AppLogger.warning('ScreenAwake', '設定螢幕保持開啟失敗', e);
  }
}
