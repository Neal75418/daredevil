import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/finmind_client.dart';
import 'package:daredevil/data/mappers/finmind_model_mapper.dart';
import 'package:daredevil/domain/services/dividend_completeness.dart';
import 'package:daredevil/domain/services/dividend_summary.dart';

/// 基本面資料的載入結果
typedef FundamentalsResult = ({
  List<FinMindRevenue> revenueData,

  /// 股利摘要；null＝讀取失敗（資料不完整是摘要裡的建置中，不是 null）
  DividendSummary? dividendSummary,
  FinMindPER? latestPER,
  List<FinancialDataEntry> epsData,
  Map<String, double> quarterMetrics,

  /// [quarterMetrics] 那一季損益表的日期；沒有損益表時為 null
  DateTime? quarterDate,

  /// ROE 所屬那一季的日期：[quarterMetrics] 本身帶 ROE 時同 [quarterDate]；
  /// 否則 ROE 由近四季稅後淨利另算，是算到的那一季（例如最新一季還沒有稅後
  /// 淨利時比 [quarterDate] 舊）；沒有 ROE 時為 null
  DateTime? roeQuarterDate,
});

/// 基本面資料載入器
///
/// 從資料庫載入營收、股利、估值、EPS 等基本面資料，不連網、不管理 UI 狀態。
///
/// 各項互相獨立：一項讀取失敗只記 warning、那一項是空的，不讓整個基本面
/// 區塊消失。
class StockFundamentalsLoader {
  StockFundamentalsLoader({
    required AppDatabase db,
    AppClock clock = const SystemClock(),
  }) : _db = db,
       _clock = clock;

  final AppDatabase _db;
  final AppClock _clock;

  /// 載入全部基本面資料
  Future<FundamentalsResult> loadAll(String symbol) async {
    final today = _clock.now();

    final latestPER = await _loadValuation(symbol, today);
    final revenueData = await _loadMonthlyRevenue(symbol, today);
    final dividendSummary = await _loadDividendSummary(symbol, today);
    // EPS 歷史與季度財務指標（含 ROE）
    final (:epsData, :quarterMetrics, :quarterDate, :roeQuarterDate) =
        await _loadFinancialStatements(symbol);

    return (
      revenueData: revenueData,
      dividendSummary: dividendSummary,
      latestPER: latestPER,
      epsData: epsData,
      quarterMetrics: quarterMetrics,
      quarterDate: quarterDate,
      roeQuarterDate: roeQuarterDate,
    );
  }

  /// 最新一筆估值（PER/PBR/殖利率）；沒有列或讀取失敗時為 null
  Future<FinMindPER?> _loadValuation(String symbol, DateTime today) async {
    try {
      final rows = await _db.getValuationHistory(
        symbol,
        startDate: today.subtract(
          const Duration(days: DataFreshness.valuationDbLookbackDays),
        ),
      );
      return FinMindModelMapper.toFinMindPER(rows.lastOrNull);
    } catch (e) {
      AppLogger.warning('StockFundamentalsLoader', '$symbol: 讀取估值失敗', e);
      return null;
    }
  }

  /// 近兩年的月營收
  Future<List<FinMindRevenue>> _loadMonthlyRevenue(
    String symbol,
    DateTime today,
  ) async {
    try {
      final rows = await _db.getMonthlyRevenueHistory(
        symbol,
        startDate: DateTime(today.year - 2, today.month),
      );
      return FinMindModelMapper.toFinMindRevenues(rows);
    } catch (e) {
      AppLogger.warning('StockFundamentalsLoader', '$symbol: 讀取營收失敗', e);
      return const [];
    }
  }

  /// 載入股利摘要：只讀 DB（完整度事實、股票名稱、配發表）。資料不完整的
  /// 年度在摘要裡是「建置中」，不是錯誤；只有讀取失敗回傳 null，頁首才提示
  /// 「股利」並可重試
  ///
  /// 先讀事實、再讀配發列：一般更新只新增或取代列（會刪在庫列的只有修復
  /// 工具的 `--recheck`），事實讀取當下已在庫的列，之後一定讀得到；中間新
  /// 寫入的列只會多讀到（顯示終點之後的照樣濾掉）。反過來先讀列，會讀到
  /// 「事實說完整、列卻還沒讀到」
  Future<DividendSummary?> _loadDividendSummary(
    String symbol,
    DateTime today,
  ) async {
    try {
      final completeness = await loadDividendCompleteness(_db, now: today);
      final stock = await _db.getStock(symbol);
      final rows = await _db.getDividendDistributions(symbol);
      return DividendSummary.compute(
        symbol: symbol,
        name: stock?.name,
        rows: rows,
        completeness: completeness,
      );
    } catch (e) {
      AppLogger.warning('StockFundamentalsLoader', '$symbol: 讀取股利資料失敗', e);
      return null;
    }
  }

  /// 載入 EPS 歷史與季度財務指標（含 ROE 計算）
  ///
  /// 從 DB 取得 EPS 資料與最新季度指標，
  /// 若有 IncomeAfterTaxes 但缺 ROE，則計算年化 ROE。
  /// **2026-06-20 修正**：原查 'NetIncome' 幻影字串（DB 0 筆）→ 個股頁 ROE 永遠空。
  Future<
    ({
      List<FinancialDataEntry> epsData,
      Map<String, double> quarterMetrics,
      DateTime? quarterDate,
      DateTime? roeQuarterDate,
    })
  >
  _loadFinancialStatements(String symbol) async {
    List<FinancialDataEntry> epsData = [];
    Map<String, double> quarterMetrics = {};
    DateTime? quarterDate;
    DateTime? roeQuarterDate;
    try {
      epsData = await _db.getEPSHistory(symbol);
      if (epsData.isNotEmpty) {
        final latest = await _db.getLatestQuarterMetrics(symbol);
        quarterMetrics = latest.metrics;
        quarterDate = latest.date;
        if (quarterMetrics.containsKey('ROE')) roeQuarterDate = quarterDate;
      }
      // ROE 一律走 [FinancialDataDaoMixin.getROEHistoryBatch]——那是全 app
      // 唯一的口徑(近四季淨利 ÷ 平均權益)。
      //
      // 🚨 這裡曾自己算「單季淨利 × 4 ÷ 期末權益」,正是 2026-08-15 數值
      // 稽核把 DAO 改掉的那個舊公式:它量到的是台股獲利季節性而不是股東
      // 權益報酬率(Q4 旺季股必過、Q1 淡季股必漏)。DAO 修了、這裡沒跟上,
      // 於是詳情頁與評分引擎對同一檔股票給出不同的數字——實測 1,424 檔
      // 中位差 3.59pp、p90 15.07pp、**159 檔(11.2%)正負號相反**。症狀是
      // ROE_EXCELLENT 觸發、點進去卻看到負的 ROE,而畫面上沒有任何線索說
      // 那是兩個公式(2026-08-29 DAO 稽核 H1)。
      //
      // 資料不齊時 DAO **不產生**該季 ROE——此處也就不顯示,不得回退舊
      // 公式頂替,那正是舊口徑的錯誤本身。
      if (!quarterMetrics.containsKey('ROE') && epsData.isNotEmpty) {
        final roe = (await _db.getROEHistoryBatch([symbol]))[symbol];
        if (roe != null && roe.isNotEmpty && roe.first.value != null) {
          quarterMetrics['ROE'] = roe.first.value!;
          roeQuarterDate = roe.first.date;
        }
      }
    } catch (e) {
      AppLogger.warning('StockFundamentalsLoader', '$symbol: 取得 EPS 歷史失敗', e);
    }
    return (
      epsData: epsData,
      quarterMetrics: quarterMetrics,
      quarterDate: quarterDate,
      roeQuarterDate: roeQuarterDate,
    );
  }
}
