import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart'
    show CouldNotRollBackException, GeneratedDatabase, TableInfo;
import 'package:drift/isolate.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/exceptions/error_kind.dart';

DioException _dio(DioExceptionType type, {Object? error, int? status}) {
  final request = RequestOptions(path: 'https://example.com/x');
  return DioException(
    requestOptions: request,
    type: type,
    error: error,
    message: 'The request took longer than 0:00:30.000000 to receive data.',
    response: status == null
        ? null
        : Response<Object>(requestOptions: request, statusCode: status),
  );
}

void main() {
  final dnsFailure = _dio(
    DioExceptionType.connectionError,
    error: const SocketException('Failed host lookup'),
  );
  final cutOff = _dio(
    DioExceptionType.unknown,
    error: const HttpException('Connection closed while receiving data'),
  );
  final receiveTimeout = _dio(DioExceptionType.receiveTimeout);
  final serverError = _dio(DioExceptionType.badResponse, status: 502);

  group('ErrorKind.of', () {
    for (final (name, error, kind) in <(String, Object, ErrorKind)>[
      (
        '找不到主機',
        NetworkException('TWSE request failed after 3 retries', dnsFailure),
        ErrorKind.network,
      ),
      (
        '傳到一半被切斷不是使用者的網路問題',
        NetworkException('TPEX request failed after 3 retries', cutOff),
        ErrorKind.server,
      ),
      (
        '接收逾時',
        NetworkException('TPEX receive timeout', receiveTimeout),
        ErrorKind.timeout,
      ),
      (
        '連線逾時',
        NetworkException('x', _dio(DioExceptionType.connectionTimeout)),
        ErrorKind.timeout,
      ),
      (
        '傳送逾時',
        NetworkException('x', _dio(DioExceptionType.sendTimeout)),
        ErrorKind.timeout,
      ),
      ('伺服器回 5xx', NetworkException('x', serverError), ErrorKind.server),
      (
        '伺服器回 429',
        NetworkException('x', _dio(DioExceptionType.badResponse, status: 429)),
        ErrorKind.rateLimit,
      ),
      (
        '連線層已經判斷出原因',
        _dio(
          DioExceptionType.unknown,
          error: const ApiException('資料來源的網址已失效', 404),
          status: 200,
        ),
        ErrorKind.endpointGone,
      ),
      (
        '說不出原因的連線錯誤',
        NetworkException('x', _dio(DioExceptionType.unknown)),
        ErrorKind.network,
      ),
      ('網路例外沒帶原因', const NetworkException('財報來源連不上'), ErrorKind.network),
      ('被限流', const RateLimitException(), ErrorKind.rateLimit),
      ('網址失效', const ApiException('gone', 404), ErrorKind.endpointGone),
      ('API 回 500', const ApiException('error: 500', 500), ErrorKind.server),
      ('回應不可信', const ApiException('MOPS 回應是 WAF 安全頁', null), ErrorKind.server),
      ('解析失敗', const ParseException('bad json'), ErrorKind.format),
      ('來源沒有資料', const EmptySourceException('沒有資料'), ErrorKind.noData),
      (
        'repository 包過的看裡面',
        const DatabaseException('Failed to sync', ParseException('bad json')),
        ErrorKind.format,
      ),
      (
        'repository 包了連網的錯誤',
        DatabaseException('Failed to sync', receiveTimeout),
        ErrorKind.timeout,
      ),
      ('資料庫例外沒帶原因', const DatabaseException('db fubar'), ErrorKind.unknown),
      ('SocketException', const SocketException('boom'), ErrorKind.network),
      ('TimeoutException', TimeoutException('slow'), ErrorKind.timeout),
      ('HttpException', const HttpException('closed'), ErrorKind.server),
      ('FormatException', const FormatException('bad'), ErrorKind.format),
      ('程式錯誤', StateError('bug'), ErrorKind.unknown),
    ]) {
      test(name, () => expect(ErrorKind.of(error), kind));
    }
  });

  group('describeFailure', () {
    for (final (name, error, text) in <(String, Object, String)>[
      (
        '英文訊息換成原因',
        NetworkException('TPEX receive timeout', receiveTimeout),
        '連線逾時',
      ),
      ('套件自己的例外', serverError, '伺服器回應異常'),
      (
        '中文訊息照用，補上底層原因',
        NetworkException('2330: 所有月份價格取得皆失敗', cutOff),
        '2330: 所有月份價格取得皆失敗（伺服器回應異常）',
      ),
      ('中文訊息沒有底層原因：不補', const ParseException('上市月營收沒有資料'), '上市月營收沒有資料'),
      (
        '底層原因分不出種類：不補',
        const DatabaseException('2330: 所有月份價格取得皆失敗', _Weird()),
        '2330: 所有月份價格取得皆失敗',
      ),
      (
        '英文包中文：用裡面那句',
        const DatabaseException(
          'Failed to sync valuation',
          ParseException('上櫃 2026-12-29 估值的回應不可信'),
        ),
        '上櫃 2026-12-29 估值的回應不可信',
      ),
      (
        '限流的訊息說得出是哪個市場',
        const RateLimitException('上市被限流，這一輪沒有補到'),
        '上市被限流，這一輪沒有補到',
      ),
      (
        '限流的英文訊息',
        const RateLimitException('Redirect loop detected (API rate limiting)'),
        '短時間查詢太多次，暫時被擋下',
      ),
      (
        '日誌標籤換成市場的中文名稱',
        const ParseException('TWSE 全市場價格: CSV 沒有一列讀得懂'),
        '上市全市場價格: CSV 沒有一列讀得懂',
      ),
      (
        '上櫃的標籤',
        const ApiException('TPEX 除權除息計算結果: 回應不可信', 200),
        '上櫃除權除息計算結果: 回應不可信',
      ),
      ('上櫃標籤的另一種大小寫', const ParseException('TPEx 估值沒有資料'), '上櫃估值沒有資料'),
      (
        '分不出種類：留型別，不留英文訊息',
        const DatabaseException('Failed to sync', _Weird()),
        '未預期的錯誤（_Weird）',
      ),
      ('最外層的程式錯誤', StateError('bug'), '未預期的錯誤（StateError）'),
    ]) {
      test(name, () => expect(describeFailure(error), text));
    }

    test('預設的限流訊息就是那句中文', () {
      expect(
        describeFailure(const RateLimitException()),
        ErrorKind.rateLimit.label,
      );
    });
  });

  // 寫入撞鎖、磁碟滿、檔案損毀只看代碼分得出來。App 的資料庫在別的
  // isolate，錯誤會被 drift 包一層；背景更新在另一個引擎，傳回來的是文字
  group('describeFailure：真的資料庫錯誤', () {
    Future<Object> thrownBy(Future<void> Function() body) async {
      try {
        await body();
      } catch (e) {
        return e;
      }
      fail('應該要失敗');
    }

    Future<Object> errorFrom(GeneratedDatabase db) {
      addTearDown(db.close);
      return thrownBy(() => db.customStatement('SELECT * FROM missing'));
    }

    Future<Object> remoteError({required bool serialize}) async {
      final server = await DriftIsolate.spawn(NativeDatabase.memory);
      addTearDown(server.shutdownAll);
      final client = DriftIsolate.fromConnectPort(
        server.connectPort,
        serialize: serialize,
      );
      return errorFrom(_EmptyDatabase(await client.connect()));
    }

    for (final (name, provoke) in <(String, Future<Object> Function())>[
      ('同一個 isolate', () => errorFrom(_EmptyDatabase(NativeDatabase.memory()))),
      ('別的 isolate', () => remoteError(serialize: false)),
      ('別的引擎', () => remoteError(serialize: true)),
    ]) {
      test('$name：留下代碼，不留 SQL', () async {
        final error = await provoke();
        expect('$error', contains('SELECT * FROM missing'));
        expect(describeFailure(error), '資料庫錯誤，代碼 1');
        expect(
          describeFailure(DatabaseException('Failed to sync', error)),
          '資料庫錯誤，代碼 1',
        );
        expect(
          describeFailure(DatabaseException('自選清單讀取失敗', error)),
          '自選清單讀取失敗（資料庫錯誤，代碼 1）',
        );
      });
    }

    // 寫滿時 SQLite 自己先回復交易，drift 再送 ROLLBACK 就失敗，外層那個
    // 錯誤的代碼是 1；要留的是寫滿（13）
    test('交易寫到一半磁碟滿：留下寫滿的代碼，不是回復失敗的', () async {
      final db = _EmptyDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.customStatement('CREATE TABLE t (x BLOB)');
      await db.customStatement('PRAGMA max_page_count = 10');

      final error = await thrownBy(
        () => db.transaction(
          () => db.customStatement('INSERT INTO t VALUES (zeroblob(1000000))'),
        ),
      );

      expect(error, isA<CouldNotRollBackException>());
      expect(describeFailure(error), '資料庫錯誤，代碼 13');
    });
  });
}

class _EmptyDatabase extends GeneratedDatabase {
  _EmptyDatabase(super.executor);

  @override
  Iterable<TableInfo> get allTables => const [];

  @override
  int get schemaVersion => 1;
}

class _Weird implements Exception {
  const _Weird();

  @override
  String toString() => 'something odd happened';
}
