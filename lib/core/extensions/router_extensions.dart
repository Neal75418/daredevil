import 'package:go_router/go_router.dart';

/// GoRouterState 的型別安全擴充
///
/// 取代 `state.extra as T?` 強制轉型，避免型別不符時的 runtime error。
extension SafeGoRouterState on GoRouterState {
  /// 開頁時帶過去的股票清單；沒帶就是空的。比較頁＝要比的股票，個股頁＝
  /// 點進來的那個清單由上到下的順序
  ///
  /// 路由重新整理會把 extra 編碼再解回來，`List<String>` 變成
  /// `List<dynamic>`，所以逐項看型別，不看整個清單的型別
  List<String> get symbolsExtra => switch (extra) {
    final List<Object?> list => [...list.whereType<String>()],
    _ => const <String>[],
  };
}
