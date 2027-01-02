import 'package:easy_localization/easy_localization.dart';

import 'package:daredevil/core/constants/rule_enums.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/models/live_quote.dart';
import 'package:daredevil/domain/services/live_quote/live_quote_merge.dart';
import 'package:daredevil/presentation/widgets/warning_badge.dart';

// ==================================================
// 自選股排序選項
// ==================================================

/// 自選股排序選項
enum WatchlistSort {
  addedDesc,
  addedAsc,
  scoreDesc,
  scoreAsc,
  priceChangeDesc,
  priceChangeAsc,
  nameAsc;

  String get label =>
      'watchlist.sort${name[0].toUpperCase()}${name.substring(1)}'.tr();
}

// ==================================================
// 自選股分組選項
// ==================================================

/// 自選股分組選項
enum WatchlistGroup {
  none,
  status,
  trend,
  category;

  String get label =>
      'watchlist.group${name[0].toUpperCase()}${name.substring(1)}'.tr();
}

/// 分組檢視裡「這一組收合著」存檔用的 key，重開 App 後要認得同一組
abstract final class WatchlistGroupKey {
  static String status(WatchlistStatus status) => 'status:${status.name}';

  static String trend(WatchlistTrend trend) => 'trend:${trend.name}';

  /// 自訂分組用 id：改名後還是同一組。[groupId] 為 null＝「未分組」
  static String category(int? groupId) => 'category:${groupId ?? 'ungrouped'}';
}

/// 自訂分組檢視的一組；[group] 為 null＝「未分組」
typedef WatchlistCategoryBucket = ({
  WatchlistGroupEntry? group,
  List<WatchlistItemData> items,
});

/// 狀態分類（用於分組）
enum WatchlistStatus {
  signal('🔥'),
  volatile('👀'),
  quiet('😴');

  const WatchlistStatus(this.icon);
  final String icon;

  String get label =>
      'watchlist.status${name[0].toUpperCase()}${name.substring(1)}'.tr();
}

/// 趨勢分類（用於分組）
enum WatchlistTrend {
  up('📈'),
  down('📉'),
  sideways('➡️');

  const WatchlistTrend(this.icon);
  final String icon;

  String get label =>
      'watchlist.trend${name[0].toUpperCase()}${name.substring(1)}'.tr();
}

// ==================================================
// 自選股項目資料
// ==================================================

/// 自選股項目資料
class WatchlistItemData {
  const WatchlistItemData({
    required this.symbol,
    this.stockName,
    this.market,
    this.latestClose,
    this.priceChange,
    this.trendState,
    this.score,
    this.hasSignal = false,
    this.addedAt,
    this.recentPrices = const [],
    this.reasons = const [],
    this.warningType,
    this.groupId,
    this.groupName,
    this.priceDate,
    this.priceChangeAmount,
  });

  final String symbol;
  final String? stockName;

  /// 市場：'TWSE'（上市）或 'TPEx'（上櫃）
  final String? market;
  final double? latestClose;
  final double? priceChange;
  final String? trendState;

  /// 全部規則的 60 日總分，跟掃描頁的卡片同一個數字
  final double? score;
  final bool hasSignal;
  final DateTime? addedAt;
  final List<double> recentPrices;
  final List<String> reasons;

  /// 警示類型（處置 > 注意 > 高質押），用於顯示警示標記
  final WarningBadgeType? warningType;

  /// 所屬自訂分組 ID（null 代表未分組）
  final int? groupId;

  /// 所屬自訂分組名稱（null 代表未分組）
  final String? groupName;

  /// 價格那一筆的日期(分析日期當天或之前最近的一筆,那段期間沒有價格時是最新一筆)。
  /// 合併規則據此判斷畫面上是不是今天的正式資料
  final DateTime? priceDate;

  /// 交易所漲跌價差(金額,不是百分比);昨收 = 收盤 − 價差
  final double? priceChangeAmount;

  /// 依合併規則決定這一列要顯示的價格(見 `LiveQuoteMerge`)
  MergedPrice mergedWith(LiveQuoteEntry? live, DateTime now) =>
      LiveQuoteMerge.merge(
        official: OfficialPrice(
          date: priceDate,
          close: latestClose,
          priceChange: priceChangeAmount,
        ),
        live: live,
        now: now,
      );

  /// 要顯示的漲跌幅:用即時報價時以 MIS 昨收計,否則沿用盤後算好的 [priceChange]
  double? changePercentWith(MergedPrice merged) =>
      merged.kind == MergedPriceKind.live ? merged.changePercent : priceChange;

  /// 取得狀態分類
  WatchlistStatus get status {
    if (hasSignal) return WatchlistStatus.signal;
    if ((priceChange?.abs() ?? 0) >= 3) {
      return WatchlistStatus.volatile;
    }
    return WatchlistStatus.quiet;
  }

  /// 取得趨勢分類
  WatchlistTrend get trend {
    return switch (trendState) {
      TrendState.upCode => WatchlistTrend.up,
      TrendState.downCode => WatchlistTrend.down,
      _ => WatchlistTrend.sideways,
    };
  }

  /// 複製並覆寫部分欄位（主要供分組指定 / 改名 / 刪除時就地更新）
  ///
  /// [clearGroup] 為 true 時把 groupId、groupName 一併設為 null（移出分組）；
  /// 因 groupId/groupName 本身可為 null，無法只靠 `?? this` 區分「不變」與
  /// 「設為 null」，故用此旗標明確表達「清空分組」。
  WatchlistItemData copyWith({
    int? groupId,
    String? groupName,
    bool clearGroup = false,
  }) {
    return WatchlistItemData(
      symbol: symbol,
      stockName: stockName,
      market: market,
      latestClose: latestClose,
      priceChange: priceChange,
      trendState: trendState,
      score: score,
      hasSignal: hasSignal,
      addedAt: addedAt,
      recentPrices: recentPrices,
      reasons: reasons,
      warningType: warningType,
      groupId: clearGroup ? null : (groupId ?? this.groupId),
      groupName: clearGroup ? null : (groupName ?? this.groupName),
      priceDate: priceDate,
      priceChangeAmount: priceChangeAmount,
    );
  }
}
