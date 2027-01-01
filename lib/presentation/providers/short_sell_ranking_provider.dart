import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:daredevil/core/utils/error_display.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/core/utils/sentinel.dart';
import 'package:daredevil/data/database/dao/margin_trading_dao.dart';
import 'package:daredevil/presentation/providers/providers.dart';

// ==================================================
// 融券增加排行狀態
// ==================================================

/// 融券增加排行狀態
class ShortSellRankingState {
  const ShortSellRankingState({
    this.ranking,
    this.isLoading = false,
    this.error,
  });

  /// 還沒載入、或資料庫沒有兩個市場都到齊的日子時為 null
  final ShortSellRanking? ranking;
  final bool isLoading;
  final String? error;

  List<ShortSellRankingRow> get rows => ranking?.rows ?? const [];

  ShortSellRankingState copyWith({bool? isLoading, Object? error = sentinel}) {
    return ShortSellRankingState(
      ranking: ranking,
      isLoading: isLoading ?? this.isLoading,
      error: identical(error, sentinel) ? this.error : error as String?,
    );
  }
}

// ==================================================
// 融券增加排行 Notifier
// ==================================================

class ShortSellRankingNotifier extends Notifier<ShortSellRankingState> {
  @override
  ShortSellRankingState build() => const ShortSellRankingState();

  /// 從資料庫載入融券增加排行
  Future<void> loadData() async {
    if (state.isLoading) return;

    state = state.copyWith(isLoading: true, error: null);

    try {
      final ranking = await ref.read(databaseProvider).getShortSellRanking();
      state = ShortSellRankingState(ranking: ranking);
    } catch (e) {
      AppLogger.warning('ShortSellRankingNotifier', '載入融券增加排行失敗', e);
      state = state.copyWith(error: ErrorDisplay.message(e), isLoading: false);
    }
  }

  /// 清除錯誤訊息（用於關閉錯誤 banner）
  void clearError() => state = state.copyWith(error: null);
}

// ==================================================
// Provider
// ==================================================

final shortSellRankingProvider =
    NotifierProvider<ShortSellRankingNotifier, ShortSellRankingState>(
      ShortSellRankingNotifier.new,
    );
