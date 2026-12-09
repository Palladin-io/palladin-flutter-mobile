import 'dart:typed_data';

import '../../../../support/vector_helpers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/repositories/entry_repository_impl.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_import_projection_service.dart';
import 'package:mobile_palladin/features/vault/data/services/local_current_entry_service.dart';

class _MockEntryRemoteDatasource extends Mock
    implements EntryRemoteDatasource {}

class _MockCanonicalImport extends Mock
    implements CanonicalImportProjectionService {}

class _MockLocalCurrent extends Mock implements LocalCurrentEntryService {}

void main() {
  for (final retired in const {'securityCode': '123', 'pin': '4321'}.entries) {
    test(
      'revealEntry rejects retired ${retired.key} field',
      () => _expectRetiredFieldRejected(retired.key, retired.value),
    );
  }
}

Future<void> _expectRetiredFieldRejected(
  String retiredField,
  String retiredValue,
) async {
  final local = _MockLocalCurrent();
  final privateKey = testMemberPrivateKeyFrom(Uint8List(32));
  final snapshot = CanonicalEntrySnapshot(
    entry: {
      'currentRevision': '1',
      'currentKeyVersion': 1,
      'updatedAt': '2026-08-01T00:00:00Z',
    },
    secret: {'entryType': 3, 'memberLabel': 'Corporate card'},
    payload: {
      'cardholderName': 'Ada Lovelace',
      'cardNumber': '4242424242424242',
      'expiryMonth': '12',
      'expiryYear': '2030',
      retiredField: retiredValue,
    },
  );
  when(
    () => local.revealCurrent(
      vaultId: 'vault-1',
      entryId: 'entry-1',
      memberPrivateKey: privateKey,
    ),
  ).thenAnswer((_) async => snapshot);
  final repository = EntryRepositoryImpl(
    entryDatasource: _MockEntryRemoteDatasource(),
    canonicalImport: _MockCanonicalImport(),
    localCurrentEntry: local,
  );

  await expectLater(
    repository.revealEntry(
      vaultId: 'vault-1',
      entryId: 'entry-1',
      privateKey: privateKey,
    ),
    throwsFormatException,
  );
  expect(snapshot.payload, isEmpty);
}
