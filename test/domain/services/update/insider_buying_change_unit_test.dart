// 董監增持幅度的單位不變量
//
// `InsiderSignificantBuyingRule` 拿 buyingChange 與
// `FundamentalParams.insiderSignificantBuyingThreshold = 5.0` 比較，
// 並格式化成「董監增持 X%」——這個值的單位是**百分點**：最新資料月的
// 股數增減 ÷ 該月發行股數 × 100（`insider_signal.dart` 的
// `computeInsiderStatus`）。
//
// sharesChange 本身的單位是「股」，不可拿來頂替：若 buildInsiderMap 寫成
// `status?.buyingChange ?? v.sharesChange`，算不出百分點時就會借股數，
// 「增持一萬股」被當成「增持 10000 個百分點」，輕鬆越過 5.0 門檻並
// 顯示「董監增持 10000.0%」。此測試釘住單位不得混用：算不出來就是 null。
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/insider_repository.dart';
import 'package:daredevil/domain/services/insider_signal.dart';
import 'package:daredevil/domain/services/update/batch_data_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockInsiderRepository extends Mock implements InsiderRepository {}

void main() {
  setUpAll(() => registerFallbackValue(DateTime(2026)));

  test('🚨 無法計算增持幅度時必須是 null，不得回退成股數', () async {
    // 快照只有 1 筆 → 算不出與前期的比例差；此時 sharesChange 是「股」，
    // 借來當「百分點」用會製造假訊號。
    final entries = {
      'TEST': InsiderHoldingEntry(
        symbol: 'TEST',
        dataYear: 2026,
        dataMonth: 6,
        date: DateTime(2026, 7, 15),
        insiderRatio: 25.0, // %
        sharesChange: 50000, // 股 —— 絕不可被當成 50000 個百分點
      ),
    };

    // insiderRepo 為 null → status 全缺，正是「算不出來」的情境
    final result = await BatchDataBuilder.buildInsiderMap(
      entries,
      ['TEST'],
      null,
      asOf: DateTime(2026, 7, 20),
    );

    expect(
      result['TEST']!.buyingChange,
      isNull,
      reason: '算不出百分點就該誠實留 null；借股數頂替會讓「增持 5 萬股」變成「增持 50000%」',
    );
  });

  test('比例與質押率照常帶出，不受影響', () async {
    final entries = {
      'TEST': InsiderHoldingEntry(
        symbol: 'TEST',
        dataYear: 2026,
        dataMonth: 6,
        date: DateTime(2026, 7, 15),
        insiderRatio: 25.0,
        pledgeRatio: 3.5,
        sharesChange: 50000,
      ),
    };

    final result = await BatchDataBuilder.buildInsiderMap(
      entries,
      ['TEST'],
      null,
      asOf: DateTime(2026, 7, 20),
    );

    expect(result['TEST']!.insiderRatio, 25.0);
    expect(result['TEST']!.pledgeRatio, 3.5);
    expect(result['TEST']!.hasSignificantBuying, isFalse);
    expect(result['TEST']!.sellingStreakMonths, 0);
  });

  test('董監狀態以傳進來的評分日為上界', () async {
    final repo = _MockInsiderRepository();
    final asOf = DateTime(2026, 7, 20);
    when(
      () => repo.calculateInsiderStatusBatch(any(), asOf: any(named: 'asOf')),
    ).thenAnswer(
      (_) async => {
        'TEST': const InsiderStatus(
          hasSignificantBuying: true,
          buyingChange: 5.5,
        ),
      },
    );
    final entries = {
      'TEST': InsiderHoldingEntry(
        symbol: 'TEST',
        dataYear: 2026,
        dataMonth: 6,
        date: DateTime(2026, 7, 15),
      ),
    };

    final result = await BatchDataBuilder.buildInsiderMap(
      entries,
      ['TEST'],
      repo,
      asOf: asOf,
    );

    final captured = verify(
      () => repo.calculateInsiderStatusBatch([
        'TEST',
      ], asOf: captureAny(named: 'asOf')),
    ).captured;
    expect(captured.single, asOf);
    expect(result['TEST']!.buyingChange, 5.5);
  });
}
