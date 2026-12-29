import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/exceptions/error_kind.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/repositories/fundamental_repository.dart';
import 'package:daredevil/data/repositories/market_data_repository.dart';

/// 基本面資料同步器：估值、月營收、最新一季資產負債表
class FundamentalSyncer {
  const FundamentalSyncer({
    required FundamentalRepository fundamentalRepository,
    MarketDataRepository? marketDataRepository,
  }) : _fundamentalRepo = fundamentalRepository,
       _marketDataRepo = marketDataRepository;

  final FundamentalRepository _fundamentalRepo;
  final MarketDataRepository? _marketDataRepo;

  /// 全市場估值（PE、PBR、殖利率）與月營收。
  ///
  /// 來源分在三個主機上，一個失敗（含連不上）時其他的照抓，失敗收進
  /// [FundamentalSyncResult.errors]；只有限流往上拋。月營收先寫觀測站的檔案，
  /// 再用 openapi 補還沒有的公司。
  Future<FundamentalSyncResult> syncMarketWideFundamentals({
    required DateTime date,
  }) async {
    final errors = <String>[];
    Future<int> guarded(String label, Future<int> Function() sync) async {
      try {
        return await sync();
      } on RateLimitException {
        rethrow;
      } catch (e) {
        AppLogger.warning('FundamentalSyncer', '$label同步失敗', e);
        errors.add('$label: ${describeFailure(e)}');
        return 0;
      }
    }

    final valuationCount =
        await guarded('上市估值', _fundamentalRepo.syncAllMarketValuation) +
        await guarded('上櫃估值', () => _fundamentalRepo.syncOtcValuation(date));
    final revenueCount =
        await guarded('月營收檔案', _fundamentalRepo.syncRevenueFiles) +
        await guarded('上市營收', _fundamentalRepo.syncAllMarketRevenue) +
        await guarded('上櫃營收', _fundamentalRepo.syncOtcRevenue);

    return FundamentalSyncResult(
      valuationCount: valuationCount,
      revenueCount: revenueCount,
      errors: errors,
    );
  }

  /// 最新一季的全市場資產負債表
  Future<int> syncMarketWideBalanceSheets() async =>
      await _marketDataRepo?.syncMarketWideBalanceSheets() ?? 0;
}

/// 基本面同步結果
class FundamentalSyncResult {
  const FundamentalSyncResult({
    required this.valuationCount,
    required this.revenueCount,
    this.errors = const [],
  });

  final int valuationCount;
  final int revenueCount;

  /// 失敗的來源（不 throw）。caller 必須轉發到 UpdateResult，否則對使用者靜默
  final List<String> errors;
}
