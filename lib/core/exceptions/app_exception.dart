/// 應用程式例外的基礎類別
///
/// 所有自定義例外都應繼承此類別，以便統一處理錯誤。
sealed class AppException implements Exception {
  const AppException(this.message, [this.cause]);

  final String message;
  final Object? cause;

  @override
  String toString() =>
      'AppException: $message${cause != null ? ' ($cause)' : ''}';
}

/// 網路相關例外
final class NetworkException extends AppException {
  const NetworkException(super.message, [super.cause]);
}

/// API 回應例外
final class ApiException extends AppException {
  const ApiException(super.message, this.statusCode, [super.cause]);

  final int? statusCode;

  @override
  String toString() =>
      'ApiException: $message (status: $statusCode)${cause != null ? ' ($cause)' : ''}';
}

/// [error] 是不是「網址不存在」（[ApiException] 404），含被 repository 包過的
///
/// 逐日、逐月抓的迴圈遇到就該停：每一次都是同一個網址，再打也一樣。
bool isMissingEndpoint(Object? error) => switch (error) {
  ApiException(statusCode: 404) => true,
  DatabaseException(:final cause) => isMissingEndpoint(cause),
  _ => false,
};

/// API 請求頻率超過限制
final class RateLimitException extends AppException {
  const RateLimitException([super.message = '短時間查詢太多次，暫時被擋下', super.cause]);
}

/// 資料庫例外
final class DatabaseException extends AppException {
  const DatabaseException(super.message, [super.cause]);
}

/// 解析或格式錯誤例外
final class ParseException extends AppException {
  const ParseException(super.message, [super.cause]);
}

/// 來源回了空清單，但既有的資料看得出這次應該要有
final class EmptySourceException extends ParseException {
  const EmptySourceException(super.message);
}

/// 使用者輸入驗證例外
///
/// 用於 repository 邊界輸入合法性檢查（e.g. quantity <= 0、賣出超過持有）。
/// [messageKey] 是 i18n key（如 `portfolio.sellExceedsHolding`）；
/// [ErrorDisplay] 會用它做 `.tr()`，無翻譯時 easy_localization 回 key 本身。
///
/// 過去這類錯誤是 `throw ArgumentError(...)` / `throw StateError(...)`，會被
/// `ErrorDisplay` 視為未知例外退到 `error.unknown` — 使用者得不到具體訊息。
final class ValidationException extends AppException {
  const ValidationException(this.messageKey, [Object? cause])
    : super(messageKey, cause);

  /// i18n translation key（如 `portfolio.quantityMustBePositive`）
  final String messageKey;
}

/// 寫入已經完成，但重新讀取失敗：資料存好了，畫面上的還是舊的
///
/// 呼叫端不能當成寫入失敗：留在原地讓人再按一次，同一筆會寫入兩次。
/// [messageKey] 是 i18n key（說明哪裡沒更新、到哪裡重試），[ErrorDisplay]
/// 會翻譯。
final class SavedButStaleException extends AppException {
  const SavedButStaleException(this.messageKey, [Object? cause])
    : super(messageKey, cause);

  /// i18n translation key（如 `portfolio.savedButStale`）
  final String messageKey;
}
