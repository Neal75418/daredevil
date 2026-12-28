import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 網路連線狀態 Provider
///
/// 監聽 connectivity_plus 的連線變化，回傳是否在線。
/// 用於 UI 顯示離線提示橫幅。
final connectivityProvider = StreamProvider<bool>((ref) {
  return Connectivity().onConnectivityChanged.map((results) {
    return results.any((r) => r != ConnectivityResult.none);
  });
});

enum NetworkKind {
  offline,

  /// 只有行動網路，沒有同時接著 Wi-Fi 或網路線；iPhone 開著 VPN 時也是（分不出
  /// 底下是不是行動網路）
  mobile,
  other,
}

/// 現在是哪一種網路。
///
/// 先查一次：平台只在第一個人開始聽時送出目前的狀態，[connectivityProvider]
/// 先聽了的話，這裡要等到網路有變化才收得到。
final networkKindProvider = StreamProvider<NetworkKind>((ref) async* {
  NetworkKind kind(List<ConnectivityResult> results) {
    if (results.contains(ConnectivityResult.none)) return NetworkKind.offline;
    if (results.contains(ConnectivityResult.wifi) ||
        results.contains(ConnectivityResult.ethernet)) {
      return NetworkKind.other;
    }
    // iOS 沒有 VPN 這個種類，開著 VPN 時只回 other
    return results.contains(ConnectivityResult.mobile) ||
            defaultTargetPlatform == TargetPlatform.iOS
        ? NetworkKind.mobile
        : NetworkKind.other;
  }

  final connectivity = Connectivity();
  yield kind(await connectivity.checkConnectivity());
  yield* connectivity.onConnectivityChanged.map(kind);
});
