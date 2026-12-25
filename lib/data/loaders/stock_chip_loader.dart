import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/insider_repository.dart';
import 'package:daredevil/core/constants/chip_strength.dart';
import 'package:daredevil/domain/services/chip_analysis_service.dart';

/// 完整籌碼資料載入結果
typedef ChipDataResult = ({
  List<DayTradingEntry> dayTrading,
  List<ShareholdingEntry> shareholding,
  List<MarginTradingEntry> marginTrading,
  List<HoldingDistributionEntry> holdingDist,
  List<InsiderHoldingEntry> insider,
  ChipStrengthResult strength,
});

/// 籌碼資料載入器
///
/// 負責從 DB 載入融資融券、當沖、持股分布、董監持股等籌碼資料。純資料取得邏輯，不管理 UI 狀態。
class StockChipLoader {
  StockChipLoader({
    required AppDatabase db,
    required InsiderRepository insiderRepo,
    AppClock clock = const SystemClock(),
  }) : _db = db,
       _insiderRepo = insiderRepo,
       _clock = clock;

  final AppDatabase _db;
  final InsiderRepository _insiderRepo;
  final AppClock _clock;

  /// 從 DB 載入董監持股歷史資料
  Future<List<InsiderHoldingEntry>> loadInsiderFromDb(
    String symbol, {
    int months = DataFreshness.insiderDefaultMonths,
  }) async {
    final history = await _insiderRepo.getInsiderHoldingHistory(
      symbol,
      months: months,
    );

    // 依日期降序排列（最新在前）
    history.sort((a, b) => b.date.compareTo(a.date));
    return history;
    // 🚨 刻意不 catch(2026-08-29 DAO 稽核 H3):消費端
    // (stock_detail_provider 的 loadInsiderData)有一個專屬的
    // `insiderError` 欄位在等這個例外,而這裡先吃掉的話 DB 故障會以
    // 「空清單」抵達——insiderError 永遠是 null,畫面顯示「沒有內部人
    // 資料」。同檔的 loadAllChipData 本來就不 catch,兩個方法原本是相反
    // 的契約而且沒有註解說明。
  }

  /// 載入完整籌碼分析資料並計算籌碼強度
  ///
  /// 包含當沖、持股比例、融資融券（DB）、持股集中度、董監持股。
  /// [existingInstitutional] — 已載入的法人歷史（用於籌碼強度計算）
  ///
  /// 董監持股讀最新幾筆（[DataFreshness.insiderRecentMonths]），不沿用董監
  /// 分頁的 [loadInsiderFromDb]：那份是近 12 個月的窗，窗裡沒有列的股票在
  /// 這裡仍讀得到最新一筆
  Future<ChipDataResult> loadAllChipData(
    String symbol, {
    required List<DailyInstitutionalEntry> existingInstitutional,
  }) async {
    final today = _clock.now();
    final startDate10d = today.subtract(
      const Duration(days: DataFreshness.chipTradingLookbackDays),
    );
    final startDate60d = today.subtract(
      const Duration(days: DataFreshness.chipShareholdingLookbackDays),
    );
    final marginStartDate = today.subtract(
      const Duration(days: DataFreshness.chipMarginLookbackDays),
    );

    // 使用 Records 平行載入所有資料
    final (
      dayTrading,
      shareholding,
      marginTrading,
      holdingDist,
      insider,
    ) = await (
      _db.getDayTradingHistory(symbol, startDate: startDate10d),
      _db.getShareholdingHistory(symbol, startDate: startDate60d),
      _db.getMarginTradingHistory(symbol, startDate: marginStartDate),
      _db.getLatestHoldingDistribution(symbol),
      _db.getRecentInsiderHoldings(
        symbol,
        months: DataFreshness.insiderRecentMonths,
      ),
    ).wait;

    // 計算籌碼強度
    const service = ChipAnalysisService();
    final strength = service.compute(
      institutionalHistory: existingInstitutional,
      shareholdingHistory: shareholding,
      marginHistory: marginTrading,
      dayTradingHistory: dayTrading,
      holdingDistribution: holdingDist,
      insiderHistory: insider,
    );

    return (
      dayTrading: dayTrading,
      shareholding: shareholding,
      marginTrading: marginTrading,
      holdingDist: holdingDist,
      insider: insider,
      strength: strength,
    );
  }
}
