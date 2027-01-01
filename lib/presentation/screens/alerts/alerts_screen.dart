import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:daredevil/core/utils/error_display.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/theme/semantic_colors.dart';
import 'package:daredevil/core/utils/responsive_helper.dart';
import 'package:daredevil/core/utils/search_text.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/widgets/alert_type_icon.dart';
import 'package:daredevil/presentation/widgets/pinned_thesis_section.dart';
import 'package:daredevil/presentation/providers/alert_live_provider.dart';
import 'package:daredevil/presentation/providers/live_price_provider.dart';
import 'package:daredevil/presentation/providers/price_alert_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/widgets/alert_distance_text.dart';
import 'package:daredevil/presentation/widgets/empty_state.dart';
import 'package:daredevil/presentation/widgets/live_quote_scope.dart';
import 'package:daredevil/presentation/widgets/price_alert_dialog.dart';
import 'package:daredevil/presentation/widgets/shimmer_loading.dart';
import 'package:daredevil/presentation/widgets/themed_refresh_indicator.dart';
import 'package:daredevil/presentation/widgets/fill_remaining_scrollable.dart';
import 'package:daredevil/core/theme/design_tokens.dart';

/// 價格警示管理畫面
class AlertsScreen extends ConsumerStatefulWidget {
  const AlertsScreen({super.key});

  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      ref.read(priceAlertProvider.notifier).loadAlerts();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(priceAlertProvider);
    final theme = Theme.of(context);
    // 登記的「是否已有今天正式資料」跟現在有關:跨過午夜等邊界時重算
    ref.watch(liveQuoteBoundaryProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text('alert.title'.tr()),
        actions: [
          // 每日更新已會自動重算（UpdateService._refreshTrailingAlertsFailSafe）；
          // 這顆是手動入口——剛加完自選股、或想立刻看到結果時用。
          IconButton(
            icon: const Icon(Icons.stairs_outlined),
            tooltip: 'alert.trailingRefresh'.tr(),
            onPressed: state.isLoading ? null : _refreshTrailingAlerts,
          ),
          // 放標題列、不用右下角的浮動按鈕：每檔的開關都在清單右側，浮在
          // 上面的按鈕會蓋住開關
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: 'alert.create'.tr(),
            onPressed: () => _showAddAlertDialog(context),
          ),
        ],
      ),
      // 論點失效 section（出場層 Phase 2）置頂：與價格警示獨立的資料源，
      // 價格警示空/載入中也要能看到失效通知；空狀態自身零噪音。
      // 距現價多少(2026-10-06):畫面開著時登記有價位提醒的股票,關掉就停
      body: LiveQuoteScope(
        registrations: alertRegistrations(
          state,
          ref.read(appClockProvider).now(),
        ),
        child: Column(
          children: [
            const PinnedThesisSection(invalidatedOnly: true),
            Consumer(
              builder: (context, ref, _) {
                final status = ref.watch(alertsLiveHeaderProvider);
                if (status == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      status,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                );
              },
            ),
            Expanded(child: _buildAlertBody(state, theme)),
          ],
        ),
      ),
    );
  }

  /// 依均線階梯重算自動提醒（手動設定的不動，保證在 TrailingMaAlertService）
  Future<void> _refreshTrailingAlerts() async {
    final count = await ref
        .read(priceAlertProvider.notifier)
        .refreshTrailingAlerts();
    if (!mounted) return;

    // error 已由 notifier 寫進 state 並顯示，這裡不重複報一次
    if (ref.read(priceAlertProvider).error != null) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          count > 0
              ? 'alert.trailingRefreshDone'.tr(namedArgs: {'count': '$count'})
              : 'alert.trailingRefreshEmpty'.tr(),
        ),
      ),
    );
  }

  Widget _buildAlertBody(PriceAlertState state, ThemeData theme) {
    return state.isLoading && state.alerts.isEmpty
        ? const GenericListShimmer(itemCount: 5)
        : state.error != null && state.alerts.isEmpty
        ? FillRemainingScrollable(
            child: ErrorDisplay.isNetworkError(state.error!)
                ? EmptyStates.networkError(
                    onRetry: () =>
                        ref.read(priceAlertProvider.notifier).loadAlerts(),
                  )
                : EmptyStates.error(
                    message: state.error!,
                    onRetry: () =>
                        ref.read(priceAlertProvider.notifier).loadAlerts(),
                  ),
          )
        : state.alerts.isEmpty
        ? _buildEmptyState()
        : Column(
            children: [
              if (state.error != null)
                MaterialBanner(
                  content: Text(state.error!),
                  leading: const Icon(Icons.error_outline),
                  actions: [
                    TextButton(
                      onPressed: () =>
                          ref.read(priceAlertProvider.notifier).loadAlerts(),
                      child: Text('common.retry'.tr()),
                    ),
                    TextButton(
                      onPressed: () =>
                          ref.read(priceAlertProvider.notifier).clearError(),
                      child: Text('common.dismiss'.tr()),
                    ),
                  ],
                ),
              Expanded(
                child: _buildAlertsList(
                  state.alerts,
                  state.stockNames,
                  state.unmonitorableSymbols,
                  theme,
                ),
              ),
            ],
          );
  }

  Widget _buildEmptyState() {
    return FillRemainingScrollable(
      child: EmptyState(
        icon: Icons.notifications_off_outlined,
        title: 'alert.noAlerts'.tr(),
        subtitle: 'alert.noAlertsListHint'.tr(),
      ),
    );
  }

  Widget _buildAlertsList(
    List<PriceAlertEntry> alerts,
    Map<String, String> stockNames,
    Set<String> unmonitorableSymbols,
    ThemeData theme,
  ) {
    // 依股票代號分組警示
    final groupedAlerts = <String, List<PriceAlertEntry>>{};
    for (final alert in alerts) {
      groupedAlerts.putIfAbsent(alert.symbol, () => []).add(alert);
    }

    final horizontalPadding = context.responsiveHorizontalPadding;

    return ThemedRefreshIndicator(
      onRefresh: () => ref.read(priceAlertProvider.notifier).loadAlerts(),
      child: ListView.builder(
        padding: EdgeInsets.symmetric(
          horizontal: horizontalPadding,
          vertical: 16,
        ),
        itemCount: groupedAlerts.length,
        itemBuilder: (context, index) {
          final symbol = groupedAlerts.keys.elementAt(index);
          final symbolAlerts = groupedAlerts[symbol]!;

          return Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 股票標題
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(12),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          // 不用 AppTheme.primaryColor：那是深色主題的亮藍，
                          // 淺色主題的白字疊上去看不清楚
                          color: theme.colorScheme.primary,
                          borderRadius: BorderRadius.circular(
                            DesignTokens.radiusXs,
                          ),
                        ),
                        child: Text(
                          symbol,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.onPrimary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      // 名稱:只顯示代碼的話,提醒一多就認不出是哪一檔
                      // (2026-08-08 實機回報)。查不到名稱時整段省略,
                      // 不要顯示空白或代碼重複。
                      if (stockNames[symbol] != null) ...[
                        Flexible(
                          child: Text(
                            stockNames[symbol]!,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Text(
                        'alert.countLabel'.tr(
                          namedArgs: {'count': '${symbolAlerts.length}'},
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),

                // 警示列表
                ...symbolAlerts.asMap().entries.map((entry) {
                  final alertIndex = entry.key;
                  final alert = entry.value;
                  return _buildAlertTile(
                    alert,
                    stockNames[alert.symbol],
                    theme,
                    alertIndex,
                    unmonitorable: unmonitorableSymbols.contains(alert.symbol),
                  );
                }),
              ],
            ),
          );
          // 這裡刻意沒有 entrance 動畫：ListView.builder 的 item 是捲進畫面
          // 才建構的，把 `.animate().fadeIn(delay: 50ms * index)` 寫在
          // itemBuilder 裡等於**每次捲動都重播一次淡入**，而且越後面延遲越長
          // （第 36 筆 1750ms）——實機回報「下捲很不順暢」。自選股與掃描頁
          // 只對前段做（清單前 10 筆、上限 450ms；Grid 前 20 筆、上限
          // 570ms）；本頁筆數多，整個拿掉。守門：alerts_screen_test 的
          // 「清單項目不得有 entrance 動畫」。
        },
      ),
    );
  }

  Widget _buildAlertTile(
    PriceAlertEntry alert,
    String? stockName,
    ThemeData theme,
    int index, {
    required bool unmonitorable,
  }) {
    final alertType = AlertType.fromValue(alert.alertType);
    final isActive = alert.isActive;
    final wasTriggered = alert.triggeredAt != null;

    return Dismissible(
      key: Key('alert_${alert.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 16),
        color: theme.colorScheme.error,
        child: Icon(Icons.delete, color: theme.colorScheme.onError),
      ),
      confirmDismiss: (_) async {
        return await _confirmDelete(alert);
      },
      onDismissed: (_) async {
        await ref.read(priceAlertProvider.notifier).deleteAlert(alert.id);
        final alertState = ref.read(priceAlertProvider);
        if (alertState.error != null) {
          ref.read(priceAlertProvider.notifier).clearError();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(alertState.error!),
                behavior: SnackBarBehavior.floating,
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
            );
          }
        } else if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('alert.deleted'.tr()),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      },
      child: ListTile(
        onTap: () => showCreatePriceAlertDialog(
          context: context,
          symbol: alert.symbol,
          // 編輯路徑原本沒傳名稱,於是對話框標題只有代碼——而「新增」
          // 路徑一直有傳。同一個資訊在兩條路徑不一致(2026-08-08 實機)
          stockName: stockName,
          existingAlert: alert,
        ),
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: _getAlertColor(alertType, theme).withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(DesignTokens.radiusMd),
          ),
          child: Icon(
            alertType.icon,
            color: _getAlertColor(alertType, theme),
            size: 20,
          ),
        ),
        title: Text(
          getAlertDescription(alert, alertType),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w500,
            decoration: wasTriggered ? TextDecoration.lineThrough : null,
            color: wasTriggered ? theme.colorScheme.onSurfaceVariant : null,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (alert.note?.isNotEmpty ?? false)
              Text(
                alert.note!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            // 距現價多少(只在啟用中、未觸發的價位提醒;中性灰字)。無法監控的
            // 不顯示:提醒永遠不會響,「已達到」會讓人以為它還在盯
            if (!unmonitorable)
              Consumer(
                builder: (context, ref, _) {
                  final distance = AlertDistanceText.forAlert(
                    alert,
                    ref.watch(alertLivePriceProvider(alert.symbol)).price,
                  );
                  if (distance == null) return const SizedBox.shrink();
                  return Text(
                    distance,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  );
                },
              ),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    // inactive tint 用 outline 而非 onSurfaceVariant——OSV
                    // 當 tint 時 OSV 文字對合成底在深色主題僅 4.47:1
                    color: wasTriggered
                        ? AppTheme.warningColor.withValues(alpha: 0.2)
                        : isActive
                        ? AppTheme.successColor.withValues(alpha: 0.2)
                        : theme.colorScheme.outline.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(DesignTokens.radiusXs),
                    border: Border.all(
                      color: wasTriggered
                          ? AppTheme.warningColor.withValues(alpha: 0.5)
                          : isActive
                          ? AppTheme.successColor.withValues(alpha: 0.5)
                          : theme.colorScheme.outline.withValues(alpha: 0.3),
                      width: 1,
                    ),
                  ),
                  child: Text(
                    wasTriggered
                        ? 'alert.triggered'.tr()
                        : isActive
                        ? 'alert.active'.tr()
                        : 'alert.inactive'.tr(),
                    // 疊色底上的文字不得與 tint 同色（合成後 1.8~4.3:1）
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: wasTriggered
                          ? WarningColors.onTintFor(theme.brightness)
                          : isActive
                          ? (theme.brightness == Brightness.light
                                ? QualityColors.brandOnLight
                                : QualityColors.brandOnDecorative)
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                // 「每日自動」標示：使用者看不出哪些會被重算改寫、哪些是自己
                // 設的（實機提問「他又是怎麼判斷誰是手動的」）。標籤刻意講
                // **什麼時候**而非只講「自動」——後續追問「是我不用點重算也會
                // 自動更新的意思嗎」正是這個歧義。用中性 outline 而非狀態色：
                // 它是來源標註，不該與啟用/已觸發競爭。
                if (alert.managedBy != null) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(
                        DesignTokens.radiusXs,
                      ),
                      border: Border.all(
                        color: theme.colorScheme.outline.withValues(alpha: 0.4),
                        width: 1,
                      ),
                    ),
                    child: Text(
                      'alert.trailingManaged'.tr(),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
                // 主檔查不到/已下市 → monitor 永遠解析不到這檔,提醒不會
                // 響。release build 的 AppLogger 全等級靜默,這顆徽章是唯一
                // 可見訊號,而唯一能修的人(刪掉或改代號)就是看這個畫面的
                // 人(2026-08-29 review)。只標啟用中的:停用的本來就不在
                // 監控隊列,標了反而暗示「打開就能監控」。
                if (isActive && unmonitorable) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.warningColor.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(
                        DesignTokens.radiusXs,
                      ),
                      border: Border.all(
                        color: AppTheme.warningColor.withValues(alpha: 0.5),
                        width: 1,
                      ),
                    ),
                    child: Text(
                      'alert.unmonitorable'.tr(),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: WarningColors.onTintFor(theme.brightness),
                      ),
                    ),
                  ),
                ],
                if (wasTriggered && alert.triggeredAt != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    _formatDateTime(alert.triggeredAt!),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
        trailing: Switch(
          value: isActive,
          onChanged: wasTriggered
              ? null
              : (value) {
                  HapticFeedback.lightImpact();
                  ref
                      .read(priceAlertProvider.notifier)
                      .toggleAlert(alert.id, value);
                },
        ),
      ),
    );
  }

  Color _getAlertColor(AlertType type, ThemeData theme) {
    // 三個分支的色值都需要依主題解析：AppTheme.primaryColor 恆為深色版
    // 品牌亮色（淺色底不過圖形 3:1 門檻），downColor 恆為 #2ED573（對白底
    // 1.93:1）。改走主題 primary 與 PriceColors.downFor。
    final primaryColor = theme.colorScheme.primary;
    final downColor = PriceColors.downFor(theme.brightness);
    return switch (type) {
      // above/below 走中性色(2026-08-16)：它們表達的是「提醒會在跌破還是
      // 突破時響」，不是股價漲跌。原本借用 upColor/downColor，與自選股卡片的
      // 趨勢箭頭撞成同一種視覺語言——均線階梯讓每檔強勢股都掛 BELOW 之後，
      // 「一片綠」變成常態而那些其實多在上漲。紅綠是股價語意保留區
      // (`semantic_colors.dart`)，守門測試在 alerts_screen_test。
      //
      // 其餘型別不動：week52High/Low 等本來就是股價事件，紅綠用得其所；
      // crossAboveMa/crossBelowMa 共用 timeline 圖示，顏色是唯一的方向線索。
      AlertType.above || AlertType.below => primaryColor,
      AlertType.breakResistance ||
      AlertType.week52High ||
      AlertType.kdGoldenCross ||
      AlertType.crossAboveMa => AppTheme.upColor,
      AlertType.breakSupport ||
      AlertType.week52Low ||
      AlertType.kdDeathCross ||
      AlertType.crossBelowMa => downColor,
      AlertType.changePct ||
      AlertType.volumeSpike ||
      AlertType.volumeAbove ||
      AlertType.rsiOverbought ||
      AlertType.rsiOversold => primaryColor,
      AlertType.revenueYoySurge ||
      AlertType.highDividendYield ||
      AlertType.peUndervalued ||
      AlertType.insiderBuying => AppTheme.upColor,
      // 注意／處置／內部人賣出／高質押：偏空事件，走跌色（綠）
      AlertType.tradingWarning ||
      AlertType.tradingDisposal ||
      AlertType.insiderSelling ||
      AlertType.highPledgeRatio => downColor,
    };
  }

  String _formatDateTime(DateTime dt) {
    return '${dt.month}/${dt.day} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  Future<bool> _confirmDelete(PriceAlertEntry alert) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('common.delete'.tr()),
        content: Text('alert.deleteConfirm'.tr()),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(backgroundColor: AppTheme.errorColor),
            child: Text('common.delete'.tr()),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  /// 顯示新增價格警示的對話框
  Future<void> _showAddAlertDialog(BuildContext context) async {
    final db = ref.read(databaseProvider);

    final symbol = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _StockSymbolInputDialog(db: db),
    );

    if (symbol == null || !mounted) return;

    // 取得對話框用的股票資訊
    final results = await Future.wait([
      db.getStock(symbol),
      db.getLatestPrice(symbol),
    ]);

    if (!context.mounted) return;

    final stock = results[0] as StockMasterEntry?;
    final latestPrice = results[1] as DailyPriceEntry?;

    final created = await showCreatePriceAlertDialog(
      context: context,
      symbol: symbol,
      stockName: stock?.name,
      latestPrice: latestPrice,
      market: stock?.market,
    );

    if (created == true) {
      ref.read(priceAlertProvider.notifier).loadAlerts();
    }
  }
}

/// 股票代號輸入對話框（獨立 StatefulWidget）
/// 確保 TextEditingController 透過 State 生命週期正確管理
class _StockSymbolInputDialog extends StatefulWidget {
  const _StockSymbolInputDialog({required this.db});

  final AppDatabase db;

  @override
  State<_StockSymbolInputDialog> createState() =>
      _StockSymbolInputDialogState();
}

class _StockSymbolInputDialogState extends State<_StockSymbolInputDialog> {
  final _controller = TextEditingController();
  bool _isSearching = false;
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final input = SearchText.normalize(_controller.text).toUpperCase();
    if (input.isEmpty) return;

    setState(() {
      _isSearching = true;
      _errorText = null;
    });

    try {
      final stock = await widget.db.getStock(input);
      if (!mounted) return;

      // 已下市(不在交易所名單)不會再有價格,提醒不會觸發:這裡就擋下
      final error = switch (stock) {
        null => 'alert.stockNotFound'.tr(),
        StockMasterEntry(isActive: false) => 'alert.delisted'.tr(),
        _ => null,
      };
      if (error == null) {
        Navigator.pop(context, input);
      } else {
        setState(() {
          _isSearching = false;
          _errorText = error;
        });
      }
    } catch (e) {
      AppLogger.warning('AlertsScreen', '搜尋股票失敗', e);
      if (mounted) {
        setState(() {
          _isSearching = false;
          _errorText = ErrorDisplay.message(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('alert.selectStock'.tr()),
      content: TextField(
        controller: _controller,
        decoration: InputDecoration(
          labelText: 'alert.stockSymbol'.tr(),
          hintText: 'alert.stockSymbolHint'.tr(),
          errorText: _errorText,
          border: const OutlineInputBorder(),
        ),
        autofocus: true,
        enabled: !_isSearching,
        textCapitalization: TextCapitalization.characters,
        onSubmitted: (_) => _search(),
      ),
      actions: [
        TextButton(
          onPressed: _isSearching ? null : () => Navigator.pop(context),
          child: Text('common.cancel'.tr()),
        ),
        FilledButton(
          onPressed: _isSearching ? null : _search,
          child: _isSearching
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text('common.next'.tr()),
        ),
      ],
    );
  }
}
