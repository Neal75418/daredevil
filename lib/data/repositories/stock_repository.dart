import 'package:drift/drift.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:daredevil/core/constants/industry_names.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/stock_patterns.dart';
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/core/utils/request_deduplicator.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/company_roster.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/domain/repositories/stock_repository.dart';

/// 股票主檔 Repository
class StockRepository implements IStockRepository {
  StockRepository({
    required AppDatabase database,
    required TwseClient twseClient,
    required TpexClient tpexClient,
  }) : _db = database,
       _twseClient = twseClient,
       _tpexClient = tpexClient;

  final AppDatabase _db;
  final TwseClient _twseClient;
  final TpexClient _tpexClient;

  /// Request deduplicator for getAllStocks
  final _stockListDedup = RequestDeduplicator<List<StockMasterEntry>>();

  /// 取得所有上市中的股票
  ///
  /// 使用 Request Deduplication 防止同時多次查詢
  @override
  Future<List<StockMasterEntry>> getAllStocks() {
    return _stockListDedup.call('all_stocks', () => _db.getAllActiveStocks());
  }

  /// 依代碼取得股票
  @override
  Future<StockMasterEntry?> getStock(String symbol) {
    return _db.getStock(symbol);
  }

  /// 取得產業股票數量統計
  @override
  Future<Map<String, int>> getIndustryStockCounts() {
    return _db.getIndustryStockCounts();
  }

  /// 用兩份官方公司名冊同步股票清單，回傳寫入的公司家數
  ///
  /// 名冊上的四碼公司寫入（名稱、市場、產業）並標為在市；不在名冊上、也沒有
  /// 行情的停用——下市、下櫃，以及興櫃（這個 App 沒有它們的行情）。剛上市的
  /// 公司名冊會晚幾天才收，由每日行情先建檔，產業要等名冊收錄後才有。ETF 不在
  /// 名冊上，也由每日行情建檔，沒有行情的在這裡停用。
  ///
  /// 一個市場的名冊抓不到或不完整時，那個市場的公司不動、另一個照寫，寫完才
  /// 拋錯。被限流也改拋 [NetworkException]：名冊一週才更新一次，不值得為它
  /// 中止整輪；例外不帶原因，否則設定頁會因為訊息裡的 429 誤判成每日行情
  /// 被限流。
  @override
  Future<int> syncStockList() async {
    final (twse, tpex) = await (
      _fetchRoster('上市', _twseClient.getCompanyRoster),
      _fetchRoster('上櫃', _tpexClient.getCompanyRoster),
    ).wait;

    final failures = <String>[];
    var networkFailed = false;
    var written = 0;
    try {
      await _db.transaction(() async {
        for (final (market, label, floor, roster) in [
          (MarketCode.twse, '上市', ApiConfig.twseCompanyRosterFloor, twse),
          (MarketCode.tpex, '上櫃', ApiConfig.tpexCompanyRosterFloor, tpex),
        ]) {
          final etfs = await _db.deactivateStaleEtfs(
            market,
            maxAge: DataFreshness.etfDelistedAfter,
          );
          if (etfs > 0) {
            AppLogger.info('StockRepo', '停用 $etfs 檔沒有行情的$label ETF');
          }

          final companies = roster.companies;
          if (companies == null) {
            failures.add('$label公司名冊抓取失敗');
            networkFailed |= roster.networkFailed;
            continue;
          }
          final usable = companies
              .where((c) => IndustryNames.nameForCode(c.industryCode) != null)
              .length;
          if (usable < floor) {
            AppLogger.warning(
              'StockRepo',
              '$label名冊 ${companies.length} 家、認得產業的 $usable 家'
                  '（下限 $floor），視為不完整、不使用',
            );
            failures.add('$label公司名冊不完整');
          } else {
            await _writeRoster(market, label, companies);
            written += companies.length;
          }
        }
      });
    } catch (e) {
      throw DatabaseException('Failed to sync stock list', e);
    }

    if (failures.isEmpty) return written;
    final message = failures.join('；');
    throw networkFailed ? NetworkException(message) : ParseException(message);
  }

  /// 抓一個市場的名冊，只留四碼公司；失敗時 `companies` 是 null
  static Future<({List<CompanyListing>? companies, bool networkFailed})>
  _fetchRoster(
    String label,
    Future<List<CompanyListing>> Function() fetch,
  ) async {
    try {
      final rows = await fetch();
      return (
        companies: [
          for (final row in rows)
            if (StockPatterns.isValidCode(row.code)) row,
        ],
        networkFailed: false,
      );
    } catch (e) {
      AppLogger.warning('StockRepo', '$label公司名冊抓取失敗', e);
      return (
        companies: null,
        networkFailed: e is NetworkException || e is RateLimitException,
      );
    }
  }

  Future<void> _writeRoster(
    String market,
    String label,
    List<CompanyListing> companies,
  ) async {
    final unknownCodes = <String>{};
    await _db.upsertStocks([
      for (final company in companies)
        StockMasterCompanion.insert(
          symbol: company.code,
          name: company.name,
          market: market,
          industry: _industryValue(company.industryCode, unknownCodes),
          isActive: const Value(true),
        ),
    ]);
    if (unknownCodes.isNotEmpty) {
      AppLogger.warning(
        'StockRepo',
        '$label名冊有對不到的產業代碼「${unknownCodes.join('、')}」，'
            '這些公司保留原本的產業',
      );
    }

    final removed = await _db.deactivateCompaniesNotIn(market, {
      for (final company in companies) company.code,
    }, maxAge: DataFreshness.companyDelistedAfter);
    if (removed > 0) {
      AppLogger.info('StockRepo', '停用 $removed 檔不在$label名冊上、也沒有行情的公司');
    }
  }

  /// 對不到的代碼不寫，保留資料庫原本的產業
  static Value<String?> _industryValue(String code, Set<String> unknownCodes) {
    final name = IndustryNames.nameForCode(code);
    if (name != null) return Value(name);
    unknownCodes.add(code);
    return const Value.absent();
  }

  /// 依名稱或代碼搜尋股票（Database 層級過濾）
  @override
  Future<List<StockMasterEntry>> searchStocks(String query) {
    return _db.searchStocks(query);
  }

  /// 依市場篩選股票（Database 層級過濾）
  @override
  Future<List<StockMasterEntry>> getStocksByMarket(String market) {
    return _db.getStocksByMarket(market);
  }
}
