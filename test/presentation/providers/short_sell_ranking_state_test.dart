import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/database/dao/margin_trading_dao.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/providers/short_sell_ranking_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockDb extends Mock implements AppDatabase {}

void main() {
  group('loadData', () {
    final ranking = ShortSellRanking(
      date: DateTime(2026, 12, 31),
      rows: const [
        ShortSellRankingRow(
          symbol: '8299',
          name: '群聯',
          balance: 1428,
          change: 1036,
        ),
      ],
    );
    late _MockDb db;
    late ProviderContainer container;

    setUp(() {
      db = _MockDb();
      container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);
    });

    ShortSellRankingState state() => container.read(shortSellRankingProvider);
    Future<void> load() =>
        container.read(shortSellRankingProvider.notifier).loadData();

    test('重讀失敗時留著上次的排行，下次成功就清掉錯誤', () async {
      when(db.getShortSellRanking).thenAnswer((_) async => ranking);
      await load();
      expect(state().ranking, same(ranking));
      expect(state().isLoading, isFalse);

      when(db.getShortSellRanking).thenThrow(StateError('db'));
      await load();
      expect(state().ranking, same(ranking));
      expect(state().error, isNotNull);
      expect(state().isLoading, isFalse);

      when(db.getShortSellRanking).thenAnswer((_) async => ranking);
      await load();
      expect(state().error, isNull);
    });

    test('資料庫沒有符合的日子 → 沒有排行、也不是錯誤', () async {
      when(db.getShortSellRanking).thenAnswer((_) async => null);
      await load();
      expect(state().ranking, isNull);
      expect(state().rows, isEmpty);
      expect(state().error, isNull);
    });
  });

  group('ShortSellRankingState.copyWith', () {
    test('不帶 error 參數時保留現有錯誤（不得靜默清空）', () {
      const state = ShortSellRankingState(error: '網路錯誤');

      // 只更新其他欄位——error 未傳入，不應被清掉
      final updated = state.copyWith(isLoading: true);

      expect(updated.error, '網路錯誤');
      expect(updated.isLoading, isTrue);
    });

    test('顯式傳入 error: null 才清空錯誤', () {
      const state = ShortSellRankingState(error: '網路錯誤');

      final cleared = state.copyWith(error: null);

      expect(cleared.error, isNull);
    });

    test('傳入新 error 覆寫舊值', () {
      const state = ShortSellRankingState(error: '舊錯誤');

      expect(state.copyWith(error: '新錯誤').error, '新錯誤');
    });
  });
}
