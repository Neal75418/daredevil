import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/data_freshness.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/domain/services/update/insider_transfer_syncer.dart';

class MockAppDatabase extends Mock implements AppDatabase {}

class MockTwseClient extends Mock implements TwseClient {}

class MockTpexClient extends Mock implements TpexClient {}

class FakeCompanion extends Fake implements InsiderTransferCompanion {}

TpexInsiderTransfer _transfer(String symbol) => TpexInsiderTransfer(
  symbol: symbol,
  companyName: '測試$symbol',
  reportDate: DateTime(2026, 8, 4),
  identity: '董事',
  name: '某人',
  transferMethod: '一般交易',
  transferShares: 1000,
  currentHolding: 5000,
);

StockMasterEntry _stock(String symbol, String market) => StockMasterEntry(
  symbol: symbol,
  name: '測試$symbol',
  market: market,
  industry: '測試',
  isActive: true,
  updatedAt: DateTime(2026, 8, 1),
);

/// 內部人轉讓雙源同步(2026-08-05 補接上市源)。
///
/// 契約:
/// - 上市(t187ap12_L)+上櫃(ap12_O)合併寫入——原本只有上櫃,面板
///   左欄永遠空白,空白被誤讀成「今天沒異動」
/// - **per-source 隔離**:單側連線故障時另一側照寫(同日
///   TPEx 大檔曾三連斷線的實例),寫完才拋
/// - RateLimitException 一律直接 rethrow(全域狀態)
void main() {
  setUpAll(() {
    registerFallbackValue(FakeCompanion());
    registerFallbackValue(<InsiderTransferCompanion>[]);
  });

  late MockAppDatabase db;
  late MockTwseClient twse;
  late MockTpexClient tpex;
  late InsiderTransferSyncer syncer;

  setUp(() {
    db = MockAppDatabase();
    twse = MockTwseClient();
    tpex = MockTpexClient();
    syncer = InsiderTransferSyncer(
      database: db,
      twseClient: twse,
      tpexClient: tpex,
    );
    when(
      () => db.getAllActiveStocks(),
    ).thenAnswer((_) async => [_stock('2330', 'TWSE'), _stock('6538', 'TPEx')]);
    when(() => db.insertInsiderTransfers(any())).thenAnswer((_) async {});
    when(
      () => db.deleteLegacyMultiMethodInsiderTransfers(
        before: any(named: 'before'),
      ),
    ).thenAnswer((_) async => 0);
    when(() => db.cleanInsiderTransferNames()).thenAnswer((_) async => 0);
  });

  // 姓名是主鍵的一部分：舊列的姓名還帶著 &#…; 時，新抓到的同一筆會變成另一列。
  // 寫入之前先把舊列改好，休市日 API 回空也要改
  test('每次同步先把已存姓名裡的字元參照解開（API 回空也做）', () async {
    when(() => twse.getInsiderTransfers()).thenAnswer((_) async => []);
    when(() => tpex.getInsiderTransfers()).thenAnswer((_) async => []);

    await syncer.sync();

    verify(() => db.cleanInsiderTransferNames()).called(1);
  });

  test('先改舊列，再寫這一輪抓到的', () async {
    when(
      () => twse.getInsiderTransfers(),
    ).thenAnswer((_) async => [_transfer('2330')]);
    when(() => tpex.getInsiderTransfers()).thenAnswer((_) async => []);

    await syncer.sync();

    verifyInOrder([
      () => db.cleanInsiderTransferNames(),
      () => db.insertInsiderTransfers(any()),
    ]);
  });

  test('改舊列失敗不擋這一輪寫入', () async {
    when(
      () => db.cleanInsiderTransferNames(),
    ).thenAnswer((_) async => throw StateError('db locked'));
    when(
      () => twse.getInsiderTransfers(),
    ).thenAnswer((_) async => [_transfer('2330')]);
    when(() => tpex.getInsiderTransfers()).thenAnswer((_) async => []);

    expect(await syncer.sync(), 1);
    verify(() => db.insertInsiderTransfers(any())).called(1);
  });

  // 舊解析規則寫入的多方式列股數錯誤、官方不會重給：每次同步先清（冪等）。
  // 休市日 API 回空也要清——清理不依賴當日有沒有新資料
  test('每次同步先清舊規則寫入的多方式列（API 回空也清）', () async {
    when(() => twse.getInsiderTransfers()).thenAnswer((_) async => []);
    when(() => tpex.getInsiderTransfers()).thenAnswer((_) async => []);

    await syncer.sync();

    verify(
      () => db.deleteLegacyMultiMethodInsiderTransfers(
        before: DataFreshness.insiderMultiMethodLegacyCutoff,
      ),
    ).called(1);
  });

  test('🚨 雙源合併寫入(上市+上櫃)', () async {
    when(
      () => twse.getInsiderTransfers(),
    ).thenAnswer((_) async => [_transfer('2330')]);
    when(
      () => tpex.getInsiderTransfers(),
    ).thenAnswer((_) async => [_transfer('6538')]);

    final count = await syncer.sync();

    expect(count, 2);
    final captured =
        verify(() => db.insertInsiderTransfers(captureAny())).captured.single
            as List<InsiderTransferCompanion>;
    expect(captured.map((c) => c.symbol.value).toSet(), {'2330', '6538'});
  });

  List<String> writtenSymbols() => [
    for (final c
        in verify(() => db.insertInsiderTransfers(captureAny())).captured.single
            as List<InsiderTransferCompanion>)
      c.symbol.value,
  ];

  test('🚨 上市故障:上櫃照寫,寫完才拋', () async {
    when(
      () => twse.getInsiderTransfers(),
    ).thenAnswer((_) async => throw const ApiException('twse down', 500));
    when(
      () => tpex.getInsiderTransfers(),
    ).thenAnswer((_) async => [_transfer('6538')]);

    await expectLater(syncer.sync(), throwsA(isA<ApiException>()));
    expect(writtenSymbols(), ['6538']);
  });

  test('🚨 上櫃斷線:上市照寫,寫完才拋', () async {
    when(
      () => twse.getInsiderTransfers(),
    ).thenAnswer((_) async => [_transfer('2330')]);
    when(
      () => tpex.getInsiderTransfers(),
    ).thenAnswer((_) async => throw const NetworkException('斷線'));

    await expectLater(syncer.sync(), throwsA(isA<NetworkException>()));
    expect(writtenSymbols(), ['2330']);
  });

  test('一側失敗、另一側沒有可寫的:仍要拋錯', () async {
    when(
      () => twse.getInsiderTransfers(),
    ).thenAnswer((_) async => [_transfer('9999')]);
    when(
      () => tpex.getInsiderTransfers(),
    ).thenAnswer((_) async => throw const ApiException('tpex down', 500));

    await expectLater(syncer.sync(), throwsA(isA<ApiException>()));
    verifyNever(() => db.insertInsiderTransfers(any()));
  });

  test('兩側都掛 → 拋出(讓 UpdateService 記 errors)', () async {
    when(
      () => twse.getInsiderTransfers(),
    ).thenThrow(const ApiException('twse down', 500));
    when(() => tpex.getInsiderTransfers()).thenThrow(Exception('tpex down'));

    await expectLater(syncer.sync(), throwsA(anything));
    verifyNever(() => db.insertInsiderTransfers(any()));
  });

  test('RateLimitException 直接 rethrow,不進單側容錯', () async {
    when(
      () => twse.getInsiderTransfers(),
    ).thenThrow(const RateLimitException('429'));

    await expectLater(syncer.sync(), throwsA(isA<RateLimitException>()));
    verifyNever(() => tpex.getInsiderTransfers());
  });

  test('單源 harness(僅上櫃)向後相容', () async {
    final soloSyncer = InsiderTransferSyncer(database: db, tpexClient: tpex);
    when(
      () => tpex.getInsiderTransfers(),
    ).thenAnswer((_) async => [_transfer('6538')]);

    expect(await soloSyncer.sync(), 1);
  });
}
