import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:daredevil/core/constants/app_routes.dart';
import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/core/utils/error_display.dart';
import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/price_limit.dart';
import 'package:daredevil/presentation/providers/live_price_provider.dart';
import 'package:daredevil/presentation/providers/live_quote_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/widgets/live_quote_scope.dart';
import 'package:daredevil/presentation/providers/pinned_thesis_provider.dart';
import 'package:daredevil/presentation/providers/stock_detail_provider.dart';
import 'package:daredevil/presentation/widgets/stock_nav_bar.dart';
import 'package:daredevil/presentation/screens/stock_detail/browsing_neighbors.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/alerts_tab.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/chip_tab.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/fundamentals/fundamentals_tab.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/insider_tab.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/news_tab.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/technical/technical_tab.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/ai_summary_card.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/stock_detail_header.dart';
import 'package:daredevil/presentation/widgets/empty_state.dart';
import 'package:daredevil/presentation/widgets/frosted_bar.dart';
import 'package:daredevil/presentation/widgets/shimmer_loading.dart';
import 'package:daredevil/presentation/widgets/fill_remaining_scrollable.dart';

/// 個股詳情畫面 - 以分頁顯示完整股票資訊
class StockDetailScreen extends ConsumerStatefulWidget {
  const StockDetailScreen({
    super.key,
    required this.symbol,
    this.browsingSymbols = const [],
  });

  final String symbol;

  /// 從哪個清單點進來：那個清單由上到下的代號，上一檔／下一檔照它走。
  /// 不是從清單進來（搜尋、通知、新聞、行事曆…）就是空的
  final List<String> browsingSymbols;

  @override
  ConsumerState<StockDetailScreen> createState() => _StockDetailScreenState();
}

class _StockDetailScreenState extends ConsumerState<StockDetailScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  /// 顯示中的 symbol。巡檢換股走 [_swapTo] **原地換**（不重建 route）：
  /// 外框（AppBar/分頁列/導航列）不 remount，只有內容區換資料——避免
  /// pushReplacement 整頁重建的閃屏。選中分頁跨換股保留（巡檢時停在
  /// 籌碼頁連續翻閱）。
  late String _symbol;

  /// 換股載入中的目標（顯示細進度條；載完才切換 [_symbol]，冷載入
  /// 期間保留舊內容不閃 shimmer）
  String? _pendingSymbol;

  @override
  void initState() {
    super.initState();
    _symbol = widget.symbol;
    _tabController = TabController(length: 6, vsync: this);
    Future.microtask(() {
      final notifier = ref.read(stockDetailProvider(widget.symbol).notifier);
      notifier.loadData();
      notifier.loadFundamentals();
    });
  }

  @override
  void didUpdateWidget(covariant StockDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // route 換了 symbol 但重用同一個 State 的少見情況（深連結等），防禦處理
    if (oldWidget.symbol != widget.symbol) {
      _symbol = widget.symbol;
      _pendingSymbol = null;
      Future.microtask(() {
        final notifier = ref.read(stockDetailProvider(widget.symbol).notifier);
        notifier.loadData();
        notifier.loadFundamentals();
      });
    }
  }

  /// 巡檢換股：先載新股資料（舊內容保留在畫面上），載完一次性切換。
  /// 連點時最後的目標勝出（guard 比對 [_pendingSymbol]）。
  ///
  /// 頁首的捲動位置留在原地，連續翻閱時不用每一檔都重捲一次；每檔的頁首
  /// 高度不同，由 [_KeepTabBarPinnedPhysics] 讓分頁列貼在頂端。
  Future<void> _swapTo(String target) async {
    if (target == _symbol || target == _pendingSymbol) return;
    setState(() => _pendingSymbol = target);
    final notifier = ref.read(stockDetailProvider(target).notifier);
    await Future.wait([notifier.loadData(), notifier.loadFundamentals()]);
    if (!mounted || _pendingSymbol != target) return;
    setState(() {
      _symbol = target;
      _pendingSymbol = null;
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 只 watch scaffold 需要的欄位，避免 loading flag 變動觸發全頁 rebuild
    final provider = stockDetailProvider(_symbol);
    final isLoading = ref.watch(provider.select((s) => s.loading.isLoading));
    final error = ref.watch(provider.select((s) => s.error));
    final hasContent = ref.watch(provider.select((s) => s.hasContent));
    final stockName = ref.watch(provider.select((s) => s.stockName));
    final isInWatchlist = ref.watch(provider.select((s) => s.isInWatchlist));
    final priceChangeRaw = ref.watch(provider.select((s) => s.priceChange));
    final theme = Theme.of(context);
    // 只取正負號:build 刻意只 watch 少數欄位,watch 整個合併結果會讓
    // 整頁每輪報價(15 秒)都重建
    final liveSign = ref.watch(
      stockDetailLivePriceProvider(
        _symbol,
      ).select((m) => m.showsLivePrice ? m.changePercent?.sign : null),
    );
    final market = ref.watch(provider.select((s) => s.stockMarket));
    // 登記的「是否已有今天正式資料」跟現在有關:跨過午夜等邊界時重算
    ref.watch(liveQuoteBoundaryProvider);
    final officialDate = ref.watch(
      provider.select((s) => s.price.latestPrice?.date),
    );

    // 依漲跌幅動態漸層
    // 漸層方向與上方區塊同一個來源(用即時報價時跟著即時)
    final priceChange = liveSign ?? priceChangeRaw ?? 0;
    final isPositive = priceChange > 0;
    final isNegative = priceChange < 0;

    final bgGradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        if (isPositive)
          AppTheme.upColor.withValues(alpha: 0.15)
        else if (isNegative)
          AppTheme.downColor.withValues(alpha: 0.15)
        else
          theme.colorScheme.surface,
        theme.colorScheme.surface,
        theme.colorScheme.surface,
      ],
      stops: const [0.0, 0.3, 1.0],
    );

    final neighbors = browsingNeighbors(widget.browsingSymbols, _symbol);

    return Scaffold(
      // 巡檢導航列：從清單（自選/今日/掃描…）進入時提供上一檔/下一檔，
      // _swapTo 原地換股（route 不動 → 返回鍵仍回到來源清單）。不是從
      // 清單進入時 neighbors 為 null、整列不顯示。
      bottomNavigationBar: neighbors == null
          ? const SizedBox.shrink()
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 換股載入中：細進度條（舊內容保留、不閃 shimmer）
                if (_pendingSymbol != null)
                  const LinearProgressIndicator(minHeight: 2),
                StockNavBar(
                  prev: neighbors.prev,
                  next: neighbors.next,
                  position: neighbors.position,
                  total: neighbors.total,
                  onNavigate: _swapTo,
                ),
              ],
            ),
      body: LiveQuoteScope(
        registrations: [
          if (market != null)
            LiveQuoteRegistration(
              symbol: _symbol,
              market: market,
              hasOfficialToday:
                  officialDate != null &&
                  DateContext.isSameDay(
                    officialDate,
                    ref.read(appClockProvider).now(),
                  ),
            ),
        ],
        child: Container(
          decoration: BoxDecoration(gradient: bgGradient),
          // 已有內容時的重載（背景 epoch）保留畫面：shimmer 與整頁錯誤只給
          // 沒有內容的情況，重載失敗改以 app bar 下方的 banner 顯示
          child: isLoading && !hasContent
              ? const SafeArea(child: StockDetailShimmer())
              : error != null && !hasContent
              ? SafeArea(
                  child: FillRemainingScrollable(
                    child: ErrorDisplay.isNetworkError(error)
                        ? EmptyStates.networkError(
                            onRetry: () => ref
                                .read(stockDetailProvider(_symbol).notifier)
                                .loadData(),
                          )
                        : EmptyStates.error(
                            message: error,
                            onRetry: () => ref
                                .read(stockDetailProvider(_symbol).notifier)
                                .loadData(),
                          ),
                  ),
                )
              : CustomScrollView(
                  // 不接整頁共用的 [PrimaryScrollController]
                  primary: false,
                  // 捲到頭就停，不回彈
                  physics: const _KeepTabBarPinnedPhysics(
                    parent: ClampingScrollPhysics(),
                  ),
                  // 捲的只有頁首，不顯示捲軸
                  scrollBehavior: ScrollConfiguration.of(
                    context,
                  ).copyWith(scrollbars: false),
                  slivers: [
                    // App Bar（毛玻璃：blur 下方內容，半透質感又不會疊影穿透）
                    SliverAppBar(
                      pinned: true,
                      floating: true,
                      backgroundColor: Colors.transparent,
                      surfaceTintColor: Colors.transparent,
                      flexibleSpace: const FrostedBackground(),
                      title: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _symbol,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (stockName != null)
                            Text(
                              stockName,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                      actions: [
                        // 釘選論點（出場層 Phase 2）：mode 由 dominant 規則推斷
                        Consumer(
                          builder: (context, ref, _) {
                            final pinned = ref.watch(
                              pinnedThesisProvider.select(
                                (s) => s.value?.isPinned(_symbol) ?? false,
                              ),
                            );
                            return IconButton(
                              tooltip: 'thesis.pinTooltip'.tr(),
                              icon: Icon(
                                pinned
                                    ? Icons.push_pin
                                    : Icons.push_pin_outlined,
                              ),
                              onPressed: () async {
                                final notifier = ref.read(
                                  pinnedThesisProvider.notifier,
                                );
                                final active = ref
                                    .read(pinnedThesisProvider)
                                    .value
                                    ?.active
                                    .where((t) => t.symbol == _symbol)
                                    .toList();
                                try {
                                  if (active != null && active.isNotEmpty) {
                                    await notifier.cancel(active.first.id);
                                  } else {
                                    await notifier.pin(_symbol);
                                  }
                                } on StateError catch (e) {
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(e.message)),
                                  );
                                }
                              },
                            );
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.compare_arrows),
                          onPressed: () {
                            context.push(AppRoutes.compare, extra: [_symbol]);
                          },
                          tooltip: 'comparison.compare'.tr(),
                        ),
                        IconButton(
                          icon: Icon(
                            isInWatchlist ? Icons.star : Icons.star_border,
                            color: isInWatchlist ? Colors.amber : null,
                          ),
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            try {
                              await ref
                                  .read(stockDetailProvider(_symbol).notifier)
                                  .toggleWatchlist();
                            } catch (e) {
                              if (!mounted) return;
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(
                                    e is StateError
                                        ? e.message
                                        : ErrorDisplay.message(e),
                                  ),
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                          },
                          tooltip: isInWatchlist
                              ? 'stock.removeFromWatchlist'.tr()
                              : 'stock.addToWatchlist'.tr(),
                        ),
                      ],
                    ),

                    if (error != null)
                      SliverToBoxAdapter(
                        child: MaterialBanner(
                          content: Text(error),
                          leading: const Icon(Icons.error_outline),
                          actions: [
                            TextButton(
                              onPressed: () => ref
                                  .read(stockDetailProvider(_symbol).notifier)
                                  .loadData(),
                              child: Text('common.retry'.tr()),
                            ),
                            TextButton(
                              onPressed: () => ref
                                  .read(stockDetailProvider(_symbol).notifier)
                                  .clearError(),
                              child: Text('common.dismiss'.tr()),
                            ),
                          ],
                        ),
                      ),

                    // 股票標題
                    SliverToBoxAdapter(
                      child: Consumer(
                        builder: (context, ref, _) {
                          final headerData = ref.watch(
                            provider.select(
                              (s) => StockHeaderData.fromState(s),
                            ),
                          );
                          final merged = ref.watch(
                            stockDetailLivePriceProvider(_symbol),
                          );
                          final center = ref.watch(liveQuoteCenterProvider);
                          final flashOn = ref.watch(
                            settingsProvider.select((s) => s.priceFlash),
                          );
                          final limitOn = ref.watch(
                            settingsProvider.select((s) => s.limitAlerts),
                          );
                          final live = StockHeaderLive.from(
                            merged: merged,
                            state: center,
                            flashEnabled: flashOn,
                            now: ref.read(appClockProvider).now(),
                          );
                          final limit = limitOn
                              ? PriceLimit.statusOf(
                                  changePercent:
                                      live?.changePercent ??
                                      headerData.priceChange,
                                  price: live?.price ?? headerData.latestClose,
                                  limitUp: merged.live?.limitUp,
                                  limitDown: merged.live?.limitDown,
                                  limitUpLocked:
                                      merged.live?.isLimitUpLocked ?? false,
                                  limitDownLocked:
                                      merged.live?.isLimitDownLocked ?? false,
                                )
                              : PriceLimitStatus.none;
                          return StockDetailHeader(
                            // 原地換股時整塊重建:沿用的閃色狀態會把新代號
                            // 帶著的(使用者沒看到的)事件當成變動閃一次
                            key: ValueKey(_symbol),
                            data: headerData,
                            symbol: _symbol,
                            live: live,
                            limitStatus: limit,
                          );
                        },
                      ),
                    ),

                    // AI 智慧分析摘要
                    SliverToBoxAdapter(child: AiSummaryCard(symbol: _symbol)),

                    // Tab Bar（毛玻璃，與 App Bar 一致）
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _TabBarDelegate(
                        tabController: _tabController,
                        theme: theme,
                      ),
                    ),

                    _SliverFillBelowPinnedBars(
                      child: TabBarView(
                        controller: _tabController,
                        children: [
                          // key 綁 symbol：Chip/Insider/Fundamentals 是 initState
                          // 載入型，原地換股需 remount 才會載新股資料
                          TechnicalTab(
                            key: ValueKey('tech-$_symbol'),
                            symbol: _symbol,
                          ),
                          ChipTab(
                            key: ValueKey('chip-$_symbol'),
                            symbol: _symbol,
                          ),
                          InsiderTab(
                            key: ValueKey('insider-$_symbol'),
                            symbol: _symbol,
                          ),
                          FundamentalsTab(
                            key: ValueKey('fund-$_symbol'),
                            symbol: _symbol,
                          ),
                          StockNewsTab(
                            key: ValueKey('news-$_symbol'),
                            symbol: _symbol,
                          ),
                          AlertsTab(
                            key: ValueKey('alerts-$_symbol'),
                            symbol: _symbol,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// 分頁內容：填滿分頁列以下到畫面底部的空間。
///
/// 跟 [SliverFillRemaining] 只差在算進可捲動距離的高度：扣掉前面釘在頂端的列
/// （App Bar、分頁列）。照整個畫面的高度算的話，分頁列貼到 App Bar 下面之後
/// 頁首還能再捲那兩列的高度，把分頁內容推到它們底下、蓋住最上面一段。
class _SliverFillBelowPinnedBars extends SingleChildRenderObjectWidget {
  const _SliverFillBelowPinnedBars({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSliverFillBelowPinnedBars();
}

class _RenderSliverFillBelowPinnedBars
    extends RenderSliverFillRemainingWithScrollable {
  @override
  void performLayout() {
    super.performLayout();
    final viewport = parent! as RenderViewportBase;
    var pinnedBars = 0.0;
    for (
      var sliver = viewport.childBefore(this);
      sliver != null;
      sliver = viewport.childBefore(sliver)
    ) {
      pinnedBars += sliver.geometry!.maxScrollObstructionExtent;
    }
    geometry = geometry!.copyWith(
      scrollExtent: math.max(
        0,
        constraints.viewportMainAxisExtent - pinnedBars,
      ),
    );
  }
}

/// 分頁列貼在頂端（頁首捲到底）時，上面的頁首變高變矮都留在最底。
///
/// 不處理的話，頁首一變高，分頁列就會被推下來。每檔的頁首高度不同，有些
/// 資料（規則準確度、缺少資料的提示）換股之後才到，所以不能只在換股當下
/// 補一次。
class _KeepTabBarPinnedPhysics extends ScrollPhysics {
  const _KeepTabBarPinnedPhysics({super.parent});

  @override
  _KeepTabBarPinnedPhysics applyTo(ScrollPhysics? ancestor) =>
      _KeepTabBarPinnedPhysics(parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    // 捲過頭被夾回最底時，算出來的位置可能因浮點誤差比最底小一點點
    if (newPosition.pixels >=
        oldPosition.maxScrollExtent - precisionErrorTolerance) {
      return newPosition.maxScrollExtent;
    }
    return super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
  }
}

/// 固定式 Tab bar 的 SliverPersistentHeaderDelegate
class _TabBarDelegate extends SliverPersistentHeaderDelegate {
  const _TabBarDelegate({required this.tabController, required this.theme});

  static const double height = 48;

  final TabController tabController;
  final ThemeData theme;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return FrostedBackground(
      child: TabBar(
        controller: tabController,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        labelColor: theme.colorScheme.primary,
        unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
        indicatorColor: theme.colorScheme.primary,
        indicatorSize: TabBarIndicatorSize.label,
        labelStyle: const TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: DesignTokens.fontSizeMd,
        ),
        unselectedLabelStyle: const TextStyle(
          fontWeight: FontWeight.normal,
          fontSize: DesignTokens.fontSizeMd,
        ),
        tabs: [
          Tab(text: 'stockDetail.tabTechnical'.tr()),
          Tab(text: 'stockDetail.tabChip'.tr()),
          Tab(text: 'stockDetail.tabInsider'.tr()),
          Tab(text: 'stockDetail.tabFundamentals'.tr()),
          Tab(text: 'stockDetail.tabNews'.tr()),
          Tab(text: 'stockDetail.tabAlerts'.tr()),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _TabBarDelegate oldDelegate) {
    return tabController != oldDelegate.tabController ||
        theme != oldDelegate.theme;
  }
}
