import 'dart:math';

import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/market_session.dart';
import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/services/analysis/support_resistance_service.dart';
import 'package:daredevil/domain/services/insider_signal.dart';
import 'package:daredevil/domain/services/ohlcv_data.dart';
import 'package:daredevil/domain/services/price_restorer.dart';
import 'package:daredevil/domain/services/technical_indicator_service.dart';

/// 警示評估所需的上下文資料
class AlertEvaluationContext {
  const AlertEvaluationContext({
    required this.currentPrices,
    required this.priceChanges,
    required this.volumeDataMap,
    required this.priceHistoryMap,
    required this.indicatorDataMap,
    required this.warningSymbols,
    required this.disposalSymbols,
    this.revenueYoyMap = const {},
    this.dividendYieldMap = const {},
    this.peRatioMap = const {},
    this.insiderStatusMap = const {},
    this.pledgeRatioMap = const {},
  });

  final Map<String, double> currentPrices;
  final Map<String, double> priceChanges;
  final Map<String, List<DailyPriceEntry>> volumeDataMap;

  /// 原始價格，要含沒成交的列；分割、減資由 [AlertEvaluationService] 換算。
  /// 至少要有最後一列往回 [RuleParams.historyRequiredDays] 天；讀不滿的整檔不給
  final Map<String, List<DailyPriceEntry>> priceHistoryMap;

  /// RSI、KD 用的近期價格，從最後一列往回取固定天數，其餘同 [priceHistoryMap]
  final Map<String, List<DailyPriceEntry>> indicatorDataMap;
  final Set<String> warningSymbols;
  final Set<String> disposalSymbols;

  /// 營收年增率（%）
  final Map<String, double> revenueYoyMap;

  /// 現金殖利率（%）
  final Map<String, double> dividendYieldMap;

  /// 本益比
  final Map<String, double> peRatioMap;

  /// 董監連續減持／顯著增持狀態（見 `computeInsiderStatus`）
  final Map<String, InsiderStatus> insiderStatusMap;

  /// 質押比例（%）
  final Map<String, double> pledgeRatioMap;
}

/// 評估價格警示條件的 Domain 服務
///
/// 從 UserDaoMixin 中抽取，修正分層違規 — 技術指標計算
/// 應屬於 Domain 層，而非 Data Access 層。
class AlertEvaluationService {
  AlertEvaluationService({
    TechnicalIndicatorService? indicatorService,
    SupportResistanceService? srService,
  }) : _indicatorService = indicatorService ?? TechnicalIndicatorService(),
       _srService = srService ?? SupportResistanceService();

  final TechnicalIndicatorService _indicatorService;
  final SupportResistanceService _srService;

  /// evaluator switch 中有實作的警示類型字串
  ///
  /// 使用 [AlertParams] 常數，與 presentation 層 AlertType.value 保持同步
  static const implementedTypes = {
    AlertParams.typeAbove,
    AlertParams.typeBelow,
    AlertParams.typeChangePct,
    AlertParams.typeVolumeSpike,
    AlertParams.typeVolumeAbove,
    AlertParams.typeWeek52High,
    AlertParams.typeWeek52Low,
    AlertParams.typeRsiOverbought,
    AlertParams.typeRsiOversold,
    AlertParams.typeKdGoldenCross,
    AlertParams.typeKdDeathCross,
    AlertParams.typeCrossAboveMa,
    AlertParams.typeCrossBelowMa,
    AlertParams.typeTradingWarning,
    AlertParams.typeTradingDisposal,
    // Phase 3: 進階警示類型
    AlertParams.typeBreakResistance,
    AlertParams.typeBreakSupport,
    AlertParams.typeRevenueYoySurge,
    AlertParams.typeHighDividendYield,
    AlertParams.typePeUndervalued,
    AlertParams.typeInsiderSelling,
    AlertParams.typeInsiderBuying,
    AlertParams.typeHighPledgeRatio,
  };

  /// 根據當前市場資料評估所有啟用中的警示
  ///
  /// 拿之前的價格比的（52 週高低、支撐壓力、RSI、KD、均線），停牌分割、減資之前
  /// 的先換算成後來的價位（[PriceRestorer]）；不然 0053 一拆八之後每天都算成 RSI
  /// 超賣，提醒響一次就停用了。除權息不換算，跟 K 線圖的均線一致。
  ///
  /// 突破支撐壓力、52 週新高新低、KD 與均線穿越是某一天收盤發生的事：拿那天的
  /// 收盤跟那天以前的價格比。這幾種加上漲跌幅、爆量、成交量高於，提醒要在那天
  /// 收盤前就設好（[_wasSetBeforeClose]），不然看到了才設的提醒一設就響。
  ///
  /// 回傳已觸發的警示，以及應自動停用的未實作警示類型 ID
  /// （舊版 DB 資料）。
  ({
    List<PriceAlertEntry> triggered,
    List<int> unimplementedIds,
    List<String> skippedNoPrice,
  })
  evaluateAlerts(
    List<PriceAlertEntry> activeAlerts,
    AlertEvaluationContext context,
  ) {
    final triggered = <PriceAlertEntry>[];
    final unimplementedIds = <int>[];
    final skippedNoPrice = <String>[];
    final priceHistoryMap = _restored(context.priceHistoryMap);
    final indicatorDataMap = _restored(context.indicatorDataMap);

    for (final alert in activeAlerts) {
      // 未實作的警示類型不依賴 price data，直接收集並跳過
      if (!implementedTypes.contains(alert.alertType)) {
        AppLogger.warning(
          'AlertEvaluationService',
          '未實作的警示類型: ${alert.alertType} (symbol=${alert.symbol})，將自動停用',
        );
        unimplementedIds.add(alert.id);
        continue;
      }

      final currentPrice = context.currentPrices[alert.symbol];
      if (currentPrice == null) {
        // 靜默稽核 #10:部分同步/停牌讓當日價格缺席時,連 KD/量能這類
        // 不必然依賴現價的警示也一併跳過——計數上報,「沒響」與「沒被
        // 評估」不得不可分
        skippedNoPrice.add(alert.symbol);
        continue;
      }

      final priceChange = context.priceChanges[alert.symbol];
      bool shouldTrigger = false;

      switch (alert.alertType) {
        case AlertParams.typeAbove:
          shouldTrigger = currentPrice >= alert.targetValue;
        case AlertParams.typeBelow:
          shouldTrigger = currentPrice <= alert.targetValue;
        case AlertParams.typeChangePct:
          // 沒有價格歷史的是停牌很久的，漲跌幅是停牌前那天的
          final priceHistory = priceHistoryMap[alert.symbol];
          if (priceChange != null &&
              priceHistory != null &&
              priceHistory.isNotEmpty) {
            shouldTrigger =
                _wasSetBeforeClose(alert, priceHistory.last.date) &&
                priceChange.abs() >= alert.targetValue;
          }
        case AlertParams.typeVolumeSpike:
          final volumeData = context.volumeDataMap[alert.symbol];
          if (volumeData != null && volumeData.isNotEmpty) {
            shouldTrigger =
                _wasSetBeforeClose(alert, volumeData.last.date) &&
                _checkVolumeSpike(volumeData, currentPrice, priceChange);
          }
        case AlertParams.typeVolumeAbove:
          final volumeData = context.volumeDataMap[alert.symbol];
          if (volumeData != null && volumeData.isNotEmpty) {
            shouldTrigger =
                _wasSetBeforeClose(alert, volumeData.last.date) &&
                _checkVolumeAbove(volumeData.last, alert.targetValue);
          }
        case AlertParams.typeWeek52High:
          final priceHistory = priceHistoryMap[alert.symbol];
          if (priceHistory != null && priceHistory.isNotEmpty) {
            shouldTrigger =
                _wasSetBeforeClose(alert, priceHistory.last.date) &&
                _checkWeek52High(priceHistory, currentPrice);
          }
        case AlertParams.typeWeek52Low:
          final priceHistory = priceHistoryMap[alert.symbol];
          if (priceHistory != null && priceHistory.isNotEmpty) {
            shouldTrigger =
                _wasSetBeforeClose(alert, priceHistory.last.date) &&
                _checkWeek52Low(priceHistory, currentPrice);
          }
        case AlertParams.typeRsiOverbought:
          final indicatorData = indicatorDataMap[alert.symbol];
          if (indicatorData != null && indicatorData.isNotEmpty) {
            shouldTrigger = _checkRsiOverbought(
              indicatorData,
              alert.targetValue,
            );
          }
        case AlertParams.typeRsiOversold:
          final indicatorData = indicatorDataMap[alert.symbol];
          if (indicatorData != null && indicatorData.isNotEmpty) {
            shouldTrigger = _checkRsiOversold(indicatorData, alert.targetValue);
          }
        case AlertParams.typeKdGoldenCross:
          final indicatorData = indicatorDataMap[alert.symbol];
          if (indicatorData != null && indicatorData.isNotEmpty) {
            shouldTrigger = _checkKdGoldenCross(alert, indicatorData);
          }
        case AlertParams.typeKdDeathCross:
          final indicatorData = indicatorDataMap[alert.symbol];
          if (indicatorData != null && indicatorData.isNotEmpty) {
            shouldTrigger = _checkKdDeathCross(alert, indicatorData);
          }
        case AlertParams.typeCrossAboveMa:
          final priceHistory = priceHistoryMap[alert.symbol];
          if (priceHistory != null && priceHistory.isNotEmpty) {
            shouldTrigger = _crossedMa(
              alert,
              priceHistory,
              alert.targetValue.toInt(),
              up: true,
            );
          }
        case AlertParams.typeCrossBelowMa:
          final priceHistory = priceHistoryMap[alert.symbol];
          if (priceHistory != null && priceHistory.isNotEmpty) {
            shouldTrigger = _crossedMa(
              alert,
              priceHistory,
              alert.targetValue.toInt(),
              up: false,
            );
          }
        case AlertParams.typeTradingWarning:
          shouldTrigger = context.warningSymbols.contains(alert.symbol);
        case AlertParams.typeTradingDisposal:
          shouldTrigger = context.disposalSymbols.contains(alert.symbol);

        // Phase 3: 進階警示類型
        case AlertParams.typeBreakResistance:
          final priceHistory = priceHistoryMap[alert.symbol];
          if (priceHistory != null && priceHistory.isNotEmpty) {
            final (_, resistance) = _levelsBeforeLastDay(priceHistory);
            shouldTrigger =
                _wasSetBeforeClose(alert, priceHistory.last.date) &&
                resistance != null &&
                currentPrice > resistance;
          }
        case AlertParams.typeBreakSupport:
          final priceHistory = priceHistoryMap[alert.symbol];
          if (priceHistory != null && priceHistory.isNotEmpty) {
            final (support, _) = _levelsBeforeLastDay(priceHistory);
            shouldTrigger =
                _wasSetBeforeClose(alert, priceHistory.last.date) &&
                support != null &&
                currentPrice < support;
          }
        case AlertParams.typeRevenueYoySurge:
          final yoy = context.revenueYoyMap[alert.symbol];
          if (yoy != null) {
            // targetValue 為門檻百分比（預設 30%）
            shouldTrigger = yoy >= alert.targetValue;
          }
        case AlertParams.typeHighDividendYield:
          final yield_ = context.dividendYieldMap[alert.symbol];
          if (yield_ != null) {
            shouldTrigger = yield_ >= alert.targetValue;
          }
        case AlertParams.typePeUndervalued:
          final pe = context.peRatioMap[alert.symbol];
          if (pe != null && pe > 0) {
            shouldTrigger = pe <= alert.targetValue;
          }
        case AlertParams.typeInsiderSelling:
          shouldTrigger =
              context.insiderStatusMap[alert.symbol]?.hasSellingStreak ?? false;
        case AlertParams.typeInsiderBuying:
          shouldTrigger =
              context.insiderStatusMap[alert.symbol]?.hasSignificantBuying ??
              false;
        case AlertParams.typeHighPledgeRatio:
          final ratio = context.pledgeRatioMap[alert.symbol];
          if (ratio != null) {
            // 不讀 targetValue：此類型不需目標值，但舊版對話框會把預填現價
            // 存進來（質押比 ≥850% 永不觸發）。
            shouldTrigger = ratio >= AlertParams.highPledgeRatioPct;
          }

        default:
          // 防禦：implementedTypes 與 switch 不同步時的安全網
          // 既然 switch 沒有處理邏輯，應視為未實作並自動停用
          AppLogger.warning(
            'AlertEvaluationService',
            'switch 未處理的警示類型: ${alert.alertType} (symbol=${alert.symbol})，將自動停用',
          );
          unimplementedIds.add(alert.id);
      }

      if (shouldTrigger) {
        triggered.add(alert);
      }
    }

    return (
      triggered: triggered,
      unimplementedIds: unimplementedIds,
      skippedNoPrice: skippedNoPrice,
    );
  }

  static Map<String, List<DailyPriceEntry>> _restored(
    Map<String, List<DailyPriceEntry>> prices,
  ) => prices.map((symbol, p) => MapEntry(symbol, PriceRestorer.restore(p)));

  /// [day] 收盤時 [alert] 是不是已經設好了（建立、編輯、重新啟用都算重新設）
  static bool _wasSetBeforeClose(PriceAlertEntry alert, DateTime day) =>
      alert.createdAt.isBefore(
        DateContext.normalize(
          day,
        ).add(const Duration(minutes: MarketSession.closeMinutes)),
      );

  /// 最後一列往回 [days] 天、不含最後一列
  static List<DailyPriceEntry> _beforeLastDay(
    List<DailyPriceEntry> prices, {
    required int days,
  }) {
    final from = prices.last.date.subtract(Duration(days: days));
    return [
      for (final p in prices.take(prices.length - 1))
        if (!p.date.isBefore(from)) p,
    ];
  }

  /// 到前一天為止的（支撐, 壓力）。算法與歷史長度都跟個股頁顯示的一樣
  /// （`DisplayLevels`）：長度不同，找到的關卡也會不同
  (double?, double?) _levelsBeforeLastDay(List<DailyPriceEntry> prices) =>
      _srService.findSupportResistance(
        _beforeLastDay(prices, days: RuleParams.historyRequiredDays),
      );

  // ==================================================
  // 警示檢查輔助方法 - 成交量警示
  // ==================================================

  /// 計算平均成交量（排除最新一天，計算前 20 個交易日）
  double? _calculateAverageVolume(List<DailyPriceEntry> prices) {
    if (prices.length < 2) return null; // 至少需要 2 筆資料（1 筆歷史 + 1 筆最新）

    // 排除最新一天，只計算歷史資料
    final historicalPrices = prices.sublist(0, prices.length - 1);

    final volumes = historicalPrices
        .map((p) => p.volume)
        .where((v) => v != null && v > 0)
        .map((v) => v!)
        .toList();

    if (volumes.isEmpty) return null;

    // 取最近 20 個交易日（排除今天後的）
    final recent = volumes.length > AlertParams.volumeSmaWindow
        ? volumes.sublist(volumes.length - AlertParams.volumeSmaWindow)
        : volumes;
    return recent.reduce((a, b) => a + b) / recent.length;
  }

  /// 檢查成交量爆量（量 ≥ [AlertParams.volumeSpikeMultiplier] 倍均量，
  /// 且漲跌幅 ≥ [AlertParams.volumeSpikeMinPriceChangePct]%）
  bool _checkVolumeSpike(
    List<DailyPriceEntry> prices,
    double currentPrice,
    double? priceChange,
  ) {
    if (prices.isEmpty) return false;

    final avgVolume = _calculateAverageVolume(prices);
    if (avgVolume == null) return false;

    final latestVolume = prices.last.volume;
    if (latestVolume == null || latestVolume <= 0) return false;

    final volumeSpike =
        latestVolume >= avgVolume * AlertParams.volumeSpikeMultiplier;
    final significantPriceChange =
        priceChange != null &&
        priceChange.abs() >= AlertParams.volumeSpikeMinPriceChangePct;

    return volumeSpike && significantPriceChange;
  }

  /// 檢查成交量高於目標值（[targetLots] 單位是張，DB 的 volume 單位是股）
  bool _checkVolumeAbove(DailyPriceEntry price, double targetLots) {
    final volume = price.volume;
    if (volume == null || volume <= 0) return false;
    return volume >= targetLots * RuleParams.sheetToShares;
  }

  // ==================================================
  // 警示檢查輔助方法 - 52 週警示
  // ==================================================

  // 近一年成交滿 [kNewHighLowMinHistoryDays] 天才判，天數跟大盤的新高新低家數用
  // 同一個：剛上市幾天的，之前的最高、最低很容易越過

  /// 收盤有沒有超過之前 52 週的最高價；只追平不算新高
  bool _checkWeek52High(List<DailyPriceEntry> prices, double currentPrice) {
    final highs = [
      for (final p in _beforeLastDay(
        prices,
        days: AlertParams.week52LookbackDays,
      ))
        ?p.high,
    ];
    return highs.length >= kNewHighLowMinHistoryDays &&
        currentPrice > highs.reduce(max);
  }

  /// 收盤有沒有低於之前 52 週的最低價；只追平不算新低
  bool _checkWeek52Low(List<DailyPriceEntry> prices, double currentPrice) {
    final lows = [
      for (final p in _beforeLastDay(
        prices,
        days: AlertParams.week52LookbackDays,
      ))
        ?p.low,
    ];
    return lows.length >= kNewHighLowMinHistoryDays &&
        currentPrice < lows.reduce(min);
  }

  // ==================================================
  // 警示檢查輔助方法 - RSI/KD 指標警示
  // ==================================================

  /// 檢查 RSI 超買（RSI >= 目標值，如 70）
  bool _checkRsiOverbought(List<DailyPriceEntry> prices, double targetRsi) {
    if (prices.length < AlertParams.rsiMinDataPoints) return false;

    final ohlcv = prices.extractOhlcv();
    if (ohlcv.closes.length < AlertParams.rsiMinDataPoints) return false;

    // 使用 TechnicalIndicatorService 計算 RSI（gapBefore 避免跨停牌缺口的
    // 價差被誤採計為單一交易日變動，產生虛假極端 RSI 觸發警示）
    final rsiValues = _indicatorService.calculateRSI(
      ohlcv.closes,
      period: 14,
      gapBefore: ohlcv.gapBefore,
    );

    final latestRsi = rsiValues.last;
    if (latestRsi == null) return false;

    return latestRsi >= targetRsi;
  }

  /// 檢查 RSI 超賣（RSI <= 目標值，如 30）
  bool _checkRsiOversold(List<DailyPriceEntry> prices, double targetRsi) {
    if (prices.length < AlertParams.rsiMinDataPoints) return false;

    final ohlcv = prices.extractOhlcv();
    if (ohlcv.closes.length < AlertParams.rsiMinDataPoints) return false;

    final rsiValues = _indicatorService.calculateRSI(
      ohlcv.closes,
      period: 14,
      gapBefore: ohlcv.gapBefore,
    );

    final latestRsi = rsiValues.last;
    if (latestRsi == null) return false;

    return latestRsi <= targetRsi;
  }

  /// 跟 [PriceEntryOhlcv.extractOhlcv] 留下的列一一對應的日期
  static List<DateTime> _ohlcvDates(List<DailyPriceEntry> prices) => [
    for (final p in prices)
      if (p.close != null && p.high != null && p.low != null) p.date,
  ];

  /// 檢查 KD 黃金交叉（K 上穿 D）
  ///
  /// 檢查最近 2 天內是否發生過黃金交叉。
  /// 簡化版本：只檢查交叉本身，不要求在低檔區。
  bool _checkKdGoldenCross(
    PriceAlertEntry alert,
    List<DailyPriceEntry> prices,
  ) {
    if (prices.length < AlertParams.kdMinDataPoints) return false;

    final ohlcv = prices.extractOhlcv();
    final highs = ohlcv.highs;
    final lows = ohlcv.lows;
    final closes = ohlcv.closes;
    final gapBefore = ohlcv.gapBefore;
    final dates = _ohlcvDates(prices);

    if (highs.length < 11) return false;

    final kd = _indicatorService.calculateKD(
      highs,
      lows,
      closes,
      kPeriod: 9,
      dPeriod: 3,
    );

    if (kd.k.length < 2 || kd.d.length < 2) return false;

    // 檢查最近 2 天內是否發生過黃金交叉
    final startIndex = kd.k.length >= 3 ? kd.k.length - 3 : 0;
    for (int i = startIndex; i < kd.k.length - 1; i++) {
      // i 與 i+1 之間若跨停牌缺口，i 並非真正的「前一交易日」，略過避免
      // 把跨數日的漂移誤判為交叉
      if (gapBefore[i + 1]) continue;
      if (!_wasSetBeforeClose(alert, dates[i + 1])) continue;

      final prevK = kd.k[i];
      final prevD = kd.d[i];
      final nextK = kd.k[i + 1];
      final nextD = kd.d[i + 1];

      if (prevK != null && prevD != null && nextK != null && nextD != null) {
        // K 上穿 D（前一天 K < D，今天 K >= D）
        if (prevK < prevD && nextK >= nextD) {
          return true;
        }
      }
    }

    return false;
  }

  /// 檢查 KD 死亡交叉（K 下穿 D）
  ///
  /// 檢查最近 2 天內是否發生過死亡交叉。
  /// 簡化版本：只檢查交叉本身，不要求在高檔區。
  bool _checkKdDeathCross(PriceAlertEntry alert, List<DailyPriceEntry> prices) {
    if (prices.length < AlertParams.kdMinDataPoints) return false;

    final ohlcv = prices.extractOhlcv();
    final highs = ohlcv.highs;
    final lows = ohlcv.lows;
    final closes = ohlcv.closes;
    final gapBefore = ohlcv.gapBefore;
    final dates = _ohlcvDates(prices);

    if (highs.length < 11) return false;

    final kd = _indicatorService.calculateKD(
      highs,
      lows,
      closes,
      kPeriod: 9,
      dPeriod: 3,
    );

    if (kd.k.length < 2 || kd.d.length < 2) return false;

    // 檢查最近 2 天內是否發生過死亡交叉
    final startIndex = kd.k.length >= 3 ? kd.k.length - 3 : 0;
    for (int i = startIndex; i < kd.k.length - 1; i++) {
      if (gapBefore[i + 1]) continue;
      if (!_wasSetBeforeClose(alert, dates[i + 1])) continue;

      final prevK = kd.k[i];
      final prevD = kd.d[i];
      final nextK = kd.k[i + 1];
      final nextD = kd.d[i + 1];

      if (prevK != null && prevD != null && nextK != null && nextD != null) {
        // K 下穿 D（前一天 K > D，今天 K <= D）
        if (prevK > prevD && nextK <= nextD) {
          return true;
        }
      }
    }

    return false;
  }

  // ==================================================
  // 警示檢查輔助方法 - 均線交叉警示
  // ==================================================

  /// 最近 2 天內有沒有哪一天收盤穿越 [maDays] 日線：[up] 是站上，否則跌破
  ///
  /// 站上是前一天在均線下、當天在均線上或剛好等於；跌破反過來。
  bool _crossedMa(
    PriceAlertEntry alert,
    List<DailyPriceEntry> prices,
    int maDays, {
    required bool up,
  }) {
    final traded = [
      for (final p in prices)
        if (p.close case final close?) (date: p.date, close: close),
    ];
    if (maDays < 1 || traded.length < maDays + 2) return false;

    final ma = _indicatorService.calculateSMA([
      for (final p in traded) p.close,
    ], maDays);
    // 收盤在均線的哪一邊，轉成「還沒穿越」是負的
    int side(int i) {
      final s = _sideOfMa(traded[i].close, ma[i]!);
      return up ? s : -s;
    }

    for (var i = traded.length - 2; i < traded.length; i++) {
      if (_wasSetBeforeClose(alert, traded[i].date) &&
          side(i - 1) < 0 &&
          side(i) >= 0) {
        return true;
      }
    }
    return false;
  }

  /// 收盤在均線上面是 1、下面是 -1、一樣高是 0
  static int _sideOfMa(double close, double ma) {
    final diff = close - ma;
    if (diff.abs() <= ma * _maTieTolerance) return 0;
    return diff > 0 ? 1 : -1;
  }

  /// 均線是加總再除出來的，跟收盤一樣高時尾數也會差一點。真的差一檔時，差距
  /// 至少是 0.01 ÷ 天數，比這個大得多
  static const _maTieTolerance = 1e-10;
}
