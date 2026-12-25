import 'package:drift/drift.dart';

import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/models/twse/twse_market_index.dart';

/// TWSE 市場指數轉換 Extension
///
/// 將 TWSE API 回應轉換為資料庫 Companion 物件
extension TwseMarketIndexExt on TwseMarketIndex {
  /// 轉換為資料庫 Companion 物件
  MarketIndexCompanion toDatabaseCompanion() {
    return MarketIndexCompanion(
      date: Value(date),
      name: Value(name),
      close: Value(close),
      change: Value(change),
      changePercent: Value(changePercent),
    );
  }
}
