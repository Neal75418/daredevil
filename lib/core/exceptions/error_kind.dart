import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';

/// 失敗的原因，照「看的人該怎麼辦」分。
///
/// 畫面用 `ErrorDisplay` 換成翻譯；更新紀錄不經翻譯，用 [label]。
enum ErrorKind {
  /// 連不上：多半是自己的網路
  network('網路連線失敗'),
  timeout('連線逾時'),
  rateLimit('短時間查詢太多次，暫時被擋下'),
  endpointGone('資料來源的網址已失效'),

  /// 連得上，但回應是錯誤、不可信，或傳到一半斷掉
  server('伺服器回應異常'),
  format('資料格式不符'),
  noData('來源沒有資料'),
  unknown('未預期的錯誤');

  const ErrorKind(this.label);

  final String label;

  /// [NetworkException] 也包著逾時、4xx、5xx，要看它的 cause 才知道是哪一種
  static ErrorKind of(Object error) => switch (error) {
    RateLimitException() => rateLimit,
    ApiException(:final statusCode) => _ofStatus(statusCode),
    EmptySourceException() => noData,
    ParseException() || FormatException() => format,
    NetworkException(:final cause) => _ofConnection(cause),
    DatabaseException(:final cause?) => of(cause),
    // 連線層已經判斷出原因（網址不存在的回應是 200）
    DioException(error: final AppException cause) => of(cause),
    DioException(
      type: DioExceptionType.connectionTimeout ||
          DioExceptionType.sendTimeout ||
          DioExceptionType.receiveTimeout,
    ) ||
    TimeoutException() => timeout,
    DioException(response: Response(:final statusCode)) => _ofStatus(
      statusCode,
    ),
    DioException(:final error) => _ofConnection(error),
    SocketException() => network,
    HttpException() => server,
    _ => unknown,
  };

  static ErrorKind _ofConnection(Object? cause) {
    final kind = cause == null ? unknown : of(cause);
    return kind == unknown ? network : kind;
  }

  static ErrorKind _ofStatus(int? statusCode) => switch (statusCode) {
    404 => endpointGone,
    429 => rateLimit,
    _ => server,
  };
}

/// 更新紀錄用的一句原因。原文要由呼叫端寫進日誌，這裡不保留。
///
/// - 訊息有中文就是自己寫給人看的：照用，看得出底層原因就補在後面
/// - 其餘（套件、系統、連線層）換成 [ErrorKind.label]
/// - 分不出種類時留下型別名稱：release 版的 App 不寫日誌，那是唯一的線索
String describeFailure(Object error) {
  if (error is AppException) {
    final cause = error.cause;
    if (_cjk.hasMatch(error.message)) {
      final reason = cause == null ? null : _knownReason(cause);
      final text = _withMarketNames(error.message);
      return reason == null ? text : '$text（$reason）';
    }
    if (cause is AppException) return describeFailure(cause);
  }
  return _knownReason(error) ??
      '${ErrorKind.unknown.label}（${_innermost(error).runtimeType}）';
}

String? _knownReason(Object error) {
  final kind = ErrorKind.of(error);
  if (kind != ErrorKind.unknown) return kind.label;
  final code = _sqliteCode.firstMatch('${_innermost(error)}')?[1];
  return code == null ? null : '資料庫錯誤，代碼 $code';
}

/// 看文字不看型別：App 的資料庫在別的 isolate，錯誤被 drift 包過一層，
/// 從別的引擎傳回來時只剩文字；三種的文字相同。
///
/// `rolled back because of` 是交易回復失敗（磁碟滿時 SQLite 已經自己回復了）：
/// 訊息先講回復的錯誤，真正的原因在這句之後
final _sqliteCode = RegExp(
  r'(?:^|rolled back because of )SqliteException\((\d+)\)',
);

final _cjk = RegExp('[\u4e00-\u9fff]');

/// 連線層的訊息以日誌標籤開頭（`TWSE`、`TPEX`），換成畫面上用的市場名稱
String _withMarketNames(String message) => message
    .replaceAll(RegExp('TWSE ?'), '上市')
    .replaceAll(RegExp('TPE[Xx] ?'), '上櫃');

Object _innermost(Object error) => switch (error) {
  AppException(:final cause?) => _innermost(cause),
  _ => error,
};
