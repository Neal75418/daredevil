import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:daredevil/presentation/providers/stock_detail_provider.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/chip_strength_indicator.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/day_trading_section.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/shareholding_section.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/stock_detail_as_of.dart';

import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/distribution_section.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/insider_section.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/institutional_section.dart';
import 'package:daredevil/presentation/screens/stock_detail/tabs/chip/margin_trading_section.dart';

/// 籌碼分析分頁 - 含 7 個區塊
class ChipTab extends ConsumerStatefulWidget {
  const ChipTab({super.key, required this.symbol});

  final String symbol;

  @override
  ConsumerState<ChipTab> createState() => _ChipTabState();
}

class _ChipTabState extends ConsumerState<ChipTab> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      ref.read(stockDetailProvider(widget.symbol).notifier).loadChipData();
    });
  }

  @override
  Widget build(BuildContext context) {
    final chip = ref.watch(
      stockDetailProvider(widget.symbol).select((s) => s.chip),
    );
    final isLoadingChip = ref.watch(
      stockDetailProvider(widget.symbol).select((s) => s.loading.isLoadingChip),
    );
    final chipError = ref.watch(
      stockDetailProvider(widget.symbol).select((s) => s.chipError),
    );
    final asOf = watchStockDetailAsOf(ref, widget.symbol);

    if (isLoadingChip && chip.chipStrength == null) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }

    return SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 載入失敗提示
          if (chipError != null && !isLoadingChip)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      chipError,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => ref
                        .read(stockDetailProvider(widget.symbol).notifier)
                        .loadChipData(),
                    icon: const Icon(Icons.refresh, size: 16),
                    label: Text('common.retry'.tr()),
                  ),
                ],
              ),
            ),

          // 載入失敗且無任何資料時，不顯示空的 section
          if (chipError != null && chip.chipStrength == null) ...[
            // 只顯示上方的錯誤提示
          ] else ...[
            // 1. Chip strength indicator
            if (chip.chipStrength != null)
              ChipStrengthIndicator(strength: chip.chipStrength!),

            if (chip.chipStrength != null) const SizedBox(height: 20),

            // 2. Institutional flow section
            InstitutionalSection(
              asOf: asOf,
              history: chip.institutionalHistory,
            ),

            const SizedBox(height: 24),

            // 3. Foreign shareholding section
            ShareholdingSection(asOf: asOf, history: chip.shareholdingHistory),

            const SizedBox(height: 24),

            // 4. Margin trading section
            MarginTradingSection(
              asOf: asOf,
              history: chip.marginTradingHistory,
            ),

            const SizedBox(height: 24),

            // 5. Day trading section
            DayTradingSection(asOf: asOf, history: chip.dayTradingHistory),

            const SizedBox(height: 24),

            // 6. Holding distribution section
            DistributionSection(
              asOf: asOf,
              distribution: chip.holdingDistribution,
            ),

            const SizedBox(height: 24),

            // 7. Insider holding section
            InsiderSection(asOf: asOf, history: chip.recentInsiderHoldings),

            const SizedBox(height: 16),
          ],
        ],
      ),
    );
  }
}
