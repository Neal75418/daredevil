import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/app_routes.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/theme/semantic_colors.dart';
import 'package:daredevil/core/utils/error_display.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/core/utils/number_formatter.dart';
import 'package:daredevil/core/utils/responsive_helper.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/models/live_quote.dart';
import 'package:daredevil/domain/services/live_quote/live_quote_merge.dart';
import 'package:daredevil/presentation/providers/live_price_provider.dart';
import 'package:daredevil/presentation/providers/live_quote_provider.dart';
import 'package:daredevil/presentation/providers/portfolio_live_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/widgets/live_quote_scope.dart';
import 'package:daredevil/presentation/widgets/live_quote_status.dart';
import 'package:daredevil/presentation/widgets/price_flash.dart';
import 'package:daredevil/presentation/providers/portfolio_provider.dart';
import 'package:daredevil/presentation/screens/portfolio/widgets/add_transaction_sheet.dart';
import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/presentation/widgets/app_bottom_sheet.dart';

/// 持倉明細頁面
class PositionDetailScreen extends ConsumerWidget {
  const PositionDetailScreen({super.key, required this.symbol});

  final String symbol;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final portfolioState = ref.watch(portfolioProvider);
    final transactionsAsync = ref.watch(positionTransactionsProvider(symbol));

    final position = portfolioState.positions.where((p) => p.symbol == symbol);
    final pos = position.isNotEmpty ? position.first : null;
    // 登記的「是否已有今天正式資料」跟現在有關:跨過午夜等邊界時重算
    ref.watch(liveQuoteBoundaryProvider);
    final merged = ref.watch(portfolioLivePriceProvider(symbol));
    final center = ref.watch(liveQuoteCenterProvider);
    final flashOn = ref.watch(settingsProvider.select((s) => s.priceFlash));
    final livePos = pos == null || merged == null
        ? pos
        : pos.copyWithPrice(merged.price);
    final liveFlash = merged?.kind == MergedPriceKind.live
        ? merged?.live?.flash
        : null;
    final statusText = merged == null || merged.kind == MergedPriceKind.official
        ? null
        : LiveQuoteStatusRule.header(
            state: center,
            merged: [merged],
            intradayTime: merged.quoteTime,
            now: ref.read(appClockProvider).now(),
          )?.text();

    return Scaffold(
      appBar: AppBar(
        title: Text(
          pos != null ? '${pos.symbol} ${pos.stockName ?? ""}' : symbol,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.candlestick_chart_outlined),
            tooltip: 'portfolio.viewStockPage'.tr(),
            onPressed: () {
              // 上一檔、下一檔照持股清單的順序
              context.push(
                AppRoutes.stockDetail(symbol),
                extra: [for (final p in portfolioState.positions) p.symbol],
              );
            },
          ),
        ],
      ),
      body: LiveQuoteScope(
        registrations: pos == null
            ? const []
            : portfolioRegistrations([pos], ref.read(appClockProvider).now()),
        child: pos == null
            ? Center(child: Text('portfolio.noPositions'.tr()))
            : ListView(
                // 底部留給新增按鈕：最後一筆交易的金額捲得到按鈕上面
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  context.addButtonClearance,
                ),
                children: [
                  // 持倉資訊卡片
                  _buildPositionSummary(
                    theme,
                    livePos!,
                    flash: liveFlash,
                    flashEnabled: flashOn,
                    statusText: statusText,
                  ),
                  const SizedBox(height: 24),

                  // 交易紀錄標題；寬度不夠時按鈕換到下一行
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'portfolio.transactionHistory'.tr(),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      TextButton.icon(
                        key: const Key('recordAdjustmentButton'),
                        onPressed: () => showAppBottomSheet<void>(
                          context: context,
                          isScrollControlled: true,
                          useSafeArea: true,
                          builder: (_) => AddTransactionSheet(
                            initialSymbol: symbol,
                            adjustMode: true,
                          ),
                        ),
                        icon: const Icon(Icons.call_split, size: 18),
                        label: Text('portfolio.recordAdjustment'.tr()),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // 交易紀錄列表
                  transactionsAsync.when(
                    data: (txList) =>
                        _buildTransactionList(context, ref, theme, txList),
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (e, _) => Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          Text(
                            ErrorDisplay.message(e),
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                          const SizedBox(height: 8),
                          TextButton.icon(
                            onPressed: () => ref.invalidate(
                              positionTransactionsProvider(symbol),
                            ),
                            icon: const Icon(Icons.refresh, size: 18),
                            label: Text('common.retry'.tr()),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () {
          showAppBottomSheet(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (context) => AddTransactionSheet(initialSymbol: symbol),
          );
        },
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _buildPositionSummary(
    ThemeData theme,
    PortfolioPositionData pos, {
    LiveQuoteFlash? flash,
    bool flashEnabled = true,
    String? statusText,
  }) {
    // 依顯示精度捨入後判方向：平盤/微負值→中性色、不帶 +，與數字一致。
    final roundedPnl = AppNumberFormat.roundForDisplay(pos.unrealizedPnl, 0);
    // 已實現損益同樣依顯示精度（0 位）捨入後判方向——未賣出的持股
    // realizedPnl 恰為 0，不應著漲色。
    final roundedRealizedPnl = AppNumberFormat.roundForDisplay(
      pos.realizedPnl,
      0,
    );
    final pnlColor = roundedPnl == 0
        ? theme.colorScheme.onSurface
        : (roundedPnl > 0 ? AppTheme.upColor : AppTheme.downColor);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(DesignTokens.radiusXl),
      ),
      child: Column(
        children: [
          Row(
            children: [
              _InfoTile(
                label: 'portfolio.quantity'.tr(),
                value: 'portfolio.sharesDisplay'.tr(
                  namedArgs: {'count': AppNumberFormat.integer(pos.quantity)},
                ),
                theme: theme,
              ),
              _InfoTile(
                label: 'portfolio.avgCost'.tr(),
                value: AppNumberFormat.currency(pos.avgCost, decimals: 2),
                theme: theme,
              ),
              _InfoTile(
                label: 'portfolio.currentPrice'.tr(),
                value: AppNumberFormat.currency(
                  pos.currentPrice ?? 0,
                  decimals: 2,
                ),
                theme: theme,
                flash: flash,
                flashEnabled: flashEnabled,
              ),
            ],
          ),
          if (statusText != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  statusText,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          const Divider(height: 24),
          Row(
            children: [
              _InfoTile(
                label: 'portfolio.marketValue'.tr(),
                value: AppNumberFormat.currency(pos.marketValue),
                theme: theme,
              ),
              _InfoTile(
                label: 'portfolio.unrealizedPnl'.tr(),
                value: AppNumberFormat.signedInteger(pos.unrealizedPnl),
                theme: theme,
                valueColor: pnlColor,
              ),
              _InfoTile(
                label: '',
                value:
                    '(${AppNumberFormat.signedPercent(pos.unrealizedPnlPct, decimals: 1)})',
                theme: theme,
                valueColor: pnlColor,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _InfoTile(
                label: 'portfolio.realizedPnl'.tr(),
                value: AppNumberFormat.signedInteger(pos.realizedPnl),
                theme: theme,
                valueColor: roundedRealizedPnl == 0
                    ? theme.colorScheme.onSurface
                    : (roundedRealizedPnl > 0
                          ? AppTheme.upColor
                          : AppTheme.downColor),
              ),
              _InfoTile(
                label: 'portfolio.dividendIncome'.tr(),
                value: AppNumberFormat.signedCurrency(
                  pos.totalDividendReceived,
                ),
                theme: theme,
                valueColor: pos.totalDividendReceived > 0
                    ? AppTheme.upColor
                    : null,
              ),
              const Spacer(),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTransactionList(
    BuildContext context,
    WidgetRef ref,
    ThemeData theme,
    List<PortfolioTransactionEntry> txList,
  ) {
    if (txList.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Text(
            'portfolio.noTransactions'.tr(),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    // 倒序顯示（最新的在上面）
    final reversed = txList.reversed.toList();

    return Column(
      children: [
        for (final tx in reversed) ...[
          _TransactionRow(
            tx: tx,
            theme: theme,
            onEdit: () async {
              final result = await showAppBottomSheet<TransactionSheetResult>(
                context: context,
                isScrollControlled: true,
                useSafeArea: true,
                builder: (_) =>
                    AddTransactionSheet(initialSymbol: symbol, existingTx: tx),
              );
              if (result == TransactionSheetResult.delete && context.mounted) {
                await _confirmAndDelete(context, ref, theme, tx);
              }
            },
            onDelete: () => _confirmAndDelete(context, ref, theme, tx),
          ),
          const Divider(height: 1),
        ],
      ],
    );
  }

  /// 問過之後刪掉 [tx]，提示列帶「復原」
  Future<void> _confirmAndDelete(
    BuildContext context,
    WidgetRef ref,
    ThemeData theme,
    PortfolioTransactionEntry tx,
  ) async {
    // 先取好：「復原」可能在離開這一頁之後才按，那時 ref 與 context
    // 都不能用了
    final notifier = ref.read(portfolioProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('portfolio.deleteTransaction'.tr()),
        content: Text('portfolio.deleteConfirm'.tr()),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(MaterialLocalizations.of(ctx).okButtonLabel),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        var message = 'portfolio.transactionDeleted'.tr();
        try {
          await notifier.deleteTransaction(tx.id, symbol);
        } on SavedButStaleException catch (e) {
          AppLogger.warning('PositionDetailScreen', '已刪除、重載持股失敗', e);
          message = ErrorDisplay.message(e);
        }
        if (messenger.mounted) {
          messenger.clearSnackBars();
          messenger.showSnackBar(
            SnackBar(
              content: Text(message),
              behavior: SnackBarBehavior.floating,
              duration: const Duration(
                seconds: ApiConfig.longMessageDurationSec,
              ),
              // 有動作按鈕時預設會一直留著，擋住後面的訊息
              persist: false,
              showCloseIcon: true,
              dismissDirection: DismissDirection.horizontal,
              action: SnackBarAction(
                label: 'watchlist.undo'.tr(),
                onPressed: () async {
                  try {
                    await notifier.restoreTransaction(tx);
                  } catch (e) {
                    AppLogger.warning('PositionDetailScreen', '復原交易失敗', e);
                    if (messenger.mounted) {
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(ErrorDisplay.message(e)),
                          behavior: SnackBarBehavior.floating,
                          backgroundColor: theme.colorScheme.error,
                        ),
                      );
                    }
                  }
                },
              ),
            ),
          );
        }
      } catch (e) {
        AppLogger.warning('PositionDetailScreen', '刪除交易失敗', e);
        if (messenger.mounted) {
          // 上一筆的「已刪除」還在時，會像是這筆也刪掉了
          messenger.clearSnackBars();
          messenger.showSnackBar(
            SnackBar(
              content: Text(ErrorDisplay.message(e)),
              behavior: SnackBarBehavior.floating,
              backgroundColor: theme.colorScheme.error,
            ),
          );
        }
      }
    }
  }
}

class _InfoTile extends StatelessWidget {
  const _InfoTile({
    required this.label,
    required this.value,
    required this.theme,
    this.valueColor,
    this.flash,
    this.flashEnabled = true,
  });

  final String label;
  final String value;
  final ThemeData theme;
  final Color? valueColor;

  /// 現價的閃色事件(只有現價那一格傳)
  final LiveQuoteFlash? flash;
  final bool flashEnabled;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label.isNotEmpty)
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          if (label.isNotEmpty) const SizedBox(height: 2),
          // 跟右邊那格留空隙：左邊撐滿時，兩個金額會黏成一個數字
          Padding(
            padding: const EdgeInsets.only(right: DesignTokens.spacing4),
            child: PriceFlash(
              flash: flash,
              enabled: flashEnabled,
              // 放不下時縮小、不折行（金額會從中間斷開）
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: valueColor,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TransactionRow extends StatelessWidget {
  const _TransactionRow({
    required this.tx,
    required this.theme,
    required this.onDelete,
    this.onEdit,
  });

  final PortfolioTransactionEntry tx;
  final ThemeData theme;
  final VoidCallback onDelete;
  final VoidCallback? onEdit;

  String _amountText(TransactionType txType) => switch (txType) {
    TransactionType.buy || TransactionType.sell =>
      '${AppNumberFormat.integer(tx.quantity)} @ '
          '${AppNumberFormat.currency(tx.price, decimals: 2)}',
    TransactionType.dividendCash => AppNumberFormat.signedCurrency(tx.quantity),
    TransactionType.dividendStock =>
      '+${'portfolio.sharesDisplay'.tr(namedArgs: {'count': AppNumberFormat.integer(tx.quantity)})}',
    TransactionType.adjust => [
      'portfolio.adjustRowShares'.tr(
        args: [AppNumberFormat.integer(tx.quantity)],
      ),
      if (tx.price > 0)
        'portfolio.adjustRowRefund'.tr(
          args: [AppNumberFormat.currency(tx.price)],
        ),
    ].join(),
  };

  @override
  Widget build(BuildContext context) {
    final txType = TransactionType.fromValue(tx.txType);
    final isBuy = txType == TransactionType.buy;
    final isSell = txType == TransactionType.sell;

    final color = isBuy
        ? AppTheme.upColor
        : (isSell
              ? PriceColors.downFor(theme.brightness)
              : theme.colorScheme.primary);

    return Dismissible(
      key: ValueKey(tx.id),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) async {
        onDelete();
        return false;
      },
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 16),
        color: theme.colorScheme.error,
        child: Icon(Icons.delete, color: theme.colorScheme.onError),
      ),
      child: InkWell(
        onTap: onEdit,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Row(
            children: [
              // 日期
              SizedBox(
                width: 80,
                child: Text(
                  DateFormat('yyyy/MM/dd').format(tx.date),
                  style: theme.textTheme.bodySmall,
                ),
              ),
              // 類型
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(DesignTokens.radiusXs),
                ),
                child: Text(
                  txType.i18nKey.tr(),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: PriceColors.onTintOf(
                      color,
                      Theme.of(context).brightness,
                    ),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: DesignTokens.spacing8),
              // 金額或股數
              Expanded(
                child: Text(
                  _amountText(txType),
                  textAlign: TextAlign.end,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: isBuy || isSell ? null : theme.colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
