import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/remote/mops_client.dart';
import 'package:daredevil/data/remote/tpex_client.dart';
import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/data/repositories/shareholding_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockAppDatabase extends Mock implements AppDatabase {}

class MockTpexClient extends Mock implements TpexClient {}

class MockMopsClient extends Mock implements MopsClient {}

class MockTwseClient extends Mock implements TwseClient {}

void main() {
  late MockAppDatabase mockDb;
  late ShareholdingRepository repo;

  setUp(() {
    mockDb = MockAppDatabase();
    repo = ShareholdingRepository(
      database: mockDb,
      twseClient: MockTwseClient(),
      tpexClient: MockTpexClient(),
      mopsClient: MockMopsClient(),
    );
  });

  // ==========================================
  // Delegation
  // ==========================================
  group('delegation', () {
    test(
      'getLatestHoldingDistribution delegates to db and returns result',
      () async {
        when(
          () => mockDb.getLatestHoldingDistribution(any()),
        ).thenAnswer((_) async => []);

        final result = await repo.getLatestHoldingDistribution('2330');

        expect(result, isEmpty);
        verify(() => mockDb.getLatestHoldingDistribution('2330')).called(1);
      },
    );
  });
}
