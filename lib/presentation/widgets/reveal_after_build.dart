import 'package:flutter/widgets.dart';

/// 等這一次的畫面排好，把 [key] 那一塊捲進看得到的範圍；已經看得到就不動。
///
/// 表單的錯誤寫在欄位旁邊，按下送出時那一欄可能捲在外面
void revealAfterBuild(GlobalKey key) {
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => key.currentContext?.findRenderObject()?.showOnScreen(),
  );
}
