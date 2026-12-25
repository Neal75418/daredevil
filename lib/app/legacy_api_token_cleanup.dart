import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daredevil/core/utils/logger.dart';

/// 用預設選項。舊版在 macOS 寫入時傳過 `usesDataProtectionKeychain: false`，
/// 但 flutter_secure_storage_darwin 0.2.0 沒有讀這個名稱，實際用的是預設值
/// true；0.3.2 會讀，跟著傳 false 就不保證查同一個鑰匙圈，找不到也回報成功
const _legacyStorage = FlutterSecureStorage();

/// 兩個時期在安全儲存區用過的 key
const _legacySecureKeys = ['finmind_api_token', 'finmind_token'];

/// errSecMissingEntitlement：建置沒有鑰匙圈權限（這個 repo 的 macOS 建置都沒有）
const _missingEntitlement = -34018;

const _purgedFlag = 'legacy_api_token_purged';

/// 舊版 App 留在 SharedPreferences 的東西：兩個時期未加密存放的 token、
/// FinMind 的呼叫次數紀錄
const _legacyPrefsKeys = [
  'finmind_token_fallback',
  'finmind_api_token',
  'api_budget_state_v1',
];

/// 清掉舊版 App 存在裝置上的 FinMind API Token：現在的資料來源都不需要
/// token，留著只是一份沒人用的秘密。
///
/// 成功後記旗標，之後啟動不再碰安全儲存區；失敗只記 warning、不記旗標，
/// 下次啟動再試。
Future<void> purgeLegacyApiToken() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_purgedFlag) ?? false) return;
    // 先清未加密的，安全儲存區失敗也不受影響
    for (final key in _legacyPrefsKeys) {
      await prefs.remove(key);
    }
    for (final key in _legacySecureKeys) {
      try {
        await _legacyStorage.delete(key: key);
      } on PlatformException catch (e) {
        // 沒有權限的建置當初也寫不進去，沒有東西可清
        if (e.details != _missingEntitlement) rethrow;
      }
    }
    await prefs.setBool(_purgedFlag, true);
  } catch (e) {
    AppLogger.warning('LegacyApiTokenCleanup', '舊 API Token 清除失敗，下次啟動再試', e);
  }
}
