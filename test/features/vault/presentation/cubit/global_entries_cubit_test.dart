import 'dart:async';
import 'dart:typed_data';

import '../../../../support/vector_helpers.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/features/vault/data/services/local_current_entry_service.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_entry_list_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/global_entries_cubit.dart';

VaultEntity vault(String id) => VaultEntity(
  id: id,
  name: id,
  grantMode: GrantMode.granular,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  entryCount: 0,
  activeGrantCount: 0,
  memberCount: 1,
);

MemberIndexEntry entry(
  String id,
  String label, {
  MemberEntryState state = MemberEntryState.active,
  bool corrupt = false,
  int type = 0,
}) => MemberIndexEntry(
  entryId: id,
  entryType: type,
  memberLabel: label,
  searchFields: ['searchable'],
  revision: '1',
  state: state,
  corrupt: corrupt,
);

class Index implements MemberIndexReader {
  final values = <String, List<MemberIndexEntry>>{};
  @override
  List<MemberIndexEntry> entries(String id) => values[id] ?? [];
  @override
  Future<void> waitForCurrent(String id) async {}
}

class _LocalEntries extends Mock implements LocalCurrentEntryService {}

class Loader implements MemberEntryListLoader {
  final calls = <String>[];
  Future<void> Function(String, core.SecretKeyHandle)? onLoad;
  @override
  Future<List<MemberIndexEntry>> load({
    required String vaultId,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    calls.add(vaultId);
    await onLoad?.call(vaultId, memberPrivateKey);
    return [];
  }

  @override
  void lock() {}
}

void main() {
  late Index index;
  late Loader loader;
  late StreamController<String> updates;
  late GlobalEntriesCubit cubit;
  late _LocalEntries localEntries;
  setUpAll(() {
    registerFallbackValue(Uint8List(32));
    registerFallbackValue(
      GlobalEntryRow(
        vault: vault('A'),
        entry: entry('a', 'Alpha'),
      ).toEntryEntity(),
    );
  });
  setUp(() {
    localEntries = _LocalEntries();
    index = Index();
    loader = Loader();
    updates = StreamController.broadcast(sync: true);
    cubit = GlobalEntriesCubit(
      localEntries: localEntries,
      index: index,
      loader: loader,
      indexUpdates: updates.stream,
    );
  });
  tearDown(() async {
    await cubit.close();
    await updates.close();
  });

  for (final lockDuringRead in [false, true]) {
    test('legacy username read clears body, lock=$lockDuringRead', () async {
      index.values['A'] = [entry('a', 'Broker', type: 1)];
      await cubit.load([vault('A')], testMemberPrivateKeyFrom(Uint8List(32)));
      final row = cubit.state.rows.single;
      final snapshot = CanonicalEntrySnapshot(
        entry: {},
        secret: {},
        payload: {'username': 'legacy-user', 'password': 'synthetic'},
      );
      when(
        () => localEntries.reveal(
          expected: any(named: 'expected'),
          memberPrivateKey: any(named: 'memberPrivateKey'),
        ),
      ).thenAnswer((_) async {
        if (lockDuringRead) cubit.lock();
        return snapshot;
      });
      expect(
        await cubit.readUsername(row, testMemberPrivateKeyFrom(Uint8List(32))),
        lockDuringRead ? null : 'legacy-user',
      );
      expect(snapshot.payload, isEmpty);
      expect(cubit.state.revealedEntries, isEmpty);
    });
  }

  for (final invalidation in [
    'collapse',
    'background',
    'lock',
    'index',
    'vaults',
  ]) {
    test(
      'reveal is cleared and late plaintext rejected on $invalidation',
      () async {
        index.values['A'] = [entry('a', 'Alpha')];
        await cubit.load([vault('A')], testMemberPrivateKeyFrom(Uint8List(32)));
        final row = cubit.state.rows.single;
        final pending = Completer<CanonicalEntrySnapshot>();
        core.SecretKeyHandle? borrowed;
        when(
          () => localEntries.reveal(
            expected: any(named: 'expected'),
            memberPrivateKey: any(named: 'memberPrivateKey'),
          ),
        ).thenAnswer((call) {
          borrowed =
              call.namedArguments[#memberPrivateKey] as core.SecretKeyHandle;
          return pending.future;
        });
        final original = testMemberPrivateKey(7);
        final operation = cubit.toggleReveal(row, original);
        expect(cubit.state.expandedEntries, contains(row.identity));
        switch (invalidation) {
          case 'collapse':
            await cubit.toggleReveal(row, original);
          case 'background':
            cubit.clearReveals();
          case 'lock':
            cubit.lock();
          case 'index':
            updates.add('A');
          case 'vaults':
            cubit.replaceVaults([]);
        }
        expect(borrowed, same(original));
        expect(original.isDisposed, isFalse);
        final late = CanonicalEntrySnapshot(
          entry: {},
          secret: {},
          payload: {'password': 'synthetic-secret'},
        );
        pending.complete(late);
        await operation;
        expect(late.payload, isEmpty);
        expect(cubit.state.revealedEntries, isEmpty);
        expect(cubit.state.expandedEntries, isEmpty);
      },
    );
  }

  test('reveal is explicit, Vault scoped, and cleared on collapse', () async {
    index.values['A'] = [entry('same', 'Alpha')];
    index.values['B'] = [entry('same', 'Beta')];
    await cubit.load([
      vault('A'),
      vault('B'),
    ], testMemberPrivateKeyFrom(Uint8List(32)));
    verifyNever(
      () => localEntries.reveal(
        expected: any(named: 'expected'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    );
    final row = cubit.state.rows.first;
    final snapshot = CanonicalEntrySnapshot(
      entry: {},
      secret: {},
      payload: {'password': 'synthetic-secret'},
    );
    when(
      () => localEntries.reveal(
        expected: any(named: 'expected'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    ).thenAnswer((_) async => snapshot);
    expect(
      await cubit.toggleReveal(row, testMemberPrivateKeyFrom(Uint8List(32))),
      isTrue,
    );
    expect(cubit.state.revealedEntries.keys, [row.identity]);
    expect(cubit.state.expandedEntries.contains(('B', 'same')), isFalse);
    await cubit.toggleReveal(row, testMemberPrivateKeyFrom(Uint8List(32)));
    expect(snapshot.payload, isEmpty);
    expect(cubit.state.revealedEntries, isEmpty);
  });

  test(
    'joins active authenticated entries from all Vaults and filters locally',
    () async {
      index.values['A'] = [
        entry('same', 'Zulu'),
        entry('old', 'Archived', state: MemberEntryState.archived),
      ];
      index.values['B'] = [
        entry('same', 'Alpha', type: 1),
        entry('bad', 'Corrupt', corrupt: true),
      ];
      await cubit.load([
        vault('A'),
        vault('B'),
      ], testMemberPrivateKeyFrom(Uint8List(32)));
      expect(cubit.state.filter().map((row) => row.entry.memberLabel), [
        'Alpha',
        'Zulu',
      ]);
      expect(
        cubit.state
            .filter(query: ' SEARCHABLE ', vaultIds: {'B'}, types: {1})
            .single
            .vault
            .id,
        'B',
      );
      expect(
        cubit.state.filter(descending: true).first.entry.memberLabel,
        'Zulu',
      );
    },
  );

  test('an unsupported type is listed but never revealed', () async {
    index.values['A'] = [entry('future', 'VPN', type: -1), entry('a', 'Key')];
    final key = testMemberPrivateKeyFrom(Uint8List(32));
    await cubit.load([vault('A')], key);
    final row = cubit.state.rows.first;
    expect(cubit.state.rows, hasLength(2));
    expect(row.toEntryEntity().type, EntryType.unsupported);
    expect(await cubit.toggleReveal(row, key), isFalse);
    expect(cubit.state.expandedEntries, isEmpty);
  });

  test('a failed Vault does not stop later Vault synchronization', () async {
    loader.onLoad = (id, _) async {
      if (id == 'A') throw StateError('Synthetic failure');
      index.values[id] = [entry('ok', 'Visible')];
    };
    await cubit.load([
      vault('A'),
      vault('B'),
    ], testMemberPrivateKeyFrom(Uint8List(32)));
    expect(loader.calls, ['A', 'B']);
    expect(cubit.state.failedVaultIds, {'A'});
    expect(cubit.state.rows.single.vault.id, 'B');
    expect(cubit.state.loading, isFalse);
  });

  test(
    'index purge and Vault removal immediately remove joined rows',
    () async {
      index.values['A'] = [entry('a', 'Alpha')];
      index.values['B'] = [entry('b', 'Beta')];
      await cubit.load([
        vault('A'),
        vault('B'),
      ], testMemberPrivateKeyFrom(Uint8List(32)));
      index.values.remove('A');
      updates.add('A');
      expect(cubit.state.rows.single.vault.id, 'B');
      cubit.replaceVaults([]);
      expect(cubit.state.rows, isEmpty);
    },
  );

  test(
    'lock keeps the borrowed key and fences pending loads and index updates',
    () async {
      final pending = Completer<void>();
      core.SecretKeyHandle? borrowedKey;
      loader.onLoad = (_, key) {
        borrowedKey = key;
        return pending.future;
      };
      final source = testMemberPrivateKey(7);
      final operation = cubit.load([vault('A'), vault('B')], source);
      cubit.lock();
      expect(borrowedKey, same(source));
      expect(source.isDisposed, isFalse);
      index.values['A'] = [entry('late', 'Do not republish')];
      updates.add('A');
      pending.complete();
      await operation;
      expect(cubit.state.rows, isEmpty);
      expect(cubit.state.loading, isFalse);
      expect(loader.calls, ['A']);
    },
  );

  test(
    'keeps the entire supported index instead of truncating to suggestions',
    () async {
      index.values['A'] = List.generate(20000, (i) => entry('$i', 'Entry $i'));
      await cubit.load([vault('A')], testMemberPrivateKeyFrom(Uint8List(32)));
      expect(cubit.state.rows, hasLength(20000));
      expect(
        cubit.state.filter(query: 'Entry 19999').single.entry.entryId,
        '19999',
      );
    },
  );
}
