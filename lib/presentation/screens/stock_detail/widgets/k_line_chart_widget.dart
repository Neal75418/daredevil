import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:k_chart_plus/k_chart_plus.dart';

// k_chart_plus 也匯出名為 `S` 的類別，需前綴避免衝突
import 'package:daredevil/core/l10n/app_strings.dart' as l10n;
import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/theme/indicator_colors.dart';
import 'package:daredevil/core/theme/semantic_colors.dart';
import 'package:daredevil/core/utils/number_formatter.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/domain/services/price_restorer.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/technical/chart_indicators.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/chart_indicator_styles.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/chart_indicators_for_render.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/k_chart_detail_popup.dart';

/// 使用 k_chart_plus 套件的 K 線圖 Widget，
/// 支援 MA、BOLL、SAR、RSI、KDJ、MACD、WR、CCI 指標。
///
/// 2026-08-03 升級至 k_chart_plus 1.0.4，修掉 1.0.3 的兩個缺陷：
/// 1. `MainRenderer.drawMaLine` 寫死 `if (i == 3) break;`——**第四條均線
///    (MA60) 的線從來沒有被畫到 canvas**，只有圖例文字被畫出來
/// 2. `ChartColors.getMAColor` 用 `index % 3` 循環三色——MA60 的圖例
///    撞回 MA5 的藍色
///
/// 代價（已知、可接受）：1.0.4 的 [KChartStyle] 樣式欄位改為 final 硬編碼，
/// 原本的 `topPadding=30` / `candleLineWidth=1.5` 等微調回到套件預設值。
class KLineChartWidget extends StatefulWidget {
  const KLineChartWidget({
    super.key,
    required this.priceHistory,
    this.mainIndicators = const {ChartMainIndicator.ma},
    this.secondaryIndicators = const {},
    this.maDayList = kTechnicalMaDayList,
    this.height = 400,
    this.visibleCount,
  });

  /// 價格歷史（完整，未依顯示區間截斷）
  final List<DailyPriceEntry> priceHistory;
  final Set<ChartMainIndicator> mainIndicators;
  final Set<ChartSecondaryIndicator> secondaryIndicators;
  final List<int> maDayList;
  final double height;

  /// 只顯示最後 N 根 K 棒（null＝全部）。
  ///
  /// **指標在完整歷史上計算，之後才截尾顯示** —— 呼叫端若自行把
  /// `priceHistory` 先截短再傳進來，MA60 在 3M 視圖只會剩幾個有效點、
  /// 1M 視圖完全算不出來（60 日均線需要 60 根 bar）。
  final int? visibleCount;

  @override
  State<KLineChartWidget> createState() => _KLineChartWidgetState();
}

class _KLineChartWidgetState extends State<KLineChartWidget> {
  List<KLineEntity> _kLineData = [];

  /// 畫出來的第一根收盤，停牌分割、減資過的換算成最後一天的價位
  /// （[PriceRestorer]）；K 棒仍是原始價格，只有摘要的期間漲跌用它
  double _firstRestoredClose = 0;

  @override
  void initState() {
    super.initState();
    _buildKLineData();
  }

  @override
  void didUpdateWidget(KLineChartWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 指標選取集合刻意**不在**重算條件內(2026-08-05 複審 High #2):
    // 呼叫端 toggle 是就地改同一個 Set 實例,identity 比較永不觸發——
    // 1.0.3 時無害(套件無條件算全部指標),1.0.4 只算傳入清單後變成
    // 「切換指標畫面空白」的迴歸。修法回到 1.0.3 的哲學:資料一律算
    // **全部**指標(8 指標 × 數百根 K 成本趨近零),選取只決定畫哪些
    // ——整個 bug class 從結構上消失。
    if (oldWidget.priceHistory != widget.priceHistory ||
        oldWidget.visibleCount != widget.visibleCount ||
        oldWidget.maDayList != widget.maDayList) {
      _buildKLineData();
    }
  }

  void _buildKLineData() {
    if (widget.priceHistory.isEmpty) {
      setState(() {
        _kLineData = [];
      });
      return;
    }

    // 將 DailyPriceEntry 轉換為 KLineEntity
    // k_chart_plus requires data sorted from oldest to newest
    final sortedHistory = List<DailyPriceEntry>.from(widget.priceHistory)
      ..sort((a, b) => a.date.compareTo(b.date));

    final kLineData = <KLineEntity>[];
    final rawEntries = <DailyPriceEntry>[];
    final restored = PriceRestorer.restore(sortedHistory);
    final restoredCloses = <double>[];
    for (final (i, entry) in sortedHistory.indexed) {
      if (entry.open != null &&
          entry.high != null &&
          entry.low != null &&
          entry.close != null) {
        final bar = restored[i];
        kLineData.add(
          KLineEntity.fromCustom(
            time: bar.date.millisecondsSinceEpoch,
            open: bar.open!,
            high: bar.high!,
            low: bar.low!,
            close: bar.close!,
            vol: bar.volume ?? 0,
          ),
        );
        rawEntries.add(entry);
        restoredCloses.add(bar.close!);
      }
    }

    // 指標在**完整歷史**上計算（值存進每個 entity）再截尾顯示——
    // 1M/3M 視圖的每根 K 都帶完整歷史算出的 MA60;且一律算全部指標
    // (見 didUpdateWidget 註解)。
    //
    // 停牌分割、減資過的先用還原後的價格算，指標才不會拿兩種價位一起算；再把畫在
    // K 棒上的換回那根當天的價位，K 棒仍是原始價格。
    if (kLineData.isNotEmpty) {
      DataUtil.calculateAll(kLineData, _allMainIndicators, _allSecondaries);
    }
    for (final (i, raw) in rawEntries.indexed) {
      _toRawPrices(kLineData[i], raw);
    }

    // 漲跌欄位=跟前一天比(2026-08-05 複審 Medium #7):套件的
    // calculateAll 不填 change/ratio,浮層 fallback close−open 是
    // 「當日 K 內」語意——跳空日方向會反(昨收100 開95 收98 顯示 +3)。
    // app 手上有完整排序歷史,直接補正;算不出來的留 null,浮層顯 --。
    //
    // 有漲跌價差就用它（跟頁頭同一個算法）：除權息、分割、減資那天的前一根
    // 收盤是舊的價位，不能直接相減。
    for (var i = 0; i < kLineData.length; i++) {
      final close = kLineData[i].close;
      final change =
          rawEntries[i].priceChange ??
          (i == 0 ? null : close - kLineData[i - 1].close);
      if (change == null) continue;
      final reference = close - change;
      kLineData[i].change = change;
      kLineData[i].ratio = reference <= 0 ? null : change / reference * 100;
    }

    final visible = widget.visibleCount;
    final shown = (visible != null && visible < kLineData.length)
        ? kLineData.sublist(kLineData.length - visible)
        : kLineData;

    setState(() {
      _kLineData = shown;
      _firstRestoredClose = shown.isEmpty
          ? 0
          : restoredCloses[kLineData.length - shown.length];
    });
  }

  /// 把 [k] 從還原後的價位換回 [raw] 當天的價位：開高低收照原始值，畫在 K 棒上的
  /// 均線、布林、SAR 乘上比例。
  ///
  /// MACD 不換回去：副圖有自己的刻度，換了會讓分割前後的柱子差好幾倍、後面的扁成
  /// 一條線。RSI、KDJ、威廉、CCI 是比率，換價位不影響
  static void _toRawPrices(KLineEntity k, DailyPriceEntry raw) {
    final scale = k.close > 0 ? raw.close! / k.close : 1.0;
    double? scaled(double? value) => value == null ? null : value * scale;
    k
      ..open = raw.open!
      ..high = raw.high!
      ..low = raw.low!
      ..close = raw.close!
      ..maValueList = [
        for (final v in k.maValueList ?? const <double>[]) v * scale,
      ]
      ..sar = scaled(k.sar);
    final boll = k.boll;
    if (boll == null) return;
    boll
      ..up = scaled(boll.up)
      ..mid = scaled(boll.mid)
      ..dn = scaled(boll.dn)
      ..BOLLMA = scaled(boll.BOLLMA);
  }

  /// 計算用:一律全部指標(樣式不影響計算值)
  List<MainIndicator> get _allMainIndicators => [
    MAIndicator(calcParams: widget.maDayList),
    BOLLIndicator(),
    SARIndicator(),
  ];

  List<SecondaryIndicator> get _allSecondaries => [
    MACDIndicator(),
    KDJIndicator(),
    RSIIndicator(),
    WRIndicator(),
    CCIIndicator(),
  ];

  /// 繪製用:依選取過濾+帶 app 樣式(集中於 [ChartIndicatorStyles],
  /// 副圖色彩守門見 chart_secondary_styles_test)。一律用 `App` 開頭的
  /// 指標:套件自己的會把數字寫錯(見 chart_indicators_for_render)
  List<SecondaryIndicator> _secondariesForRender(Brightness b) => [
    if (widget.secondaryIndicators.contains(ChartSecondaryIndicator.macd))
      AppMACDIndicator(indicatorStyle: ChartIndicatorStyles.macdFor(b)),
    if (widget.secondaryIndicators.contains(ChartSecondaryIndicator.kdj))
      AppKDJIndicator(indicatorStyle: ChartIndicatorStyles.kdjFor(b)),
    if (widget.secondaryIndicators.contains(ChartSecondaryIndicator.rsi))
      AppRSIIndicator(indicatorStyle: ChartIndicatorStyles.rsiFor(b)),
    if (widget.secondaryIndicators.contains(ChartSecondaryIndicator.wr))
      AppWRIndicator(indicatorStyle: ChartIndicatorStyles.wrFor(b)),
    if (widget.secondaryIndicators.contains(ChartSecondaryIndicator.cci))
      AppCCIIndicator(indicatorStyle: ChartIndicatorStyles.cciFor(b)),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = context.isDark;
    final chartBg = isDark
        ? IndicatorColors.chartDarkBackground
        : SemanticColors.lightBackground;

    if (_kLineData.isEmpty) {
      return Container(
        height: widget.height,
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(DesignTokens.radiusLg),
        ),
        child: Center(
          child: Text(
            'stockDetail.noKlineData'.tr(),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    // 依主題設定圖表顏色（1.0.4 的 KChartColors 只保留背景/K 棒/格線等
    // 共用色；各指標的線色移到自己的 IndicatorStyle）
    final chartColors = KChartColors(
      bgColor: chartBg,
      kLineColor: theme.colorScheme.primary,
      gridColor: theme.colorScheme.outlineVariant.withValues(alpha: 0.1),
      upColor: AppTheme.upColor, // 台股慣例：紅漲
      dnColor: AppTheme.downColor, // 綠跌
      volColor: theme.colorScheme.primary.withValues(alpha: 0.5),
      volUpColor: AppTheme.upColor,
      volDnColor: AppTheme.downColor,
      defaultTextColor: theme.colorScheme.onSurfaceVariant,
      nowPriceUpColor: AppTheme.upColor,
      nowPriceDnColor: AppTheme.downColor,
      selectBorderColor: theme.colorScheme.outlineVariant,
      selectFillColor: theme.colorScheme.surfaceContainerHighest,
      crossColor: theme.colorScheme.onSurfaceVariant,
      crossTextColor: theme.colorScheme.onSurface,
      maxColor: AppTheme.upColor,
      minColor: AppTheme.downColor,
    );

    // 繪製用的指標實例：同一組 calcParams、換上主題色
    final mainForRender = <MainIndicator>[
      if (widget.mainIndicators.contains(ChartMainIndicator.ma))
        AppMAIndicator(
          calcParams: widget.maDayList,
          indicatorStyle: ChartIndicatorStyles.maFor(theme.brightness),
        ),
      if (widget.mainIndicators.contains(ChartMainIndicator.boll))
        AppBOLLIndicator(),
      if (widget.mainIndicators.contains(ChartMainIndicator.sar))
        AppSARIndicator(),
    ];

    // 計算圖表摘要資訊供無障礙使用
    final summary = _buildChartSummary();

    return Semantics(
      label: summary,
      hint: 'stockDetail.chartHint'.tr(),
      child: Container(
        height: widget.height,
        decoration: BoxDecoration(
          color: chartBg,
          borderRadius: BorderRadius.circular(DesignTokens.radiusXl),
          // 以細框線定義圖表區域
          border: Border.all(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.2),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (context, constraints) => KChartWidget(
            _kLineData,
            _ChartStyle(constraints.maxWidth),
            chartColors,
            isTrendLine: false,
            mainIndicators: mainForRender,
            secondaryIndicators: _secondariesForRender(theme.brightness),
            volHidden: false,
            isLine: false,
            isTapShowInfoDialog: true,
            hideGrid: false,
            showNowPrice: true,
            showInfoDialog: true,
            materialInfoDialog: true,
            mBaseHeight: widget.height - 50,
            fixedLength: 2,
            detailBuilder: (entity) => KChartDetailPopup(entity: entity),
          ),
        ),
      ),
    );
  }

  /// 建立圖表摘要供無障礙使用
  String _buildChartSummary() {
    if (_kLineData.isEmpty) {
      return 'stockDetail.noKlineData'.tr();
    }

    final last = _kLineData.last;

    // 計算期間內的最高和最低價
    double high = last.high;
    double low = last.low;
    for (final entity in _kLineData) {
      if (entity.high > high) high = entity.high;
      if (entity.low < low) low = entity.low;
    }

    // 計算漲跌幅
    final changePercent = _firstRestoredClose > 0
        ? (last.close / _firstRestoredClose - 1) * 100
        : 0.0;
    // 以「實際播報出來的數字」（2 位）判方向，走三分法：平盤與捨入歸零
    // 都播報「持平」，避免出現「上漲 0.00%」這種自相矛盾的播報。
    final trend = l10n.S.priceChangeLabel(
      AppNumberFormat.roundForDisplay(changePercent, 2),
    );

    return 'stockDetail.chartSummary'.tr(
      namedArgs: {
        'days': _kLineData.length.toString(),
        'high': high.toStringAsFixed(2),
        'low': low.toStringAsFixed(2),
        'close': last.close.toStringAsFixed(2),
        'trend': trend,
        'change': changePercent.abs().toStringAsFixed(2),
      },
    );
  }
}

/// 時間軸與十字線的日期寫成 2026/12/31；不給的話套件寫成 26-12-31。
///
/// 套件在每條直格線下面各寫一個日期，預設 4 欄、5 個日期。年份寫四位之後，
/// 圖窄到手機的寬度時前兩個會黏在一起，改成 3 欄
class _ChartStyle extends KChartStyle {
  const _ChartStyle(this._chartWidth) : super(const [yyyy, '/', mm, '/', dd]);

  static const double _narrowWidth = 400;

  final double _chartWidth;

  @override
  int get gridColumns => _chartWidth < _narrowWidth ? 3 : super.gridColumns;
}
