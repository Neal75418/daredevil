import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';

import 'package:daredevil/app/foreground_reload_policy.dart';

/// App 生命週期的副作用：回前景重載、盤中輪詢啟停、即時報價的可見性、
/// 結束前關資料庫。
///
/// 從 main 的 State 抽出來是為了能測：這段曾在 macOS 上失效——只綁 `paused`，
/// 而 macOS 不會進 `paused`（失焦是 `inactive`、最小化是 `hidden`），回前景
/// 就不重載。
class AppLifecycleCoordinator {
  AppLifecycleCoordinator({
    required Duration staleAfter,
    required this.reload,
    required this.stopIntraday,
    required this.startIntraday,
    required this.closeDatabase,
    this.onAppVisibilityChanged,
  }) : _reloadPolicy = ForegroundReloadPolicy(staleAfter: staleAfter);

  final VoidCallback reload;
  final VoidCallback stopIntraday;
  final VoidCallback startIntraday;

  /// 結束 App 前關好資料庫（為什麼要等它關好，見 `shutDownDatabaseForExit`）
  final Future<void> Function() closeDatabase;

  /// App 看不看得到(盤中即時報價用):resumed、inactive 看得到;hidden、
  /// paused、detached 看不到。macOS 視窗失焦但看得到(例如放在第二個螢幕)
  /// 是 inactive,要繼續更新;最小化、被遮住、Cmd+H 是 hidden。
  /// 和盤中提醒不同:提醒只在 paused 停。
  final ValueChanged<bool>? onAppVisibilityChanged;
  final ForegroundReloadPolicy _reloadPolicy;

  /// 盤中輪詢是否因 paused 停過（只有停過才在 resumed 重啟：macOS 失焦、
  /// 手機拉通知列回來都不重啟，免得每次都多一輪 tick）
  bool _intradayStopped = false;

  void onStateChanged(AppLifecycleState state, DateTime now) {
    if (_reloadPolicy.onStateChanged(state, now)) reload();

    // 盤中輪詢只綁 paused：macOS 視窗只是失焦時 app 仍在前景，
    // 盤中提醒本就該繼續
    if (state == AppLifecycleState.paused) {
      stopIntraday();
      _intradayStopped = true;
    } else if (state == AppLifecycleState.resumed && _intradayStopped) {
      _intradayStopped = false;
      startIntraday();
    }

    onAppVisibilityChanged?.call(isVisible(state));
  }

  /// 使用者要結束 App（桌面版關視窗、Cmd+Q）：資料庫關好才回覆可以結束。
  /// 強制結束或當機不會經過這裡；還在等的時候又收到一次結束要求（例如 Dock
  /// 選單的「結束」），引擎會直接結束。
  Future<AppExitResponse> onExitRequested() async {
    await closeDatabase();
    return AppExitResponse.exit;
  }

  /// 這個生命週期狀態下 App 看不看得到(盤中即時報價用;規則見
  /// [onAppVisibilityChanged])
  static bool isVisible(AppLifecycleState state) =>
      state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
}
