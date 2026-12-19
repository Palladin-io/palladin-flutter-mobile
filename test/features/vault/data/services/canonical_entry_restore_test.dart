import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_suite.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/grants/data/datasources/grants_remote_datasource.dart';
import 'package:mobile_palladin/features/grants/data/models/grant_model.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_v2_contracts.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_plaintext_codec.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../support/vector_helpers.dart';

const _org = '11111111-1111-4111-8111-111111111111';
const _vault = '22222222-2222-4222-8222-222222222222';
const _entry = '33333333-3333-4333-8333-333333333333';

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Keys extends Mock implements VaultRotationCryptoService {}

class _VaultCrypto extends Mock implements VaultCryptoService {}

class _Grants extends Mock implements GrantsRemoteDatasource {}

/// A Vault before (generation 3) or after (generation 4) a key rotation.
final class _Epoch {
  const _Epoch(this.generation, this.vaultKeyVersion, this.vdkVersion);
  final int generation;
  final int vaultKeyVersion;
  final int vdkVersion;
  core.SecretKeyHandle vaultKey() => testVaultKey(vaultKeyVersion);
  core.SecretKeyHandle discoveryKey() => testVaultDiscoveryKey(vdkVersion);
}

const _initial = _Epoch(3, 4, 6);
const _rotated = _Epoch(4, 5, 7);

MemberSecret _secret({required bool discoverable}) => MemberSecret(
  entryType: VaultEntryType.key,
  memberLabel: 'Deploy key',
  agentLabel: discoverable ? 'Deploy key for agents' : null,
  description: 'Used by CI',
  icon: const GlyphVaultIcon('cloud'),
  color: '#10B981',
  discoverable: discoverable,
  content: const KeySecretContent(
    value: 'synthetic value',
    url: 'https://ci.example.com',
    notes: 'Rotate monthly',
    customFields: [],
  ),
  agentFieldAccess: {
    'memberLabel': AgentFieldAccess.never,
    'agentLabel': discoverable
        ? AgentFieldAccess.discovery
        : AgentFieldAccess.never,
    'description': AgentFieldAccess.never,
    'icon': AgentFieldAccess.never,
    'color': AgentFieldAccess.never,
    'entryType': discoverable
        ? AgentFieldAccess.discovery
        : AgentFieldAccess.never,
    'key.value': AgentFieldAccess.onGrantValue,
    'key.url': AgentFieldAccess.onGrantValue,
    'notes': AgentFieldAccess.never,
  },
);

void main() {
  const crypto = EntryV2CryptoService();
  late _Entries entries;
  late _Vaults vaults;
  late _VaultCrypto vaultCrypto;
  late CanonicalEntryDetailService service;
  late Map<String, dynamic> head;
  late _Epoch vaultEpoch;

  Map<String, dynamic> wire(Object? value) =>
      jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

  Map<String, dynamic> vaultJson() => {
    'organizationId': _org,
    'memberKeyGeneration': vaultEpoch.generation,
    'currentKeyEpoch': {
      'vaultKeyVersion': vaultEpoch.vaultKeyVersion,
      'vdkVersion': vaultEpoch.vdkVersion,
    },
    // The current backend envelope, sealed and later opened for real.
    'discoveryKey': wire(
      VaultCryptoService.sealUnderVaultKey(
        organizationId: _org,
        vaultId: _vault,
        purpose: EnvelopePurpose.vaultDiscoveryKeyByVk,
        resourceRevision: 1,
        keyVersion: vaultEpoch.vdkVersion,
        memberKeyGeneration: vaultEpoch.generation,
        vaultKeyVersion: vaultEpoch.vaultKeyVersion,
        vaultKey: vaultEpoch.vaultKey(),
        key: vaultEpoch.discoveryKey(),
      ),
    ),
    'memberVaultKey': {
      'wrappedVaultKey': {
        'descriptor': {
          'scope': {'organizationId': _org, 'vaultId': _vault},
          'wrappedKeyVersion': vaultEpoch.vaultKeyVersion,
          'memberKeyGeneration': vaultEpoch.generation,
        },
      },
    },
  };

  /// Stores an Entry whose key was last wrapped in [keyEpoch].
  Future<MemberSecret> store({
    required String state,
    bool discoverable = true,
    _Epoch keyEpoch = _initial,
  }) async {
    final secret = _secret(discoverable: discoverable);
    final bundle = await crypto.seal(
      organizationId: _org,
      vaultId: _vault,
      entryId: _entry,
      revision: 7,
      entryKeyRevision: 2,
      entryKeyVersion: 2,
      vaultKeyVersion: keyEpoch.vaultKeyVersion,
      vdkVersion: keyEpoch.vdkVersion,
      memberKeyGeneration: keyEpoch.generation,
      operation: state == 'archived' ? 3 : 5,
      secret: secret,
      vaultKey: keyEpoch.vaultKey(),
      vaultDiscoveryKey: keyEpoch.discoveryKey(),
    );
    head = {
      'organizationId': _org,
      'vaultId': _vault,
      'id': _entry,
      'state': state == 'archived' ? 'Archived' : 'Deleted',
      'currentRevision': '7',
      'memberIndexRevision': '7',
      'agentDiscoveryRevisionHighWatermark': '7',
      'currentKeyVersion': 2,
      'memberKeyGeneration': keyEpoch.generation,
      'entryKey': wire(bundle.entryKey),
      'memberIndex': wire(bundle.memberIndex),
      'memberSecret': wire(bundle.memberSecret),
    };
    return secret;
  }

  MemberIndexEntry indexed(MemberEntryState state) => MemberIndexEntry(
    entryId: _entry,
    entryType: EntryType.key.toWire(),
    memberLabel: 'Deploy key',
    searchFields: const [],
    revision: '7',
    currentKeyVersion: 2,
    state: state,
    iconReference: 'builtin:cloud',
  );

  Future<Map<String, dynamic>> sent() async =>
      verify(
            () => entries.restoreCanonicalEntry(_vault, _entry, captureAny()),
          ).captured.single
          as Map<String, dynamic>;

  Future<Map<String, dynamic>> openSecret(Map<String, dynamic> body) =>
      crypto.openMemberSecret(
        entryKey: wire(body['newEntryKey'] ?? head['entryKey']),
        memberSecret: wire(body['memberSecret']),
        vaultKey: vaultEpoch.vaultKey(),
        organizationId: _org,
        vaultId: _vault,
        entryId: _entry,
      );

  setUpAll(() {
    registerFallbackValue(testVaultKey());
    registerFallbackValue(<String, dynamic>{});
  });

  setUp(() {
    vaultEpoch = _initial;
    entries = _Entries();
    vaults = _Vaults();
    vaultCrypto = _VaultCrypto();
    final keys = _Keys();
    final grants = _Grants();
    service = CanonicalEntryDetailService(
      entries: entries,
      vaults: vaults,
      keys: keys,
      vaultCrypto: vaultCrypto,
      envelopes: VaultProtocolEnvelopeService(),
      grants: grants,
      entryV2: crypto,
      autoFillMutationNotifier: AutoFillMutationNotifier(),
    );
    when(
      () => entries.getCanonicalEntry(_vault, _entry),
    ).thenAnswer((_) async => wire(head));
    when(
      () => vaults.getEncryptedVault(_vault),
    ).thenAnswer((_) async => vaultJson());
    // The Member Vault-key wrapper is covered by its own tests; this file
    // decrypts every Entry and Discovery envelope for real.
    when(
      () => keys.openMemberVaultKey(
        any(),
        any(),
        memberKeyVersion: any(named: 'memberKeyVersion'),
        expectedOrganizationId: any(named: 'expectedOrganizationId'),
        expectedVaultId: any(named: 'expectedVaultId'),
        expectedVaultKeyVersion: any(named: 'expectedVaultKeyVersion'),
        expectedMemberKeyGeneration: any(named: 'expectedMemberKeyGeneration'),
      ),
    ).thenAnswer((_) async => vaultEpoch.vaultKey());

    when(
      () => grants.listGrants(
        any(),
        status: any(named: 'status'),
        cursor: any(named: 'cursor'),
        pageSize: any(named: 'pageSize'),
      ),
    ).thenAnswer((_) async => const GrantPage(grants: []));
    when(() => entries.restoreCanonicalEntry(any(), any(), any())).thenAnswer(
      (_) async => Response<Map<String, dynamic>>(
        requestOptions: RequestOptions(path: '/restore'),
        statusCode: 200,
      ),
    );
  });

  for (final state in [MemberEntryState.archived, MemberEntryState.deleted]) {
    for (final discoverable in [true, false]) {
      for (final rotated in [false, true]) {
        test('restores a ${state.name} Entry with all its data '
            '(discoverable=$discoverable, after rotation=$rotated)', () async {
          if (rotated) vaultEpoch = _rotated;
          final secret = await store(
            state: state.name,
            discoverable: discoverable,
            keyEpoch: vaultEpoch,
          );

          await service.restoreRecoverable(
            vaultId: _vault,
            entry: indexed(state),
            memberPrivateKey: testSessionMemberKey(organizationId: _org),
          );

          final body = await sent();
          expect(body['baseRevision'], '7');
          expect(body, isNot(contains('newEntryKey')));
          expect(await openSecret(body), wire(secret.toJson()));
          final discovery = body['agentDiscovery'];
          if (!discoverable) {
            expect(discovery, isNull);
            return;
          }
          final opened = await const XChaChaVaultEnvelopeSuite().open(
            descriptor: entryEnvelopeDescriptorFromJson(
              wire(discovery)['descriptor'] as Map<String, dynamic>,
              EnvelopePurpose.agentDiscovery,
            ),
            rootKey: vaultEpoch.discoveryKey(),
            payload: EncodedSuitePayload.fromBase64Url(
              wire(discovery)['encodedSuitePayload'] as String,
            ),
          );
          expect(
            VaultPlaintextCodec.parse(
              VaultPlaintextKind.agentDiscovery,
              opened,
            )['agentLabel'],
            'Deploy key for agents',
          );
        });
      }
    }
  }

  test('a key from an older generation is rewrapped from revision 1', () async {
    final secret = await store(state: 'deleted');
    vaultEpoch = const _Epoch(4, 4, 6);

    await service.restoreRecoverable(
      vaultId: _vault,
      entry: indexed(MemberEntryState.deleted),
      memberPrivateKey: testSessionMemberKey(organizationId: _org),
    );

    final body = await sent();
    final descriptor = wire(body['newEntryKey'])['descriptor'] as Map;
    expect(descriptor['resourceRevision'], '1');
    expect(descriptor['keyVersion'], 3);
    expect(descriptor['memberKeyGeneration'], 4);
    expect(await openSecret(body), wire(secret.toJson()));
  });

  test('an edit after a generation change rewraps from revision 1', () async {
    final secret = await store(state: 'archived');
    head['state'] = 'active';
    vaultEpoch = const _Epoch(4, 4, 6);
    when(
      () => vaultCrypto.openVaultProjection(
        json: any(named: 'json'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
      ),
    ).thenAnswer(
      (_) async => OpenedVaultProjection(
        organizationId: _org,
        vaultId: _vault,
        vaultKey: vaultEpoch.vaultKey(),
        vaultDiscoveryKey: vaultEpoch.discoveryKey(),
        metadata: const MemberVaultMetadata(
          name: 'Vault',
          description: null,
          icon: null,
          color: null,
          grantMode: 'granular',
        ),
        epoch: const VaultKeyEpochModel(
          vaultKeyVersion: 4,
          vdkVersion: 6,
          agentMessageKeyVersion: 1,
          manifestSigningKeyVersion: 1,
        ),
        memberKeyGeneration: 4,
        wrapper: const MemberVaultKeyWrapperMetadata(
          wrapperSuiteId: 'x25519',
          wrappedKeyVersion: 4,
          memberKeyGeneration: 4,
          recipientKeyVersion: 1,
          recipientFingerprint: 'fingerprint',
        ),
      ),
    );
    when(() => entries.updateCanonicalEntry(any(), any(), any())).thenAnswer(
      (_) async => Response<Map<String, dynamic>>(
        requestOptions: RequestOptions(path: '/update'),
        statusCode: 200,
      ),
    );
    final expected = EntryEntity(
      id: _entry,
      vaultId: _vault,
      label: 'Deploy key',
      type: EntryType.key,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      currentRevision: '7',
      currentKeyVersion: 2,
    );
    final snapshot = await service.reveal(
      expected: expected,
      memberPrivateKey: testSessionMemberKey(organizationId: _org),
    );

    await service.update(
      snapshot: snapshot,
      expected: expected,
      label: 'Deploy key',
      description: 'Used by CI',
      icon: 'cloud',
      type: EntryType.key,
      content: snapshot.payload,
      memberPrivateKey: testSessionMemberKey(organizationId: _org),
    );

    final body =
        verify(
              () => entries.updateCanonicalEntry(_vault, _entry, captureAny()),
            ).captured.single
            as Map<String, dynamic>;
    final descriptor = wire(body['newEntryKey'])['descriptor'] as Map;
    expect(descriptor['resourceRevision'], '1');
    expect(descriptor['keyVersion'], 3);
    expect(
      await crypto.openMemberSecret(
        entryKey: wire(body['newEntryKey']),
        memberSecret: wire(body['memberSecret']),
        vaultKey: vaultEpoch.vaultKey(),
        organizationId: _org,
        vaultId: _vault,
        entryId: _entry,
      ),
      wire(secret.toJson()),
    );
  });

  test('a Discovery key that does not open fails as a typed error', () async {
    await store(state: 'archived');
    when(() => vaults.getEncryptedVault(_vault)).thenAnswer(
      (_) async =>
          vaultJson()..['discoveryKey'] = vaultJson()['memberVaultKey'],
    );
    await expectLater(
      service.restoreRecoverable(
        vaultId: _vault,
        entry: indexed(MemberEntryState.archived),
        memberPrivateKey: testSessionMemberKey(organizationId: _org),
      ),
      throwsA(
        isA<CanonicalEntryDetailException>().having(
          (error) => error.kind,
          'kind',
          CanonicalEntryDetailError.corrupt,
        ),
      ),
    );
    verifyNever(() => entries.restoreCanonicalEntry(any(), any(), any()));
  });
}
