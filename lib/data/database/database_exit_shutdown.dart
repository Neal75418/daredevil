import 'package:drift/isolate.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';

/// App 結束前把資料庫（在另一個 isolate）關好，回來時已經關完——前提是資料庫已經
/// 開好；還在建表或 migration 時會提早回來（`main` 在 `runApp` 之前就等它開好）。
///
/// 為什麼需要：Flutter 結束時會直接終止還在查詢的資料庫 isolate。sqlite3 套件
/// 是先釋放 statement、再解除它的自動清理，剛好在兩步之間被終止，同一個
/// statement 會被釋放兩次，App 就在關閉時當機。
///
/// 為什麼不用 [AppDatabase.close]：連線可跨 isolate 共用時，它只關自己這一端，
/// 不等資料庫 isolate 關完就回來。[DriftIsolate.shutdownAll] 會等到關完，靠的是
/// drift 內部的先後順序、文件沒有保證；升級 drift 時由測試檢查 WAL 檔把關。
///
/// 超過 [timeout] 或出錯都照常回來，不能擋著 App 結束；那時仍可能在關閉時當機。
Future<void> shutDownDatabaseForExit(
  AppDatabase db, {
  Duration timeout = DatabaseConfig.exitShutdownTimeout,
}) async {
  try {
    await _shutDown(db).timeout(timeout);
  } catch (e) {
    AppLogger.warning('Database', '結束前沒能把資料庫關好，直接結束', e);
  }
}

Future<void> _shutDown(AppDatabase db) async {
  final isolate = await db.serializableConnection();
  await isolate.shutdownAll();
}
