import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:daredevil/presentation/providers/close_summary_provider.dart';
import 'package:daredevil/presentation/providers/history_coverage_provider.dart';
import 'package:daredevil/presentation/providers/mode_recommendation_provider.dart';
import 'package:daredevil/presentation/providers/pinned_thesis_provider.dart';
import 'package:daredevil/presentation/providers/today_provider.dart';
import 'package:daredevil/presentation/providers/watchlist_provider.dart';

/// 今日頁的訊號清單與它上方的每一塊都載完了沒（失敗也算）。
///
/// 不含大盤摘要條，以及「最後更新」那列的狀態圖示（跟文字排在同一列）。
///
/// 所有查詢在同一條資料庫連線上排隊，而大盤總覽、族群排行與財報入口的查詢
/// 合計要好幾秒，所以今日頁等這裡變成 true 才載入它們：
/// - 先送出的話，訊號要等它們查完才出得來。
/// - 清單上方的任何一塊排在它們後面，就會在清單已經可以點之後才冒出來，把
///   清單往下推。大盤摘要條載入時先用骨架佔位，所以可以晚。
///
/// 在今日頁的清單上方加會查資料庫的區塊時，要一起加進來。
final todayFirstScreenReadyProvider = Provider.autoDispose<bool>((ref) {
  // 失敗後自動重試的期間是「載入中＋錯誤」，不等它重試完
  bool done(AsyncValue<Object?> load) => !load.isLoading || load.hasError;

  // 每一項都要 watch 到，不能用 && 串：首次載入時整頁會先換成骨架，沒有這裡
  // 接著聽的話，收盤摘要（autoDispose）會被丟掉、回來再從頭算一次
  final parts = [
    ref.watch(modeRecommendationsReadyProvider),
    // 資料日要等它：歷史建置進度在那之前只回預設值
    !ref.watch(todayProvider.select((s) => s.isLoading)),
    !ref.watch(watchlistProvider.select((s) => s.isLoading)),
    ref.watch(historyCoverageProvider.select(done)),
    ref.watch(closeSummaryProvider.select(done)),
    ref.watch(pinnedThesisProvider.select(done)),
  ];
  return parts.every((ready) => ready);
});
