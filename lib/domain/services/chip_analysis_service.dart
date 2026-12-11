import 'package:daredevil/core/constants/chip_scoring_params.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/core/constants/chip_strength.dart';
import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/core/utils/insider_shares.dart';

/// 籌碼強度計算服務
///
/// 依據法人進出、外資持股、融資融券、當沖比例、
/// 持股集中度、內部人持股等面向，計算 0-100 的籌碼強度分數。
class ChipAnalysisService {
  const ChipAnalysisService();

  ChipStrengthResult compute({
    required List<DailyInstitutionalEntry> institutionalHistory,
    required List<ShareholdingEntry> shareholdingHistory,
    required List<MarginTradingEntry> marginHistory,
    required List<DayTradingEntry> dayTradingHistory,
    required List<HoldingDistributionEntry> holdingDistribution,
    required List<InsiderHoldingEntry> insiderHistory,
  }) {
    // 統一在入口處排序（依日期升冪），避免各子方法重複排序
    final sortedInst = List<DailyInstitutionalEntry>.from(institutionalHistory)
      ..sort((a, b) => a.date.compareTo(b.date));
    final sortedShareholding = List<ShareholdingEntry>.from(shareholdingHistory)
      ..sort((a, b) => a.date.compareTo(b.date));
    final sortedMargin = List<MarginTradingEntry>.from(marginHistory)
      ..sort((a, b) => a.date.compareTo(b.date));
    final sortedDayTrading = List<DayTradingEntry>.from(dayTradingHistory)
      ..sort((a, b) => a.date.compareTo(b.date));
    final sortedInsider = List<InsiderHoldingEntry>.from(insiderHistory)
      ..sort((a, b) => a.date.compareTo(b.date));

    // 從中點起算:調整項有正負號,0-based + clamp 會砍掉負半軸,讓「極弱」
    // 與「無訊號」同分(見 ChipScoringParams.baselineScore)
    int score = ChipScoringParams.baselineScore;

    // 1. 法人連續買賣超
    final instAdj = _institutionalAdjustment(sortedInst);
    score += instAdj;

    // 2. 外資持股趨勢
    score += _shareholdingAdjustment(sortedShareholding);

    // 3. 融資融券訊號
    score += _marginAdjustment(sortedMargin);

    // 4. 當沖比例
    score += _dayTradingAdjustment(sortedDayTrading);

    // 5. 持股集中度
    score += _concentrationAdjustment(holdingDistribution);

    // 6. 內部人持股
    score += _insiderAdjustment(sortedInsider);

    score = score.clamp(0, 100);

    final attitude = _deriveAttitude(sortedInst);

    // 「已量測」= 該域資料量足以讓對應 adjustment **可能**吐出非零值。
    // isNotEmpty 不夠(2026-08-29 review 實測):一列融資湊不出 pair、
    // 一列持股沒有 diff——貢獻是**結構上保證為 0**,不是「量測結果中性」。
    // 把孤列算成已量測,兩列孤資料的上櫃稀疏股照樣渲染「偏弱 0/100」,
    // 正是這個門檻要消滅的東西。各域下限對應各自計分路徑的最低需求;
    // day/holding/insider 走 last/加總,單列即可。
    // 法人域的列數含讀取端補出來的 0(這檔有成交、所屬市場當天有法人資料卻
    // 沒有列＝那天三方都是 0),所以法人的「已量測」是
    // [ChipScoringParams.instStreakSmallDays] 個以上交易日量到了法人資料(含沒
    // 進出的 0):只有一列真實列、其餘是補出來的 0 時加減分一定是 0,但那是
    // 量過的「沒有連續」,不是沒量到。
    final measuredDomains = [
      institutionalHistory.length >= ChipScoringParams.instStreakSmallDays,
      _shareholdingMeasurable(sortedShareholding), // 頭尾才有 diff,端點 null=沒量到
      // 最早能出分的是融券增加天數：需 shortIncreaseMinDays 個 pair → +1 列
      // （融資增幅需完整 marginLookbackPairs 日窗，列數更多）
      marginHistory.length >= ChipScoringParams.shortIncreaseMinDays + 1,
      dayTradingHistory.isNotEmpty,
      // 集中度另有完整性前提(大戶列存在且無缺值)——雙向計分後,把
      // 不完整資料當已量測會捏造「分散」懲罰
      _concentrationMeasurable(holdingDistribution),
      insiderHistory.isNotEmpty,
    ].where((has) => has).length;

    return ChipStrengthResult(
      score: score,
      rating: ChipRating.fromScore(score),
      attitude: attitude,
      measuredDomains: measuredDomains,
    );
  }

  // ==================================================
  // 1. 法人進出
  // ==================================================

  /// 傳入的 [history] 須已按日期升冪排序
  int _institutionalAdjustment(List<DailyInstitutionalEntry> history) {
    if (history.isEmpty) return 0;

    // 取最近 N 日（N = marginLookbackPairs，與融資融券判定窗口共用）
    const window = ChipScoringParams.marginLookbackPairs;
    final recent = history.length > window
        ? history.sublist(history.length - window)
        : history;

    int consecutiveBuy = 0;
    int consecutiveSell = 0;

    for (final entry in recent.reversed) {
      final netTotal =
          (entry.foreignNet ?? 0) + (entry.investmentTrustNet ?? 0);
      if (netTotal > 0) {
        consecutiveBuy++;
        if (consecutiveSell > 0) break;
      } else if (netTotal < 0) {
        consecutiveSell++;
        if (consecutiveBuy > 0) break;
      } else {
        break; // neutral day 中斷連續天數
      }
    }

    if (consecutiveBuy >= ChipScoringParams.instStreakLargeDays) {
      return ChipScoringParams.instBuyStreakLargeBonus;
    }
    if (consecutiveBuy >= ChipScoringParams.instStreakSmallDays) {
      return ChipScoringParams.instBuyStreakSmallBonus;
    }
    if (consecutiveSell >= ChipScoringParams.instStreakLargeDays) {
      return ChipScoringParams.instSellStreakLargePenalty;
    }
    if (consecutiveSell >= ChipScoringParams.instStreakSmallDays) {
      return ChipScoringParams.instSellStreakSmallPenalty;
    }
    return 0;
  }

  // ==================================================
  // 2. 外資持股
  // ==================================================

  /// 外資持股域可計算的前提:至少兩列、且**頭尾端點的 ratio 皆非 null**。
  ///
  /// null 不是 0(2026-08-29 靜默稽核 #6):端點缺值時 `?? 0` 會把
  /// 「持股 25%」算成「從 0 增持 25%」→ 誤發最大加分(反向誤發
  /// penalty)。缺值=沒量到 → 不動分、不算已量測——與集中度域同一原則。
  bool _shareholdingMeasurable(List<ShareholdingEntry> history) =>
      history.length >= 2 &&
      history.first.foreignSharesRatio != null &&
      history.last.foreignSharesRatio != null;

  /// 傳入的 [history] 須已按日期升冪排序
  int _shareholdingAdjustment(List<ShareholdingEntry> history) {
    if (!_shareholdingMeasurable(history)) return 0;

    final oldest = history.first.foreignSharesRatio!;
    final latest = history.last.foreignSharesRatio!;
    final diff = latest - oldest;

    if (diff >= ChipScoringParams.foreignDiffLargePct) {
      return ChipScoringParams.foreignIncreaseLargeBonus;
    }
    if (diff >= ChipScoringParams.foreignDiffSmallPct) {
      return ChipScoringParams.foreignIncreaseSmallBonus;
    }
    if (diff <= -ChipScoringParams.foreignDiffLargePct) {
      return ChipScoringParams.foreignDecreaseLargePenalty;
    }
    if (diff <= -ChipScoringParams.foreignDiffSmallPct) {
      return ChipScoringParams.foreignDecreaseSmallPenalty;
    }
    return 0;
  }

  // ==================================================
  // 3. 融資融券
  // ==================================================

  /// 傳入的 [history] 須已按日期升冪排序
  int _marginAdjustment(List<MarginTradingEntry> history) {
    if (history.length < 2) return 0;

    int shortIncreasingDays = 0;
    final pairCount = (history.length - 1).clamp(
      0,
      ChipScoringParams.marginLookbackPairs,
    );
    for (int i = 0; i < pairCount; i++) {
      final curr = history[history.length - 1 - i];
      final prev = history[history.length - 2 - i];
      if ((curr.shortBalance ?? 0) > (prev.shortBalance ?? 0)) {
        shortIncreasingDays++;
      }
    }

    int adj = 0;
    // 融資餘額 5 日增幅達門檻 = 散戶追漲 = 偏空訊號（看增幅不看增加天數，
    // 見 [ChipScoringParams.marginIncreasePctThreshold]）；需完整 5 日窗
    const window = ChipScoringParams.marginLookbackPairs;
    if (history.length > window) {
      final base = history[history.length - 1 - window].marginBalance ?? 0;
      final latestMargin = history.last.marginBalance ?? 0;
      // 以乘法比較：餘額為整數張數時門檻邊界精確（除法 1100/1000−1 會得
      // 0.10000000000000009，恰達門檻與略高於門檻分不開）
      if (base > 0 &&
          latestMargin * 100 >=
              base * (100 + ChipScoringParams.marginIncreasePctThreshold)) {
        adj += ChipScoringParams.marginIncreasePenalty;
      }
    }

    // 融券方向：依券資比判斷多空意涵
    if (shortIncreasingDays >= ChipScoringParams.shortIncreaseMinDays) {
      final latest = history.last;
      final margin = latest.marginBalance ?? 0;
      final short = latest.shortBalance ?? 0;
      final shortMarginRatio = margin > 0 ? (short / margin * 100) : 0.0;

      if (shortMarginRatio > ChipScoringParams.highShortMarginRatio) {
        // 券資比高：融券高且近期多數日增加 → 軋空潛力大
        adj += ChipScoringParams.shortIncreaseBonus;
      } else if (shortMarginRatio < ChipScoringParams.lowShortMarginRatio) {
        // 券資比低：新空單建立居多 → 偏空
        adj += ChipScoringParams.shortIncreaseLowRatioPenalty;
      } else {
        // 中等券資比：方向不明，維持小幅加分
        adj += ChipScoringParams.shortIncreaseBonus ~/ 2;
      }
    }

    return adj;
  }

  // ==================================================
  // 4. 當沖
  // ==================================================

  /// 傳入的 [history] 須已按日期升冪排序
  int _dayTradingAdjustment(List<DayTradingEntry> history) {
    if (history.isEmpty) return 0;

    final latestRatio = history.last.dayTradingRatio ?? 0;

    // 當沖比例過高 = 投機性強 = 偏空
    if (latestRatio >= ChipScoringParams.dayTradingHighThresholdPct) {
      return ChipScoringParams.dayTradingHighPenalty;
    }
    return 0;
  }

  // ==================================================
  // 5. 持股集中度
  // ==================================================

  /// 集中度可計算的前提:至少一列大戶級距、且大戶列的 percent 無缺值。
  ///
  /// 雙向計分後缺值的代價變重(2026-08-29):舊制 null 頂多少加分,現在
  /// 部分加總會把「缺值」算成低集中 → 扣分;同理「整包只有小級距列」的
  /// 加總 0% 不是「極度分散」而是資料不完整。兩者都判為不可計算——
  /// 調整回 0,measuredDomains 也不計入。
  bool _concentrationMeasurable(List<HoldingDistributionEntry> entries) {
    var hasLarge = false;
    for (final entry in entries) {
      if (_isLargeHolder(entry.level)) {
        if (entry.percent == null) return false;
        hasLarge = true;
      }
    }
    return hasLarge;
  }

  int _concentrationAdjustment(List<HoldingDistributionEntry> entries) {
    if (!_concentrationMeasurable(entries)) return 0;

    // 大戶持股佔比加總(跨級距:400-600、600-800、800-1,000、1,000以上)
    double largeHolderPercent = 0;
    for (final entry in entries) {
      if (_isLargeHolder(entry.level)) {
        largeHolderPercent += entry.percent!;
      }
    }

    // 百分位對稱五帶(門檻依據見 ChipScoringParams 的重量法註解)
    if (largeHolderPercent >=
        ChipScoringParams.concentrationVeryHighThresholdPct) {
      return ChipScoringParams.concentrationVeryHighBonus;
    }
    if (largeHolderPercent >= ChipScoringParams.concentrationHighThresholdPct) {
      return ChipScoringParams.concentrationHighBonus;
    }
    if (largeHolderPercent <=
        ChipScoringParams.concentrationVeryLowThresholdPct) {
      return ChipScoringParams.concentrationVeryLowPenalty;
    }
    if (largeHolderPercent <= ChipScoringParams.concentrationLowThresholdPct) {
      return ChipScoringParams.concentrationLowPenalty;
    }
    return 0;
  }

  static final _levelRegExp = RegExp(r'(\d+)');

  bool _isLargeHolder(String level) {
    // 台灣持股分級中的大戶級距：400-600、600-800、800-1,000、1,000以上
    if (level.contains('以上')) return true;
    // 嘗試解析第一個數字
    final match = _levelRegExp.firstMatch(level.replaceAll(',', ''));
    if (match != null) {
      final num = int.tryParse(match.group(1)!) ?? 0;
      return num >= ChipScoringParams.largeHolderMinLot;
    }
    return false;
  }

  // ==================================================
  // 6. 內部人持股
  // ==================================================

  /// 傳入的 [history] 須已按日期升冪排序
  int _insiderAdjustment(List<InsiderHoldingEntry> history) {
    if (history.isEmpty) return 0;

    final latest = history.last;

    int adj = 0;

    // 質押比警示
    final pledge = latest.pledgeRatio ?? 0;
    if (pledge >= ChipScoringParams.pledgeHighThresholdPct) {
      adj += ChipScoringParams.insiderPledgePenalty;
    }

    // 持股變動：最新資料月的股數增減占發行股數的百分點，未達門檻或算不出
    // 來不加減
    final changePct = insiderChangePct(
      latest.sharesChange,
      latest.sharesIssued,
    );
    if (changePct != null) {
      if (changePct >= FundamentalParams.insiderMinChangePct) {
        adj += ChipScoringParams.insiderBuyBonus; // 內部人買進
      } else if (changePct <= -FundamentalParams.insiderMinChangePct) {
        adj += ChipScoringParams.insiderSellPenalty; // 內部人賣出
      }
    }

    return adj;
  }

  // ==================================================
  // 法人態度判定
  // ==================================================

  /// 傳入的 [history] 須已按日期升冪排序
  InstitutionalAttitude _deriveAttitude(List<DailyInstitutionalEntry> history) {
    if (history.isEmpty) return InstitutionalAttitude.neutral;

    final recent = history.length > 5
        ? history.sublist(history.length - 5)
        : history;

    double totalNet = 0;
    int buyDays = 0;
    int sellDays = 0;

    for (final entry in recent) {
      final net = (entry.foreignNet ?? 0) + (entry.investmentTrustNet ?? 0);
      totalNet += net;
      if (net > 0) buyDays++;
      if (net < 0) sellDays++;
    }

    if (buyDays >= 4 && totalNet > 0) {
      return InstitutionalAttitude.aggressiveBuy;
    }
    if (buyDays >= 3 && totalNet > 0) return InstitutionalAttitude.moderateBuy;
    if (sellDays >= 4 && totalNet < 0) {
      return InstitutionalAttitude.aggressiveSell;
    }
    if (sellDays >= 3 && totalNet < 0) {
      return InstitutionalAttitude.moderateSell;
    }
    return InstitutionalAttitude.neutral;
  }
}
