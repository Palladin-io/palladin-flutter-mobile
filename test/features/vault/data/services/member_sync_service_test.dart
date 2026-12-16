import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../../../../support/vector_helpers.dart';
import 'package:mobile_palladin/features/vault/data/services/member_search_index_cache.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_source_access_service.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_source_preparation_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_session_authority_provider.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/features/vault/data/datasources/member_sync_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/member_sync_models.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_cache.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';

class _MockEntryCrypto extends Mock implements EntryV2CryptoService {}

class _MockVaultKeys extends Mock implements VaultRotationCryptoService {}

final class _FakeRemote implements MemberSyncRemote {
  late MemberSnapshotPage snapshotPage;
  late MemberDeltaResult deltaResult;
  int snapshotRequests = 0;
  int deltaRequests = 0;
  Completer<MemberDeltaResult>? deltaCompleter;
  MemberSnapshotPage Function(String? cursor)? snapshotResponder;
  MemberDeltaResult Function(String? afterSequence, String? continuationCursor)?
  deltaResponder;

  @override
  Future<MemberSnapshotPage> snapshot({
    required String vaultId,
    String? cursor,
    int pageSize = 100,
  }) async {
    snapshotRequests += 1;
    return snapshotResponder?.call(cursor) ?? snapshotPage;
  }

  @override
  Future<MemberDeltaResult> delta({
    required String vaultId,
    String? afterSequence,
    String? continuationCursor,
    int pageSize = 100,
  }) async {
    deltaRequests += 1;
    final pending = deltaCompleter;
    if (pending != null) return pending.future;
    return deltaResponder?.call(afterSequence, continuationCursor) ??
        deltaResult;
  }
}

class _MemoryCache implements MemberSyncCache {
  final Map<String, MemberSyncCacheState> states = {};
  final Map<String, Map<String, MemberSyncItemModel>> active = {};
  final Map<String, Map<String, MemberSyncItemModel>> staged = {};
  void Function()? afterDeltaCommit;
  bool failClearVault = false;
  bool failClearAll = false;
  int? profileQuarantineGeneration;
  Completer<void>? profileClearGate;
  Completer<void>? vaultIdsEntered;
  Completer<void>? vaultIdsGate;

  void _requireAvailable() {
    if (profileQuarantineGeneration != null) {
      throw const MemberSyncProfileQuarantinedException();
    }
  }

  @override
  Future<int> quarantineProfile() async {
    profileQuarantineGeneration = (profileQuarantineGeneration ?? 0) + 1;
    return profileQuarantineGeneration!;
  }

  @override
  Future<bool> clearQuarantinedProfile(int quarantineGeneration) async {
    final gate = profileClearGate;
    if (gate != null) await gate.future;
    if (failClearAll) throw StateError('simulated profile cleanup failure');
    if (profileQuarantineGeneration != quarantineGeneration) return false;
    states.clear();
    active.clear();
    staged.clear();
    profileQuarantineGeneration = null;
    return true;
  }

  @override
  Future<List<String>> vaultIds() async {
    _requireAvailable();
    final entered = vaultIdsEntered;
    if (entered != null && !entered.isCompleted) entered.complete();
    final gate = vaultIdsGate;
    if (gate != null) await gate.future;
    _requireAvailable();
    final result = states.keys.toList()..sort();
    return List<String>.unmodifiable(result);
  }

  @override
  Future<MemberSyncCacheState?> state(String vaultId) async {
    _requireAvailable();
    return states[vaultId];
  }

  @override
  Future<void> beginSnapshot(
    String vaultId, {
    required bool invalidateActive,
  }) async {
    _requireAvailable();
    staged[vaultId] = {};
    if (invalidateActive) {
      active.remove(vaultId);
      states.remove(vaultId);
    }
  }

  @override
  Future<void> appendSnapshot(
    String vaultId,
    List<MemberSyncItemModel> items,
  ) async {
    _requireAvailable();
    await _apply(staged.putIfAbsent(vaultId, () => {}), items);
  }

  @override
  Future<void> applyStagedDelta(
    String vaultId,
    List<MemberSyncItemModel> items,
  ) async {
    _requireAvailable();
    await _apply(staged.putIfAbsent(vaultId, () => {}), items);
  }

  @override
  Future<void> promoteSnapshot(
    String vaultId, {
    required String sequence,
    required MemberOfflineAccessContext accessContext,
    required Map<String, dynamic> memberVaultKey,
    required DateTime maximumObservedWallTime,
  }) async {
    _requireAvailable();
    active[vaultId] = Map.of(staged.remove(vaultId) ?? {});
    states[vaultId] = MemberSyncCacheState(
      sequence: sequence,
      accessContext: accessContext,
      memberVaultKey: memberVaultKey,
      maximumObservedWallTime: maximumObservedWallTime,
    );
  }

  @override
  Future<void> discardSnapshot(String vaultId) async {
    _requireAvailable();
    staged.remove(vaultId);
  }

  @override
  Future<void> applyDelta(
    String vaultId, {
    required String sequence,
    required List<MemberSyncItemModel> items,
    required MemberOfflineAccessContext accessContext,
    required Map<String, dynamic> memberVaultKey,
    required DateTime maximumObservedWallTime,
  }) async {
    _requireAvailable();
    await _apply(active.putIfAbsent(vaultId, () => {}), items);
    states[vaultId] = MemberSyncCacheState(
      sequence: sequence,
      accessContext: accessContext,
      memberVaultKey: memberVaultKey,
      maximumObservedWallTime: maximumObservedWallTime,
    );
    afterDeltaCommit?.call();
  }

  Future<void> _apply(
    Map<String, MemberSyncItemModel> target,
    List<MemberSyncItemModel> items,
  ) async {
    for (final item in items) {
      if (item.isTombstone) {
        target.remove(item.entryId);
      } else {
        target[item.entryId] = item;
      }
    }
  }

  @override
  Future<MemberSyncItemModel?> readHead(String vaultId, String entryId) async {
    _requireAvailable();
    return active[vaultId]?[entryId];
  }

  @override
  Stream<MemberSyncItemModel> readHeads(String vaultId) async* {
    _requireAvailable();
    yield* Stream.fromIterable(active[vaultId]?.values ?? const []);
  }

  @override
  Future<void> clearVault(String vaultId) async {
    _requireAvailable();
    if (failClearVault) throw StateError('simulated storage failure');
    states.remove(vaultId);
    active.remove(vaultId);
    staged.remove(vaultId);
  }

  @override
  Future<void> clearAll() async {
    if (failClearAll) throw StateError('simulated profile cleanup failure');
    states.clear();
    active.clear();
    staged.clear();
    profileQuarantineGeneration = null;
  }
}

final class _SearchMemoryCache extends _MemoryCache
    implements MemberSearchIndexCache {
  final Map<String, ({String binding, String encoded})> bundles = {};
  int writes = 0;
  bool failSearchWrite = false;
  @override
  bool get canWriteSearchIndex => true;
  String _binding(MemberSyncCacheState state) => jsonEncode([
    state.sequence,
    state.accessContext.toJson(),
    state.memberVaultKey,
  ]);
  @override
  Future<String?> readSearchIndex(
    String vaultId,
    MemberSyncCacheState expected,
  ) async {
    _requireAvailable();
    final state = states[vaultId];
    if (state == null || _binding(state) != _binding(expected)) return null;
    final stored = bundles[vaultId];
    return stored?.binding == _binding(expected) ? stored!.encoded : null;
  }

  @override
  Future<bool> writeSearchIndex(
    String vaultId,
    MemberSyncCacheState expected,
    String encoded,
  ) async {
    _requireAvailable();
    final state = states[vaultId];
    if (state == null || _binding(state) != _binding(expected)) return false;
    if (failSearchWrite) {
      throw StateError('synthetic derived cache write failure');
    }
    bundles[vaultId] = (binding: _binding(expected), encoded: encoded);
    writes++;
    return true;
  }

  @override
  Future<void> clearVault(String vaultId) async {
    await super.clearVault(vaultId);
    bundles.remove(vaultId);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MemberSnapshotPage snapshot;
  late _FakeRemote remote;
  late _MemoryCache cache;
  late _MockEntryCrypto entryCrypto;
  late _MockVaultKeys vaultKeys;
  late MemberSyncService service;
  late MemberSyncSessionAuthority authority;
  var now = DateTime.utc(2026, 8, 29, 8, 30);

  setUpAll(() {
    registerFallbackValue(Uint8List(32));
    registerFallbackValue(testVaultKey());
    registerFallbackValue(<String, dynamic>{});
  });

  setUp(() {
    now = DateTime.utc(2026, 8, 29, 8, 30);
    final fixture =
        jsonDecode(
              File(
                'test/fixtures/current_member_entry_sync_v2/valid-snapshot.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    snapshot = MemberSnapshotPage.fromJson(
      Map<String, dynamic>.from(fixture['response'] as Map),
    );
    authority = MemberSyncSessionAuthority(
      principalId: snapshot.accessContext.principalId,
      organizationId: snapshot.accessContext.organizationId,
      organizationMembershipGeneration:
          snapshot.accessContext.organizationMembershipGeneration,
      offlinePolicy: snapshot.accessContext.offlinePolicy,
      offlinePolicyVersion: snapshot.accessContext.offlinePolicyVersion,
    );
    remote = _FakeRemote()..snapshotPage = snapshot;
    remote.deltaResult = MemberDeltaSuccess(
      MemberDeltaPage.fromJson({
        'deltaUpperBound': snapshot.snapshotBaseSequence,
        'appliedThroughSequence': snapshot.snapshotBaseSequence,
        'accessContext': snapshot.accessContext.toJson(),
        'memberVaultKey': snapshot.memberVaultKey,
        'items': <Object?>[],
        'continuationCursor': null,
      }),
    );
    cache = _MemoryCache();
    entryCrypto = _MockEntryCrypto();
    vaultKeys = _MockVaultKeys();
    when(
      () => entryCrypto.openEntryDek(
        entryKey: any(named: 'entryKey'),
        vaultKey: any(named: 'vaultKey'),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
        entryId: any(named: 'entryId'),
      ),
    ).thenAnswer((_) async => testEntryKey());
    when(
      () => entryCrypto.openMemberIndex(
        envelope: any(named: 'envelope'),
        vaultKey: any(named: 'vaultKey'),
      ),
    ).thenAnswer(
      (_) async => {
        'schema': 'palladin.member-index.v1',
        'entryType': 'credential',
        'memberLabel': 'Offline credential',
        'description': 'offline',
        'icon': null,
        'color': null,
        'username': null,
        'urlDomain': null,
        'customIndex': <Object>[],
      },
    );
    service = MemberSyncService(
      remote: remote,
      cache: cache,
      entryCrypto: entryCrypto,
      vaultKeys: vaultKeys,
      now: () => now,
    );
  });

  test(
    'canonical index preserves account username without a secret read',
    () async {
      when(
        () => entryCrypto.openMemberIndex(
          envelope: any(named: 'envelope'),
          vaultKey: any(named: 'vaultKey'),
        ),
      ).thenAnswer(
        (_) async => {
          'schema': 'palladin.member-index.v1',
          'entryType': 'credential',
          'memberLabel': 'Broker',
          'description': null,
          'icon': null,
          'color': null,
          'username': 'account-one',
          'urlDomain': 'example.com',
          'customIndex': [],
        },
      );
      final vaultId = snapshot.accessContext.vaultId;
      await service.synchronize(
        vaultId: vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      final metadata = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      final dynamic entry = metadata.vaults[vaultId]!.entries.single;
      expect(entry.username, 'account-one');
      verifyNever(
        () => entryCrypto.openMemberSecret(
          entryKey: any(named: 'entryKey'),
          memberSecret: any(named: 'memberSecret'),
          vaultKey: any(named: 'vaultKey'),
          organizationId: any(named: 'organizationId'),
          vaultId: any(named: 'vaultId'),
          entryId: any(named: 'entryId'),
        ),
      );
    },
  );

  for (final invalidation in ['lock', 'expiry']) {
    test(
      'warm source reuse performs no crypto and rejects real $invalidation',
      () async {
        final vaultId = snapshot.accessContext.vaultId;
        await service.synchronize(
          vaultId: vaultId,
          vaultKey: testVaultKey(),
          minimumMemberKeyGeneration:
              snapshot.accessContext.memberKeyGeneration,
          authority: authority,
          authoritativeMemberVaultKey: snapshot.memberVaultKey,
        );
        const channel = MethodChannel('test/warm-member-source');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (_) async => 1);
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final access = AutoFillSourceAccessService(channel: channel);
        await access.begin(
          authority: authority,
          profileBinding: 'a' * 64,
          accountUnlock: const {},
        );
        final preparation = AutoFillSourcePreparationService(
          source: access,
          metadata: service,
          authority: MemberSyncSessionAuthorityProvider.independent(
            readClaims: () async => authority,
            sessionRevision: () => 0,
          ),
        );
        await preparation.synchronizePrepared(
          privateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: 'org',
          ),
          vaultIds: [vaultId],
        );
        clearInteractions(entryCrypto);
        clearInteractions(vaultKeys);
        for (var i = 0; i < 20; i++) {
          expect(preparation.preparedVaultIds(), [vaultId]);
        }
        expect(remote.snapshotRequests, 1);
        expect(remote.deltaRequests, 1);
        verifyZeroInteractions(entryCrypto);
        verifyZeroInteractions(vaultKeys);
        if (invalidation == 'lock') {
          service.lock();
        } else {
          now = snapshot.accessContext.notAfter.add(const Duration(seconds: 1));
        }
        expect(preparation.preparedVaultIds(), isNull);
      },
    );
  }

  test(
    'AutoFill metadata snapshot is current and requires no secret reveal',
    () async {
      final vaultId = snapshot.accessContext.vaultId;
      await service.synchronize(
        vaultId: vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      final metadata = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      expect(
        metadata.vaults[vaultId]!.entries.single.entryId,
        snapshot.items.single.entryId,
      );
      expect(
        metadata.vaults[vaultId]!.context.principalId,
        authority.principalId,
      );
      await service.revalidateAutoFillMetadata(metadata, authority: authority);
      expect(remote.snapshotRequests, 1);
      expect(remote.deltaRequests, 1);
      verifyNever(
        () => entryCrypto.openMemberSecret(
          entryKey: any(named: 'entryKey'),
          memberSecret: any(named: 'memberSecret'),
          vaultKey: any(named: 'vaultKey'),
          organizationId: any(named: 'organizationId'),
          vaultId: any(named: 'vaultId'),
          entryId: any(named: 'entryId'),
        ),
      );
      service.lock();
      await expectLater(
        service.revalidateAutoFillMetadata(metadata, authority: authority),
        throwsA(isA<LocalMemberEntryReadInvalidatedException>()),
      );
      await expectLater(
        service.readAutoFillMetadata(vaultIds: [vaultId], authority: authority),
        throwsA(isA<LocalMemberEntryReadInvalidatedException>()),
      );
    },
  );

  test(
    'AutoFill retained metadata rejects changed principal and expired lease',
    () async {
      final vaultId = snapshot.accessContext.vaultId;
      await service.synchronize(
        vaultId: vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      final metadata = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      final other = MemberSyncSessionAuthority(
        principalId: 'different-principal',
        organizationId: authority.organizationId,
        organizationMembershipGeneration:
            authority.organizationMembershipGeneration,
        offlinePolicy: authority.offlinePolicy,
        offlinePolicyVersion: authority.offlinePolicyVersion,
      );
      await expectLater(
        service.revalidateAutoFillMetadata(metadata, authority: other),
        throwsFormatException,
      );
      now = snapshot.accessContext.notAfter.add(const Duration(seconds: 1));
      await expectLater(
        service.revalidateAutoFillMetadata(metadata, authority: authority),
        throwsFormatException,
      );
    },
  );

  test(
    'AutoFill empty lease renewal preserves content but advances publication',
    () async {
      final vaultId = snapshot.accessContext.vaultId;
      Future<void> sync() async => service.synchronize(
        vaultId: vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      await sync();
      final before = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      final context = snapshot.accessContext.toJson();
      context['issuedAt'] = snapshot.accessContext.issuedAt
          .add(const Duration(minutes: 1))
          .toIso8601String();
      context['notAfter'] = snapshot.accessContext.notAfter
          .add(const Duration(minutes: 1))
          .toIso8601String();
      remote.deltaResult = MemberDeltaSuccess(
        MemberDeltaPage.fromJson({
          'deltaUpperBound': snapshot.snapshotBaseSequence,
          'appliedThroughSequence': snapshot.snapshotBaseSequence,
          'accessContext': context,
          'memberVaultKey': snapshot.memberVaultKey,
          'items': <Object?>[],
          'continuationCursor': null,
        }),
      );
      await sync();
      final after = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      expect(after.contentRevision, before.contentRevision);
      expect(
        after.publicationRevision,
        greaterThan(before.publicationRevision),
      );
      expect(
        service.canReuseAutoFillPublication(
          readGeneration: before.readGeneration,
          contentRevision: before.contentRevision,
          vaultIds: [vaultId],
        ),
        isTrue,
      );
      expect(
        service.canReuseAutoFillPublication(
          readGeneration: before.readGeneration,
          contentRevision: before.contentRevision,
          vaultIds: [],
        ),
        isFalse,
      );
      service.lock();
      expect(
        service.canReuseAutoFillPublication(
          readGeneration: before.readGeneration,
          contentRevision: before.contentRevision,
          vaultIds: [vaultId],
        ),
        isFalse,
      );
    },
  );

  test(
    'AutoFill changed commit then renewal never restores old content proof',
    () async {
      final vaultId = snapshot.accessContext.vaultId;
      Future<void> sync() async => service.synchronize(
        vaultId: vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      await sync();
      final before = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      final originalMaterial = await service.readCurrent(
        vaultId: vaultId,
        entryId: snapshot.items.single.entryId,
        authority: authority,
      );
      final next = (BigInt.parse(snapshot.snapshotBaseSequence) + BigInt.one)
          .toString();
      remote.deltaResult = MemberDeltaSuccess(
        MemberDeltaPage.fromJson({
          'deltaUpperBound': next,
          'appliedThroughSequence': next,
          'accessContext': snapshot.accessContext.toJson(),
          'memberVaultKey': snapshot.memberVaultKey,
          'items': <Object?>[],
          'continuationCursor': null,
        }),
      );
      cache.afterDeltaCommit = () {
        expect(
          service.canReuseAutoFillPublication(
            readGeneration: before.readGeneration,
            contentRevision: before.contentRevision,
            vaultIds: [vaultId],
          ),
          isFalse,
        );
      };
      await sync();
      final changed = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      expect(changed.contentRevision, greaterThan(before.contentRevision));
      await sync();
      final renewed = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      expect(renewed.contentRevision, changed.contentRevision);
      expect(
        () => service.validateAutoFillPublication(before),
        throwsA(isA<LocalMemberEntryReadInvalidatedException>()),
      );
      await expectLater(
        service.revalidateAutoFillMetadata(before, authority: authority),
        throwsA(isA<LocalMemberEntryReadInvalidatedException>()),
      );
      await expectLater(
        service.revalidateCurrent(
          vaultId: vaultId,
          entryId: snapshot.items.single.entryId,
          material: originalMaterial!,
          authority: authority,
          allowCompletedRenewal: true,
        ),
        throwsA(isA<LocalMemberEntryReadInvalidatedException>()),
      );
      expect(
        service.canReuseAutoFillPublication(
          readGeneration: before.readGeneration,
          contentRevision: before.contentRevision,
          vaultIds: [vaultId],
        ),
        isFalse,
      );
      expect(
        service.canReuseAutoFillPublication(
          readGeneration: renewed.readGeneration,
          contentRevision: renewed.contentRevision,
          vaultIds: [vaultId],
        ),
        isTrue,
      );
    },
  );

  test('AutoFill rejected shorter lease invalidates content proof', () async {
    final vaultId = snapshot.accessContext.vaultId;
    Future<void> sync() async => service.synchronize(
      vaultId: vaultId,
      vaultKey: testVaultKey(),
      minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
      authority: authority,
      authoritativeMemberVaultKey: snapshot.memberVaultKey,
    );
    await sync();
    final before = await service.readAutoFillMetadata(
      vaultIds: [vaultId],
      authority: authority,
    );
    final context = snapshot.accessContext.toJson();
    context['notAfter'] = snapshot.accessContext.notAfter
        .subtract(const Duration(minutes: 1))
        .toIso8601String();
    remote.deltaResult = MemberDeltaSuccess(
      MemberDeltaPage.fromJson({
        'deltaUpperBound': snapshot.snapshotBaseSequence,
        'appliedThroughSequence': snapshot.snapshotBaseSequence,
        'accessContext': context,
        'memberVaultKey': snapshot.memberVaultKey,
        'items': <Object?>[],
        'continuationCursor': null,
      }),
    );
    await expectLater(sync(), throwsFormatException);
    expect(
      service.canReuseAutoFillPublication(
        readGeneration: before.readGeneration,
        contentRevision: before.contentRevision,
        vaultIds: [vaultId],
      ),
      isFalse,
    );
  });

  for (final field in ['vaultKeyVersion', 'offlinePolicyVersion']) {
    test('AutoFill rejected $field change cannot reuse old content', () async {
      final vaultId = snapshot.accessContext.vaultId;
      Future<void> sync() async => service.synchronize(
        vaultId: vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      await sync();
      final before = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      final context = snapshot.accessContext.toJson();
      context[field] = (context[field] as int) + 1;
      remote.deltaResult = MemberDeltaSuccess(
        MemberDeltaPage.fromJson({
          'deltaUpperBound': snapshot.snapshotBaseSequence,
          'appliedThroughSequence': snapshot.snapshotBaseSequence,
          'accessContext': context,
          'memberVaultKey': snapshot.memberVaultKey,
          'items': <Object?>[],
          'continuationCursor': null,
        }),
      );
      await expectLater(sync(), throwsFormatException);
      expect(
        service.canReuseAutoFillPublication(
          readGeneration: before.readGeneration,
          contentRevision: before.contentRevision,
          vaultIds: [vaultId],
        ),
        isFalse,
      );
    });
  }

  test(
    'AutoFill stale sync failure cannot invalidate new session content',
    () async {
      final vaultId = snapshot.accessContext.vaultId;
      Future<void> sync() async => service.synchronize(
        vaultId: vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      await sync();
      final held = Completer<MemberDeltaResult>();
      remote.deltaCompleter = held;
      final requests = remote.deltaRequests;
      final old = sync();
      final failure = expectLater(old, throwsStateError);
      while (remote.deltaRequests == requests) {
        await Future<void>.delayed(Duration.zero);
      }
      service.lock();
      remote.deltaCompleter = null;
      await sync();
      final current = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      expect(
        service.canReuseAutoFillPublication(
          readGeneration: current.readGeneration,
          contentRevision: current.contentRevision,
          vaultIds: [vaultId],
        ),
        isTrue,
      );
      held.completeError(StateError('synthetic old-session transport failure'));
      await failure;
      expect(
        service.canReuseAutoFillPublication(
          readGeneration: current.readGeneration,
          contentRevision: current.contentRevision,
          vaultIds: [vaultId],
        ),
        isTrue,
      );
    },
  );

  test(
    'AutoFill publication rejects same-session failed sync before commit',
    () async {
      final vaultId = snapshot.accessContext.vaultId;
      Future<void> sync() async => service.synchronize(
        vaultId: vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      await sync();
      final metadata = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      remote.deltaResponder = (_, _) =>
          throw StateError('synthetic transport failure');
      await expectLater(sync(), throwsStateError);
      expect(
        () => service.validateAutoFillPublication(metadata),
        throwsA(isA<LocalMemberEntryReadInvalidatedException>()),
      );
    },
  );

  test(
    'AutoFill rejects an in-flight commit but accepts completed unchanged authority',
    () async {
      final vaultId = snapshot.accessContext.vaultId;
      Future<void> sync() async => service.synchronize(
        vaultId: vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      await sync();
      final metadata = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      service.validateAutoFillPublication(metadata);
      var observedCommit = false;
      cache.afterDeltaCommit = () {
        observedCommit = true;
        expect(
          () => service.validateAutoFillPublication(metadata),
          throwsA(isA<LocalMemberEntryReadInvalidatedException>()),
        );
      };
      await sync();
      expect(observedCommit, isTrue);
      service.validateAutoFillPublication(metadata);
      final current = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      expect(
        current.publicationRevision,
        greaterThan(metadata.publicationRevision),
      );
      service.validateAutoFillPublication(current);
    },
  );

  test(
    'AutoFill publication rejects an in-flight authoritative synchronization',
    () async {
      final vaultId = snapshot.accessContext.vaultId;
      Future<MemberSyncResult> sync() => service.synchronize(
        vaultId: vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      await sync();
      final metadata = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      remote.deltaCompleter = Completer<MemberDeltaResult>();
      final pending = sync();
      expect(
        service.canReuseAutoFillPublication(
          readGeneration: metadata.readGeneration,
          contentRevision: metadata.contentRevision,
          vaultIds: [vaultId],
        ),
        isFalse,
      );
      expect(
        () => service.validateAutoFillPublication(metadata),
        throwsA(isA<LocalMemberEntryReadInvalidatedException>()),
      );
      remote.deltaCompleter!.complete(remote.deltaResult);
      await pending;
    },
  );

  for (final invalidation in ['lock', 'purgeVault', 'purgeAll', 'expiry']) {
    test('AutoFill synchronous publication rejects $invalidation', () async {
      final vaultId = snapshot.accessContext.vaultId;
      await service.synchronize(
        vaultId: vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      final metadata = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      switch (invalidation) {
        case 'lock':
          service.lock();
        case 'purgeVault':
          await service.purgeVault(vaultId);
        case 'purgeAll':
          await service.purgeAll();
        case 'expiry':
          now = snapshot.accessContext.notAfter;
      }
      if (invalidation != 'expiry') {
        expect(
          service.canReuseAutoFillPublication(
            readGeneration: metadata.readGeneration,
            contentRevision: metadata.contentRevision,
            vaultIds: [vaultId],
          ),
          isFalse,
        );
      }
      expect(
        () => service.validateAutoFillPublication(metadata),
        throwsA(isA<LocalMemberEntryReadInvalidatedException>()),
      );
    });
  }

  test('an unreadable or unsupported Entry does not fail the list', () async {
    const unreadableId = '44444444-4444-4444-8444-444444444444';
    const futureId = '55555555-5555-4555-8555-555555555555';
    final fixture =
        jsonDecode(
              File(
                'test/fixtures/current_member_entry_sync_v2/valid-snapshot.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final response = Map<String, dynamic>.from(fixture['response'] as Map);
    final item = (response['items'] as List).single as Map;
    Object? copyAs(String id) =>
        jsonDecode(jsonEncode(item).replaceAll(item['entryId'] as String, id));
    response['items'] = [item, copyAs(unreadableId), copyAs(futureId)];
    remote.snapshotPage = MemberSnapshotPage.fromJson(response);
    when(
      () => entryCrypto.openMemberIndex(
        envelope: any(named: 'envelope'),
        vaultKey: any(named: 'vaultKey'),
      ),
    ).thenAnswer((invocation) async {
      final envelope =
          invocation.namedArguments[#envelope] as Map<String, dynamic>;
      final scope = (envelope['descriptor'] as Map)['scope'] as Map;
      if (scope['entryId'] == unreadableId) {
        throw const VaultPlaintextFormatException('schema');
      }
      return {
        'schema': 'palladin.member-index.v1',
        'entryType': scope['entryId'] == futureId
            ? 'unsupported'
            : 'credential',
        'memberLabel': 'Readable',
        'description': null,
        'icon': null,
        'color': null,
        'username': null,
        'urlDomain': null,
        'customIndex': <Object>[],
      };
    });

    final vaultId = snapshot.accessContext.vaultId;
    await service.synchronize(
      vaultId: vaultId,
      vaultKey: testVaultKey(),
      minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
      authority: authority,
      authoritativeMemberVaultKey: snapshot.memberVaultKey,
    );

    final entries = {
      for (final entry in service.entries(vaultId)) entry.entryId: entry,
    };
    expect(entries, hasLength(3));
    expect(entries[futureId]!.type, EntryType.unsupported);
    expect(entries[futureId]!.corrupt, isFalse);
    expect(entries[futureId]!.memberLabel, 'Readable');
    expect(entries[unreadableId]!.corrupt, isTrue);
    expect(entries[unreadableId]!.memberLabel, isEmpty);
    expect(entries[item['entryId']]!.corrupt, isFalse);
    expect(entries[item['entryId']]!.memberLabel, 'Readable');
  });

  test('initial synchronization is snapshot plus one closing delta', () async {
    final durable = expectLater(
      service.durableUpdates,
      emits(snapshot.accessContext.vaultId),
    );

    final result = await service.synchronize(
      vaultId: snapshot.accessContext.vaultId,
      vaultKey: testVaultKey(),
      minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
      authority: authority,
      authoritativeMemberVaultKey: snapshot.memberVaultKey,
    );

    expect(remote.snapshotRequests, 1);
    expect(remote.deltaRequests, 1);
    expect(result.usedSnapshot, isTrue);
    expect(result.entryCount, 1);
    expect(cache.states, hasLength(1));
    await durable;
  });

  test(
    'durable snapshot signal follows pagination and closing-delta index commit',
    () async {
      final firstPage = MemberSnapshotPage(
        snapshotBaseSequence: snapshot.snapshotBaseSequence,
        accessContext: snapshot.accessContext,
        memberVaultKey: snapshot.memberVaultKey,
        items: const [],
        nextCursor: 'page-2',
      );
      remote.snapshotResponder = (cursor) =>
          cursor == null ? firstPage : snapshot;
      List<MemberIndexEntry>? entriesAtSignal;
      final subscription = service.durableUpdates.listen((vaultId) {
        entriesAtSignal = service.entries(vaultId);
      });
      addTearDown(subscription.cancel);

      await service.synchronize(
        vaultId: snapshot.accessContext.vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      await Future<void>.delayed(Duration.zero);

      expect(remote.snapshotRequests, 2);
      expect(remote.deltaRequests, 1);
      expect(entriesAtSignal?.map((entry) => entry.entryId), [
        snapshot.items.single.entryId,
      ]);
      expect(cache.states[snapshot.accessContext.vaultId]?.sequence, '12');
    },
  );

  test(
    'durable delta signal follows the current candidate-set commit',
    () async {
      await service.synchronize(
        vaultId: snapshot.accessContext.vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      remote.deltaResult = MemberDeltaSuccess(
        MemberDeltaPage.fromJson({
          'deltaUpperBound': '13',
          'appliedThroughSequence': '13',
          'accessContext': snapshot.accessContext.toJson(),
          'memberVaultKey': snapshot.memberVaultKey,
          'items': [
            {
              'entryId': snapshot.items.single.entryId,
              'kind': 'tombstone',
              'state': null,
              'updatedAt': null,
              'currentRevision': null,
              'memberIndexRevision': null,
              'currentKeyVersion': null,
              'entryKey': null,
              'memberIndex': null,
              'memberSecret': null,
            },
          ],
          'continuationCursor': null,
        }),
      );
      List<MemberIndexEntry>? entriesAtSignal;
      final subscription = service.durableUpdates.listen((vaultId) {
        entriesAtSignal = service.entries(vaultId);
      });
      addTearDown(subscription.cancel);

      await service.synchronize(
        vaultId: snapshot.accessContext.vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      await Future<void>.delayed(Duration.zero);

      expect(remote.snapshotRequests, 1);
      expect(remote.deltaRequests, 2);
      expect(entriesAtSignal, isEmpty);
      expect(cache.states[snapshot.accessContext.vaultId]?.sequence, '13');
    },
  );

  for (final duringReveal in [false, true]) {
    test(
      'completed renewal preserves prepared authority (reveal=$duringReveal)',
      () async {
        final vaultId = snapshot.accessContext.vaultId;
        Future<void> sync() async => service.synchronize(
          vaultId: vaultId,
          vaultKey: testVaultKey(),
          minimumMemberKeyGeneration:
              snapshot.accessContext.memberKeyGeneration,
          authority: authority,
          authoritativeMemberVaultKey: snapshot.memberVaultKey,
        );
        await sync();
        final metadata = await service.readAutoFillMetadata(
          vaultIds: [vaultId],
          authority: authority,
        );
        final material = await service.readCurrent(
          vaultId: vaultId,
          entryId: snapshot.items.single.entryId,
          authority: authority,
        );
        final renewed = {
          ...snapshot.accessContext.toJson(),
          'issuedAt': snapshot.accessContext.issuedAt
              .add(const Duration(seconds: 30))
              .toIso8601String(),
          'notAfter': snapshot.accessContext.notAfter
              .add(const Duration(seconds: 30))
              .toIso8601String(),
        };
        remote.deltaResult = MemberDeltaSuccess(
          MemberDeltaPage.fromJson({
            'deltaUpperBound': snapshot.snapshotBaseSequence,
            'appliedThroughSequence': snapshot.snapshotBaseSequence,
            'accessContext': renewed,
            'memberVaultKey': snapshot.memberVaultKey,
            'items': <Object?>[],
            'continuationCursor': null,
          }),
        );
        await sync();
        if (duringReveal) {
          await service.revalidateCurrent(
            vaultId: vaultId,
            entryId: snapshot.items.single.entryId,
            material: material!,
            authority: authority,
            allowCompletedRenewal: true,
          );
          // Ordinary reads retain their strict per-operation lease fence.
          await expectLater(
            service.revalidateCurrent(
              vaultId: vaultId,
              entryId: snapshot.items.single.entryId,
              material: material,
              authority: authority,
            ),
            throwsA(isA<LocalMemberEntryReadInvalidatedException>()),
          );
          now = snapshot.accessContext.notAfter.add(const Duration(seconds: 1));
          await expectLater(
            service.revalidateCurrent(
              vaultId: vaultId,
              entryId: snapshot.items.single.entryId,
              material: material,
              authority: authority,
              allowCompletedRenewal: true,
            ),
            throwsA(isA<LocalMemberEntryReadInvalidatedException>()),
          );
        } else {
          service.validateAutoFillPublication(metadata);
          await service.revalidateAutoFillMetadata(
            metadata,
            authority: authority,
          );
        }
      },
    );
  }

  test(
    'old prepared revalidation failure cannot purge a new unlocked session',
    () async {
      final vaultId = snapshot.accessContext.vaultId;
      Future<void> sync() async => service.synchronize(
        vaultId: vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      await sync();
      final material = await service.readCurrent(
        vaultId: vaultId,
        entryId: snapshot.items.single.entryId,
        authority: authority,
      );
      final held = Completer<MemberDeltaResult>();
      remote.deltaCompleter = held;
      final oldSync = sync();
      final syncRejected = expectLater(oldSync, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      final oldRead = service.revalidateCurrent(
        vaultId: vaultId,
        entryId: snapshot.items.single.entryId,
        material: material!,
        authority: authority,
        allowCompletedRenewal: true,
      );
      final readRejected = expectLater(
        oldRead,
        throwsA(isA<LocalMemberEntryReadInvalidatedException>()),
      );
      service.lock();
      remote.deltaCompleter = null;
      await sync();
      final current = await service.readAutoFillMetadata(
        vaultIds: [vaultId],
        authority: authority,
      );
      held.completeError(StateError('synthetic old transport failure'));
      await syncRejected;
      await readRejected;
      service.validateAutoFillPublication(current);
      expect(cache.states.containsKey(vaultId), isTrue);
    },
  );

  test('public local reader returns one complete ciphertext item', () async {
    await service.synchronize(
      vaultId: snapshot.accessContext.vaultId,
      vaultKey: testVaultKey(),
      minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
      authority: authority,
      authoritativeMemberVaultKey: snapshot.memberVaultKey,
    );

    final material = await service.readCurrent(
      vaultId: snapshot.accessContext.vaultId,
      entryId: snapshot.items.single.entryId,
      authority: authority,
    );

    expect(material?.item.memberIndex, isNotNull);
    expect(material?.item.memberSecret, isNotNull);
    expect(material?.item.entryKey, isNotNull);
    expect(material?.accessContext.notAfter, snapshot.accessContext.notAfter);
  });

  Future<_SearchMemoryCache> enableSearchCache() async {
    final searchCache = _SearchMemoryCache();
    cache = searchCache;
    service = MemberSyncService(
      remote: remote,
      cache: cache,
      entryCrypto: entryCrypto,
      vaultKeys: vaultKeys,
      now: () => now,
    );
    when(
      () => vaultKeys.openMemberVaultKey(
        any(),
        any(),
        expectedOrganizationId: any(named: 'expectedOrganizationId'),
        expectedVaultId: any(named: 'expectedVaultId'),
        expectedVaultKeyVersion: any(named: 'expectedVaultKeyVersion'),
        expectedMemberKeyGeneration: any(named: 'expectedMemberKeyGeneration'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
      ),
    ).thenAnswer((_) async => testVaultKey());
    return searchCache;
  }

  test(
    'persisted search index reopens after lock without per-entry crypto',
    () async {
      await enableSearchCache();
      await service.synchronize(
        vaultId: snapshot.accessContext.vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      service.lock();
      clearInteractions(entryCrypto);
      when(
        () => vaultKeys.openMemberVaultKey(
          any(),
          any(),
          expectedOrganizationId: any(named: 'expectedOrganizationId'),
          expectedVaultId: any(named: 'expectedVaultId'),
          expectedVaultKeyVersion: any(named: 'expectedVaultKeyVersion'),
          expectedMemberKeyGeneration: any(
            named: 'expectedMemberKeyGeneration',
          ),
          memberKeyVersion: any(named: 'memberKeyVersion'),
        ),
      ).thenAnswer((_) async => testVaultKey());
      await service.unlockCached(
        vaultId: snapshot.accessContext.vaultId,
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: 'org',
        ),
        authority: authority,
      );
      expect(service.search('offline'), hasLength(1));
      verifyNever(
        () => entryCrypto.openEntryDek(
          entryKey: any(named: 'entryKey'),
          vaultKey: any(named: 'vaultKey'),
          organizationId: any(named: 'organizationId'),
          vaultId: any(named: 'vaultId'),
          entryId: any(named: 'entryId'),
        ),
      );
      verifyNever(
        () => entryCrypto.openMemberIndex(
          envelope: any(named: 'envelope'),
          vaultKey: any(named: 'vaultKey'),
        ),
      );
      expect(remote.snapshotRequests, 1);
      expect(remote.deltaRequests, 1);
    },
  );

  for (final change in ['insert', 'edit', 'archive', 'delete']) {
    test(
      'persisted search index includes $change after delta and process restart',
      () async {
        final searchCache = await enableSearchCache();
        final vaultId = snapshot.accessContext.vaultId;
        await service.synchronize(
          vaultId: vaultId,
          vaultKey: testVaultKey(),
          minimumMemberKeyGeneration:
              snapshot.accessContext.memberKeyGeneration,
          authority: authority,
          authoritativeMemberVaultKey: snapshot.memberVaultKey,
        );
        final oldId = snapshot.items.single.entryId;
        final id = change == 'insert'
            ? '99999999-9999-4999-8999-999999999999'
            : oldId;
        final item =
            jsonDecode(jsonEncode(snapshot.items.single.toJson()))
                as Map<String, dynamic>;
        item['entryId'] = id;
        if (change == 'delete') {
          item['kind'] = 'tombstone';
          for (final field in [
            'state',
            'updatedAt',
            'currentRevision',
            'memberIndexRevision',
            'currentKeyVersion',
            'entryKey',
            'memberIndex',
            'memberSecret',
          ]) {
            item[field] = null;
          }
        } else {
          item['currentRevision'] = '13';
          item['memberIndexRevision'] = '13';
          if (change == 'archive') item['state'] = 'archived';
          for (final field in ['entryKey', 'memberIndex', 'memberSecret']) {
            final descriptor = (item[field] as Map)['descriptor'] as Map;
            (descriptor['scope'] as Map)['entryId'] = id;
            if (field != 'entryKey') descriptor['resourceRevision'] = '13';
          }
        }
        when(
          () => entryCrypto.openMemberIndex(
            envelope: any(named: 'envelope'),
            vaultKey: any(named: 'vaultKey'),
          ),
        ).thenAnswer(
          (_) async => {
            'schema': 'palladin.member-index.v1',
            'memberLabel': 'Changed account',
            'entryType': 'credential',
            'description': null,
            'icon': null,
            'color': null,
            'urlDomain': 'example.invalid',
            'customIndex': [],
            'username': 'synthetic@example.invalid',
          },
        );
        remote.deltaResult = MemberDeltaSuccess(
          MemberDeltaPage.fromJson({
            'deltaUpperBound': '13',
            'appliedThroughSequence': '13',
            'accessContext': snapshot.accessContext.toJson(),
            'memberVaultKey': snapshot.memberVaultKey,
            'items': [item],
            'continuationCursor': null,
          }),
        );
        await service.synchronize(
          vaultId: vaultId,
          vaultKey: testVaultKey(),
          minimumMemberKeyGeneration:
              snapshot.accessContext.memberKeyGeneration,
          authority: authority,
          authoritativeMemberVaultKey: snapshot.memberVaultKey,
        );
        service.lock();
        clearInteractions(entryCrypto);
        service = MemberSyncService(
          remote: remote,
          cache: searchCache,
          entryCrypto: entryCrypto,
          vaultKeys: vaultKeys,
          now: () => now,
        );
        await service.unlockCached(
          vaultId: vaultId,
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: 'org',
          ),
          authority: authority,
        );
        final entries = service.entries(vaultId);
        expect(
          entries,
          hasLength(
            change == 'insert'
                ? 2
                : change == 'delete'
                ? 0
                : 1,
          ),
        );
        if (change != 'delete') {
          final updated = entries.singleWhere((e) => e.entryId == id);
          expect(updated.memberLabel, 'Changed account');
          expect(updated.username, 'synthetic@example.invalid');
          expect(
            updated.state,
            change == 'archive'
                ? MemberEntryState.archived
                : MemberEntryState.active,
          );
        }
        verifyNever(
          () => entryCrypto.openMemberIndex(
            envelope: any(named: 'envelope'),
            vaultKey: any(named: 'vaultKey'),
          ),
        );
        expect(remote.snapshotRequests, 1);
        expect(remote.deltaRequests, 2);
      },
    );
  }

  for (final damage in ['missing', 'corrupt']) {
    test(
      'persisted search index $damage rebuilds without deleting canonical entries',
      () async {
        final searchCache = await enableSearchCache();
        final vaultId = snapshot.accessContext.vaultId;
        await service.synchronize(
          vaultId: vaultId,
          vaultKey: testVaultKey(),
          minimumMemberKeyGeneration:
              snapshot.accessContext.memberKeyGeneration,
          authority: authority,
          authoritativeMemberVaultKey: snapshot.memberVaultKey,
        );
        service.lock();
        if (damage == 'missing') {
          searchCache.bundles.clear();
        } else {
          searchCache.bundles[vaultId] = (
            binding: searchCache.bundles[vaultId]!.binding,
            encoded: 'corrupt',
          );
        }
        clearInteractions(entryCrypto);
        await service.unlockCached(
          vaultId: vaultId,
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: 'org',
          ),
          authority: authority,
        );
        expect(service.entries(vaultId), hasLength(1));
        expect(searchCache.active[vaultId], hasLength(1));
        verify(
          () => entryCrypto.openMemberIndex(
            envelope: any(named: 'envelope'),
            vaultKey: any(named: 'vaultKey'),
          ),
        ).called(1);
        service.lock();
        clearInteractions(entryCrypto);
        await service.unlockCached(
          vaultId: vaultId,
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: 'org',
          ),
          authority: authority,
        );
        verifyNever(
          () => entryCrypto.openMemberIndex(
            envelope: any(named: 'envelope'),
            vaultKey: any(named: 'vaultKey'),
          ),
        );
      },
    );
  }

  test(
    'derived cache write failure preserves canonical data and offline results',
    () async {
      final searchCache = await enableSearchCache();
      final vaultId = snapshot.accessContext.vaultId;
      await service.synchronize(
        vaultId: vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      service.lock();
      searchCache.bundles.clear();
      searchCache.failSearchWrite = true;
      await service.unlockCached(
        vaultId: vaultId,
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: 'org',
        ),
        authority: authority,
      );
      expect(service.entries(vaultId), hasLength(1));
      expect(searchCache.active[vaultId], hasLength(1));
      expect(searchCache.states, contains(vaultId));
    },
  );

  test('persisted search index cannot bypass expired lease', () async {
    await enableSearchCache();
    final vaultId = snapshot.accessContext.vaultId;
    await service.synchronize(
      vaultId: vaultId,
      vaultKey: testVaultKey(),
      minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
      authority: authority,
      authoritativeMemberVaultKey: snapshot.memberVaultKey,
    );
    service.lock();
    now = snapshot.accessContext.notAfter;
    await expectLater(
      service.unlockCached(
        vaultId: vaultId,
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: 'org',
        ),
        authority: authority,
      ),
      throwsA(anything),
    );
    expect(service.entries(vaultId), isEmpty);
    expect((cache as _SearchMemoryCache).bundles, isEmpty);
  });

  test('offline unlock discovers and reopens persisted generations', () async {
    await service.synchronize(
      vaultId: snapshot.accessContext.vaultId,
      vaultKey: testVaultKey(),
      minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
      authority: authority,
      authoritativeMemberVaultKey: snapshot.memberVaultKey,
    );
    const corruptVaultId = '00000000-0000-4000-8000-000000000000';
    cache.states[corruptVaultId] = MemberSyncCacheState(
      sequence: '1',
      accessContext: snapshot.accessContext,
      memberVaultKey: snapshot.memberVaultKey,
      maximumObservedWallTime: now,
    );
    cache.active[corruptVaultId] = {};
    service.lock();
    when(
      () => vaultKeys.openMemberVaultKey(
        any(),
        any(),
        expectedOrganizationId: any(named: 'expectedOrganizationId'),
        expectedVaultId: any(named: 'expectedVaultId'),
        expectedVaultKeyVersion: any(named: 'expectedVaultKeyVersion'),
        expectedMemberKeyGeneration: any(named: 'expectedMemberKeyGeneration'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
      ),
    ).thenAnswer((_) async => testVaultKey());

    final vaultIds = await service.unlockAllCached(
      memberPrivateKey: testSessionMemberKeyFrom(
        Uint8List(32),
        organizationId: 'org',
      ),
      authority: authority,
    );

    expect(vaultIds, [snapshot.accessContext.vaultId]);
    expect(cache.states, isNot(contains(corruptVaultId)));
    expect(service.entries(snapshot.accessContext.vaultId), hasLength(1));
    expect(remote.snapshotRequests, 1);
    expect(remote.deltaRequests, 1);
  });

  test(
    'offline reopen aborts all Vaults when lock invalidates session',
    () async {
      const firstVaultId = '11111111-0000-4000-8000-000000000000';
      final firstContextJson = snapshot.accessContext.toJson()
        ..['vaultId'] = firstVaultId;
      final firstMemberVaultKey = Map<String, dynamic>.from(
        snapshot.memberVaultKey,
      );
      final wrapped = Map<String, dynamic>.from(
        firstMemberVaultKey['wrappedVaultKey'] as Map,
      );
      final descriptor = Map<String, dynamic>.from(
        wrapped['descriptor'] as Map,
      );
      final scope = Map<String, dynamic>.from(descriptor['scope'] as Map)
        ..['vaultId'] = firstVaultId;
      descriptor['scope'] = scope;
      wrapped['descriptor'] = descriptor;
      firstMemberVaultKey['wrappedVaultKey'] = wrapped;
      cache.states[firstVaultId] = MemberSyncCacheState(
        sequence: '1',
        accessContext: MemberOfflineAccessContext.fromJson(firstContextJson),
        memberVaultKey: firstMemberVaultKey,
        maximumObservedWallTime: now,
      );
      cache.active[firstVaultId] = {};
      cache.states[snapshot.accessContext.vaultId] = MemberSyncCacheState(
        sequence: snapshot.snapshotBaseSequence,
        accessContext: snapshot.accessContext,
        memberVaultKey: snapshot.memberVaultKey,
        maximumObservedWallTime: now,
      );
      cache.active[snapshot.accessContext.vaultId] = {
        for (final item in snapshot.items) item.entryId: item,
      };
      var openCalls = 0;
      when(
        () => vaultKeys.openMemberVaultKey(
          any(),
          any(),
          expectedOrganizationId: any(named: 'expectedOrganizationId'),
          expectedVaultId: any(named: 'expectedVaultId'),
          expectedVaultKeyVersion: any(named: 'expectedVaultKeyVersion'),
          expectedMemberKeyGeneration: any(
            named: 'expectedMemberKeyGeneration',
          ),
          memberKeyVersion: any(named: 'memberKeyVersion'),
        ),
      ).thenAnswer((_) async {
        openCalls += 1;
        return testVaultKey();
      });
      cache.vaultIdsEntered = Completer<void>();
      cache.vaultIdsGate = Completer<void>();

      final reopen = service.unlockAllCached(
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: 'org',
        ),
        authority: authority,
      );
      await cache.vaultIdsEntered!.future;
      service.lock();
      cache.vaultIdsGate!.complete();

      await expectLater(reopen, throwsA(anything));

      expect(openCalls, 0);
      expect(service.entries(snapshot.accessContext.vaultId), isEmpty);
    },
  );

  test(
    'future lifecycle metadata does not reject an authenticated generation',
    () async {
      final itemJson = snapshot.items.single.toJson()..['state'] = 'future';
      remote.snapshotPage = MemberSnapshotPage(
        snapshotBaseSequence: snapshot.snapshotBaseSequence,
        accessContext: snapshot.accessContext,
        memberVaultKey: snapshot.memberVaultKey,
        items: [MemberSyncItemModel.fromJson(itemJson)],
      );
      await service.synchronize(
        vaultId: snapshot.accessContext.vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      expect(
        service.entries(snapshot.accessContext.vaultId).single.state.name,
        'unknown',
      );
      expect(cache.active[snapshot.accessContext.vaultId], hasLength(1));
    },
  );

  test('corrupt MemberSecret binding rejects whole generation', () async {
    final itemJson = snapshot.items.single.toJson();
    final secret = Map<String, dynamic>.from(itemJson['memberSecret'] as Map);
    final descriptor = Map<String, dynamic>.from(secret['descriptor'] as Map);
    secret['descriptor'] = {...descriptor, 'resourceRevision': '999'};
    itemJson['memberSecret'] = secret;
    remote.snapshotPage = MemberSnapshotPage(
      snapshotBaseSequence: snapshot.snapshotBaseSequence,
      accessContext: snapshot.accessContext,
      memberVaultKey: snapshot.memberVaultKey,
      items: [MemberSyncItemModel.fromJson(itemJson)],
    );

    await expectLater(
      service.synchronize(
        vaultId: snapshot.accessContext.vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      ),
      throwsFormatException,
    );
    expect(cache.states, isEmpty);
    expect(cache.active, isEmpty);
  });

  test(
    'accepts an independently versioned EntryKey wrapper after Entry edit',
    () async {
      final itemJson = snapshot.items.single.toJson();
      itemJson['currentRevision'] = '13';
      itemJson['memberIndexRevision'] = '13';

      final memberIndex = Map<String, dynamic>.from(
        itemJson['memberIndex'] as Map,
      );
      final indexDescriptor = Map<String, dynamic>.from(
        memberIndex['descriptor'] as Map,
      );
      memberIndex['descriptor'] = {
        ...indexDescriptor,
        'resourceRevision': '13',
      };
      itemJson['memberIndex'] = memberIndex;

      final memberSecret = Map<String, dynamic>.from(
        itemJson['memberSecret'] as Map,
      );
      final secretDescriptor = Map<String, dynamic>.from(
        memberSecret['descriptor'] as Map,
      );
      memberSecret['descriptor'] = {
        ...secretDescriptor,
        'resourceRevision': '13',
      };
      itemJson['memberSecret'] = memberSecret;

      // A normal edit reuses the Entry DEK, so the EntryKey wrapper remains
      // at revision 12 while MemberIndex and MemberSecret advance to 13.
      expect(
        ((itemJson['entryKey'] as Map)['descriptor']
            as Map)['resourceRevision'],
        '12',
      );
      remote.snapshotPage = MemberSnapshotPage(
        snapshotBaseSequence: snapshot.snapshotBaseSequence,
        accessContext: snapshot.accessContext,
        memberVaultKey: snapshot.memberVaultKey,
        items: [MemberSyncItemModel.fromJson(itemJson)],
      );

      final result = await service.synchronize(
        vaultId: snapshot.accessContext.vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );

      expect(result.entryCount, 1);
      expect(
        service.entries(snapshot.accessContext.vaultId).single.revision,
        '13',
      );
      expect(cache.states, hasLength(1));
    },
  );

  test('mismatched MemberIndex resource revision rejects generation', () async {
    final itemJson = snapshot.items.single.toJson();
    final memberIndex = Map<String, dynamic>.from(
      itemJson['memberIndex'] as Map,
    );
    final descriptor = Map<String, dynamic>.from(
      memberIndex['descriptor'] as Map,
    );
    memberIndex['descriptor'] = {...descriptor, 'resourceRevision': '11'};
    itemJson['memberIndex'] = memberIndex;
    remote.snapshotPage = MemberSnapshotPage(
      snapshotBaseSequence: snapshot.snapshotBaseSequence,
      accessContext: snapshot.accessContext,
      memberVaultKey: snapshot.memberVaultKey,
      items: [MemberSyncItemModel.fromJson(itemJson)],
    );

    await expectLater(
      service.synchronize(
        vaultId: snapshot.accessContext.vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      ),
      throwsFormatException,
    );
    expect(cache.states, isEmpty);
  });

  test('split current projection revisions reject whole generation', () async {
    final itemJson = snapshot.items.single.toJson();
    itemJson['memberIndexRevision'] = '11';
    final memberIndex = Map<String, dynamic>.from(
      itemJson['memberIndex'] as Map,
    );
    final descriptor = Map<String, dynamic>.from(
      memberIndex['descriptor'] as Map,
    );
    memberIndex['descriptor'] = {...descriptor, 'resourceRevision': '11'};
    itemJson['memberIndex'] = memberIndex;
    remote.snapshotPage = MemberSnapshotPage(
      snapshotBaseSequence: snapshot.snapshotBaseSequence,
      accessContext: snapshot.accessContext,
      memberVaultKey: snapshot.memberVaultKey,
      items: [MemberSyncItemModel.fromJson(itemJson)],
    );

    await expectLater(
      service.synchronize(
        vaultId: snapshot.accessContext.vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      ),
      throwsFormatException,
    );
    expect(cache.states, isEmpty);
    expect(cache.active, isEmpty);
  });

  test('misbound EntryKey wrapping Vault-key version is rejected', () async {
    final itemJson = snapshot.items.single.toJson();
    final entryKey = Map<String, dynamic>.from(itemJson['entryKey'] as Map);
    final descriptor = Map<String, dynamic>.from(entryKey['descriptor'] as Map);
    entryKey['descriptor'] = {
      ...descriptor,
      'binding': {'wrappingVaultKeyVersion': 2},
    };
    itemJson['entryKey'] = entryKey;
    remote.snapshotPage = MemberSnapshotPage(
      snapshotBaseSequence: snapshot.snapshotBaseSequence,
      accessContext: snapshot.accessContext,
      memberVaultKey: snapshot.memberVaultKey,
      items: [MemberSyncItemModel.fromJson(itemJson)],
    );

    await expectLater(
      service.synchronize(
        vaultId: snapshot.accessContext.vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      ),
      throwsFormatException,
    );
    expect(cache.states, isEmpty);
  });

  test('offline policy is bound to the authenticated token claims', () async {
    final wrongAuthority = MemberSyncSessionAuthority(
      principalId: authority.principalId,
      organizationId: authority.organizationId,
      organizationMembershipGeneration:
          authority.organizationMembershipGeneration,
      offlinePolicy: '4h',
      offlinePolicyVersion: authority.offlinePolicyVersion,
    );

    await expectLater(
      service.synchronize(
        vaultId: snapshot.accessContext.vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: wrongAuthority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      ),
      throwsFormatException,
    );
    expect(cache.states, isEmpty);
  });

  test('expired cached authority purges instead of revealing', () async {
    await service.synchronize(
      vaultId: snapshot.accessContext.vaultId,
      vaultKey: testVaultKey(),
      minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
      authority: authority,
      authoritativeMemberVaultKey: snapshot.memberVaultKey,
    );
    now = snapshot.accessContext.notAfter.add(const Duration(seconds: 1));

    await expectLater(
      service.readCurrent(
        vaultId: snapshot.accessContext.vaultId,
        entryId: snapshot.items.single.entryId,
        authority: authority,
      ),
      throwsFormatException,
    );
    expect(cache.states, isEmpty);
    expect(cache.active, isEmpty);
    expect(service.entries(snapshot.accessContext.vaultId), isEmpty);
  });

  test('logout invalidator clears the complete profile', () async {
    await service.synchronize(
      vaultId: snapshot.accessContext.vaultId,
      vaultKey: testVaultKey(),
      minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
      authority: authority,
      authoritativeMemberVaultKey: snapshot.memberVaultKey,
    );

    await service.clearCurrentEntryCache();

    expect(cache.states, isEmpty);
    expect(cache.active, isEmpty);
  });

  test('failed profile cleanup keeps every known Vault quarantined', () async {
    await service.synchronize(
      vaultId: snapshot.accessContext.vaultId,
      vaultKey: testVaultKey(),
      minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
      authority: authority,
      authoritativeMemberVaultKey: snapshot.memberVaultKey,
    );
    cache.failClearAll = true;

    await expectLater(service.purgeAll(), throwsStateError);

    expect(
      await service.readCurrent(
        vaultId: snapshot.accessContext.vaultId,
        entryId: snapshot.items.single.entryId,
        authority: authority,
      ),
      isNull,
    );
  });

  test(
    'pending profile purge blocks a new sync until deletion commits',
    () async {
      await service.synchronize(
        vaultId: snapshot.accessContext.vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      final gate = Completer<void>();
      cache.profileClearGate = gate;

      final purge = service.purgeAll();
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        service.synchronize(
          vaultId: snapshot.accessContext.vaultId,
          vaultKey: testVaultKey(),
          minimumMemberKeyGeneration:
              snapshot.accessContext.memberKeyGeneration,
          authority: authority,
          authoritativeMemberVaultKey: snapshot.memberVaultKey,
        ),
        throwsA(isA<MemberSyncProfileQuarantinedException>()),
      );

      gate.complete();
      await purge;
      cache.profileClearGate = null;
      await service.synchronize(
        vaultId: snapshot.accessContext.vaultId,
        vaultKey: testVaultKey(),
        minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
        authority: authority,
        authoritativeMemberVaultKey: snapshot.memberVaultKey,
      );
      expect(cache.states, isNotEmpty);
    },
  );

  test('purge invalidates an in-flight delta before it can commit', () async {
    await service.synchronize(
      vaultId: snapshot.accessContext.vaultId,
      vaultKey: testVaultKey(),
      minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
      authority: authority,
      authoritativeMemberVaultKey: snapshot.memberVaultKey,
    );
    final pending = Completer<MemberDeltaResult>();
    remote.deltaCompleter = pending;
    final synchronization = service.synchronize(
      vaultId: snapshot.accessContext.vaultId,
      vaultKey: testVaultKey(),
      minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
      authority: authority,
      authoritativeMemberVaultKey: snapshot.memberVaultKey,
    );
    await Future<void>.delayed(Duration.zero);
    expect(remote.deltaRequests, 2);

    await service.purgeVault(snapshot.accessContext.vaultId);
    pending.complete(remote.deltaResult);

    await expectLater(synchronization, throwsA(isA<Exception>()));
    expect(cache.states, isEmpty);
    expect(cache.active, isEmpty);
  });

  test('failed durable purge keeps local reads quarantined', () async {
    await service.synchronize(
      vaultId: snapshot.accessContext.vaultId,
      vaultKey: testVaultKey(),
      minimumMemberKeyGeneration: snapshot.accessContext.memberKeyGeneration,
      authority: authority,
      authoritativeMemberVaultKey: snapshot.memberVaultKey,
    );
    cache.failClearVault = true;

    await expectLater(
      service.purgeVault(snapshot.accessContext.vaultId),
      throwsStateError,
    );

    expect(
      await service.readCurrent(
        vaultId: snapshot.accessContext.vaultId,
        entryId: snapshot.items.single.entryId,
        authority: authority,
      ),
      isNull,
    );
  });
}
