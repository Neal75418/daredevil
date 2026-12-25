// FundamentalSyncer.syncMarketWideFundamentals：五個來源各自隔離
//
// 估值與營收來自三個不同的主機。一個連不上，其他的照抓、各自留下錯誤；
// 只有限流往上拋（中止整輪更新）。
import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/repositories/fundamental_repository.dart';
import 'package:daredevil/domain/services/update/fundamental_syncer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockRepo extends Mock implements FundamentalRepository {}

void main() {
  late _MockRepo repo;
  late FundamentalSyncer syncer;
  final day = DateTime(2026, 12, 24);

  setUpAll(() => registerFallbackValue(DateTime(2026)));

  setUp(() {
    repo = _MockRepo();
    syncer = FundamentalSyncer(fundamentalRepository: repo);
    when(() => repo.syncAllMarketValuation()).thenAnswer((_) async => 1);
    when(() => repo.syncOtcValuation(any())).thenAnswer((_) async => 10);
    when(() => repo.syncAllMarketRevenue()).thenAnswer((_) async => 100);
    when(() => repo.syncOtcRevenue()).thenAnswer((_) async => 1000);
    when(() => repo.syncRevenueFiles()).thenAnswer((_) async => 10000);
  });

  final sources = <String, Future<int> Function()>{
    '上市估值': () => repo.syncAllMarketValuation(),
    '上櫃估值': () => repo.syncOtcValuation(any()),
    '上市營收': () => repo.syncAllMarketRevenue(),
    '上櫃營收': () => repo.syncOtcRevenue(),
    '月營收檔案': () => repo.syncRevenueFiles(),
  };

  test('五個來源的筆數都算進結果', () async {
    final result = await syncer.syncMarketWideFundamentals(date: day);
    expect(result.valuationCount, 11);
    expect(result.revenueCount, 11100);
    expect(result.errors, isEmpty);
    verify(() => repo.syncOtcValuation(day)).called(1);
  });

  for (final MapEntry(key: label, value: call) in sources.entries) {
    for (final failure in [
      const NetworkException('連不上'),
      const DatabaseException('格式變了'),
    ]) {
      test('$label 失敗（${failure.runtimeType}）：其他照抓、留下一個錯誤', () async {
        when(call).thenThrow(failure);

        final result = await syncer.syncMarketWideFundamentals(date: day);

        expect(result.errors, hasLength(1));
        expect(result.errors.single, startsWith('$label: '));
        expect(result.errors.single, contains(failure.message));
        for (final other in sources.values) {
          verify(other).called(1);
        }
      });
    }

    test('$label 被限流：往上拋', () async {
      when(call).thenThrow(const RateLimitException());
      await expectLater(
        syncer.syncMarketWideFundamentals(date: day),
        throwsA(isA<RateLimitException>()),
      );
    });
  }
}
