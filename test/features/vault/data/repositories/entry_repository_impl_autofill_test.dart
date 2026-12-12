import 'dart:async';
import 'dart:typed_data';

import '../../../../support/vector_helpers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/import_entries_request.dart';
import 'package:mobile_palladin/features/vault/data/repositories/entry_repository_impl.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_import_projection_service.dart';
import 'package:mobile_palladin/features/vault/data/services/local_current_entry_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/import_draft.dart';

class _MockEntryRemoteDatasource extends Mock
    implements EntryRemoteDatasource {}

class _MockCanonicalImport extends Mock
    implements CanonicalImportProjectionService {}

class _MockLocalCurrent extends Mock implements LocalCurrentEntryService {}

class _FakeImportEntriesRequest extends Fake implements ImportEntriesRequest {}

const _draft = ImportEntryDraft(
  label: 'Example',
  type: EntryType.credential,
  payload: {'username': 'alice', 'password': 'new-password'},
  urlDomain: 'example.com',
);

_MockCanonicalImport _canonical() {
  final canonical = _MockCanonicalImport();
  when(
    () => canonical.prepareCredentialBatch(
      vaultId: any(named: 'vaultId'),
      entryIds: any(named: 'entryIds'),
      drafts: any(named: 'drafts'),
      memberPrivateKey: any(named: 'memberPrivateKey'),
    ),
  ).thenAnswer((invocation) async {
    final ids = invocation.namedArguments[#entryIds]! as List<String>;
    return [
      for (final id in ids) {'entryId': id, 'ciphertext': 'opaque'},
    ];
  });
  return canonical;
}

void main() {
  setUpAll(() {
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(<String>[]);
    registerFallbackValue(<ImportEntryDraft>[]);
    registerFallbackValue(_FakeImportEntriesRequest());
  });

  test(
    'import invalidates before its first write and rebuilds after completion',
    () async {
      final entryDatasource = _MockEntryRemoteDatasource();
      final notifier = AutoFillMutationNotifier();
      when(
        () => entryDatasource.issueCreationChallenges('vault-1', count: 1),
      ).thenAnswer((_) async => ['entry-1']);
      when(
        () => entryDatasource.importEntries('vault-1', any()),
      ).thenAnswer((_) async => 1);
      final repository = EntryRepositoryImpl(
        entryDatasource: entryDatasource,
        canonicalImport: _canonical(),
        localCurrentEntry: _MockLocalCurrent(),
        autoFillMutationNotifier: notifier,
      );
      final actions = <AutoFillMutationAction>[];
      final subscription = notifier.changes.listen(actions.add);

      final result = await repository.importEntriesEncrypted(
        vaultId: 'vault-1',
        format: 'csv',
        creates: const [_draft],
        overwrites: const [],
        privateKey: testMemberPrivateKeyFrom(Uint8List(32)),
      );

      expect(result.createdCount, 1);
      expect(actions, [
        AutoFillMutationAction.invalidate,
        AutoFillMutationAction.rebuild,
      ]);
      await subscription.cancel();
    },
  );

  test('overlapping imports rebuild only after both batches finish', () async {
    final entryDatasource = _MockEntryRemoteDatasource();
    final notifier = AutoFillMutationNotifier();
    final firstWrite = Completer<int>();
    final secondWrite = Completer<int>();
    final actions = <AutoFillMutationAction>[];
    final subscription = notifier.changes.listen(actions.add);
    addTearDown(subscription.cancel);
    when(
      () => entryDatasource.issueCreationChallenges(any(), count: 1),
    ).thenAnswer(
      (invocation) async => ['${invocation.positionalArguments.first}-entry'],
    );
    when(() => entryDatasource.importEntries(any(), any())).thenAnswer((
      invocation,
    ) {
      final vaultId = invocation.positionalArguments.first as String;
      return vaultId == 'vault-1' ? firstWrite.future : secondWrite.future;
    });
    final repository = EntryRepositoryImpl(
      entryDatasource: entryDatasource,
      canonicalImport: _canonical(),
      localCurrentEntry: _MockLocalCurrent(),
      autoFillMutationNotifier: notifier,
    );

    final first = repository.importEntriesEncrypted(
      vaultId: 'vault-1',
      format: 'csv',
      creates: const [_draft],
      overwrites: const [],
      privateKey: testMemberPrivateKeyFrom(Uint8List(32)),
    );
    final second = repository.importEntriesEncrypted(
      vaultId: 'vault-2',
      format: 'csv',
      creates: const [_draft],
      overwrites: const [],
      privateKey: testMemberPrivateKeyFrom(Uint8List(32)),
    );
    await pumpEventQueue();

    expect(actions, [
      AutoFillMutationAction.invalidate,
      AutoFillMutationAction.invalidate,
    ]);

    firstWrite.complete(1);
    await first;
    expect(actions, [
      AutoFillMutationAction.invalidate,
      AutoFillMutationAction.invalidate,
    ]);

    secondWrite.complete(1);
    await second;
    expect(actions, [
      AutoFillMutationAction.invalidate,
      AutoFillMutationAction.invalidate,
      AutoFillMutationAction.rebuild,
    ]);
  });
}
