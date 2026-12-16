import 'dart:typed_data';

import '../../../../support/vector_helpers.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/repositories/entry_repository_impl.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_import_projection_service.dart';
import 'package:mobile_palladin/features/vault/data/services/local_current_entry_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/domain/exceptions/entry_exceptions.dart';

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Import extends Mock implements CanonicalImportProjectionService {}

class _Local extends Mock implements LocalCurrentEntryService {}

class _Canonical extends Mock implements CanonicalEntryDetailService {}

class _Index extends Mock implements MemberIndexReader {}

void main() {
  setUpAll(() {
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(() => true);
    registerFallbackValue(
      EntryEntity(
        id: 'entry',
        vaultId: 'vault',
        label: '',
        type: EntryType.key,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    );
  });

  for (final fails in [false, true]) {
    test(
      'repository delegates deletion with the borrowed session key (failure: $fails)',
      () async {
        final entries = _Entries();
        final canonical = _Canonical();
        final index = _Index();
        final sessionKey = testMemberPrivateKey(7);
        final sessions = VaultSessionStore()..setMemberPrivateKey(sessionKey);
        addTearDown(sessions.clear);
        when(() => index.entries('vault')).thenReturn([
          const MemberIndexEntry(
            entryId: 'entry',
            entryType: 0,
            memberLabel: 'Key',
            searchFields: [],
            revision: '7',
            currentKeyVersion: 2,
            state: MemberEntryState.active,
          ),
        ]);
        late core.SecretKeyHandle borrowed;
        late bool Function() current;
        when(
          () => canonical.deleteEntry(
            expected: any(named: 'expected'),
            memberPrivateKey: any(named: 'memberPrivateKey'),
            isSessionCurrent: any(named: 'isSessionCurrent'),
          ),
        ).thenAnswer((call) async {
          final expected = call.namedArguments[#expected] as EntryEntity;
          expect(expected.currentRevision, '7');
          expect(expected.currentKeyVersion, 2);
          borrowed =
              call.namedArguments[#memberPrivateKey] as core.SecretKeyHandle;
          current = call.namedArguments[#isSessionCurrent] as bool Function();
          expect(borrowed, same(sessionKey));
          expect(current(), isTrue);
          if (fails) {
            throw const CanonicalEntryDetailException(
              CanonicalEntryDetailError.conflict,
            );
          }
        });
        final repository = EntryRepositoryImpl(
          entryDatasource: entries,
          canonicalImport: _Import(),
          localCurrentEntry: _Local(),
          canonicalDetails: canonical,
          sessions: sessions,
          memberIndex: index,
        );
        final operation = repository.deleteEntry(
          vaultId: 'vault',
          entryId: 'entry',
        );
        if (fails) {
          await expectLater(
            operation,
            throwsA(
              isA<EntryException>().having(
                (e) => e.kind,
                'kind',
                EntryErrorKind.validation,
              ),
            ),
          );
        } else {
          await operation;
        }
        expect(borrowed.isDisposed, isFalse);
        sessions.clear();
        expect(current(), isFalse);
        verifyNever(
          () => entries.deleteEntry(
            any(),
            any(),
            any(),
            isSessionCurrent: any(named: 'isSessionCurrent'),
          ),
        );
      },
    );
  }

  test('an unsupported Entry uses its own deletion path', () async {
    final canonical = _Canonical();
    final index = _Index();
    final sessions = VaultSessionStore()
      ..setMemberPrivateKey(testMemberPrivateKey(7));
    addTearDown(sessions.clear);
    when(() => index.entries('vault')).thenReturn([
      const MemberIndexEntry(
        entryId: 'entry',
        entryType: -1,
        memberLabel: 'VPN',
        searchFields: [],
        revision: '7',
        state: MemberEntryState.active,
      ),
    ]);
    when(
      () => canonical.deleteUnsupportedEntry(
        expected: any(named: 'expected'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    ).thenAnswer((_) async {});
    await EntryRepositoryImpl(
      entryDatasource: _Entries(),
      canonicalImport: _Import(),
      localCurrentEntry: _Local(),
      canonicalDetails: canonical,
      sessions: sessions,
      memberIndex: index,
    ).deleteEntry(vaultId: 'vault', entryId: 'entry');
    verify(
      () => canonical.deleteUnsupportedEntry(
        expected: any(named: 'expected'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    ).called(1);
    verifyNoMoreInteractions(canonical);
  });
}
