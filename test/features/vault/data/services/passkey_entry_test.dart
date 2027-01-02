import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/grants/data/datasources/grants_remote_datasource.dart';
import 'package:mobile_palladin/features/grants/data/models/grant_model.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_v2_contracts.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_visibility_projector.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_sharing/entry_share_selection_service.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_plaintext_codec.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_share.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/domain/entities/passkey_payload.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';
import 'package:mobile_palladin/features/vault/domain/repositories/entry_repository.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/edit_entry_cubit.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../support/vector_helpers.dart';

const _org = '11111111-1111-4111-8111-111111111111';
const _vault = '22222222-2222-4222-8222-222222222222';
const _entry = '33333333-3333-4333-8333-333333333333';
const _pin = 'custom:0b5c7a8e-3f1d-4c2a-9e6b-1d2c3b4a5f60';
const _future = 'custom:0b5c7a8e-3f1d-4c2a-9e6b-1d2c3b4a5f61';

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Keys extends Mock implements VaultRotationCryptoService {}

class _VaultCrypto extends Mock implements VaultCryptoService {}

class _Envelopes extends Mock implements VaultEnvelopeCryptography {}

class _Grants extends Mock implements GrantsRemoteDatasource {}

class _Repository extends Mock implements EntryRepository {}

/// What another client stores: a real key from the core plus everything this
/// app never shows.
Map<String, Object?> _secret({
  int algorithm = -7,
  bool imported = true,
  bool discoverable = true,
}) {
  final created =
      jsonDecode(
            core.passkeyCreate(
              inputJson: jsonEncode({
                'rpId': 'login.example.com',
                'rpName': 'Example',
                'userHandle': 'dXNlci1oYW5kbGU',
                'username': 'alice@example.com',
                'userDisplayName': 'Alice',
                'algorithms': [algorithm],
                'createdAt': '2026-12-16T10:20:30.123Z',
              }),
            ),
          )
          as Map<String, dynamic>;
  final content = <String, Object?>{
    ...created['content'] as Map<String, dynamic>,
    if (imported) ...{
      'notes': 'Old note',
      'fido2Extensions': {
        'hmacCredentials': {'alg': 'HS256', 'credWithUV': 'c3ludGhldGlj'},
        'futureExtension': [
          1,
          true,
          null,
          {'nested': 'ż'},
        ],
      },
      'customFields': [
        {'id': _pin, 'label': 'PIN', 'type': 'concealed', 'value': '0000'},
        {
          'id': _future,
          'label': 'Newer',
          'type': 'date',
          'value': {'year': 2026},
        },
      ],
    },
  };
  final agent = discoverable ? 'discovery' : 'never';
  return {
    'schema': MemberSecret.schema,
    'entryType': 'passkey',
    'memberLabel': 'Example',
    'agentLabel': discoverable ? 'Example for agents' : null,
    'description': 'Old description',
    'icon': null,
    'color': '#10B981',
    'discoverable': discoverable,
    'content': content,
    'agentFieldAccess': {
      'memberLabel': 'never',
      'agentLabel': agent,
      'description': agent,
      'icon': 'never',
      'color': 'never',
      'entryType': agent,
      'passkey.credentialId': 'onGrantRuntime',
      'passkey.rpId': agent,
      'passkey.rpName': 'never',
      'passkey.userHandle': 'onGrantRuntime',
      'passkey.username': agent,
      'passkey.userDisplayName': 'onGrantRuntime',
      'passkey.algorithm': 'onGrantRuntime',
      'passkey.privateKey': 'onGrantRuntime',
      'passkey.createdAt': 'never',
      'notes': imported ? 'onGrantRuntime' : 'never',
      if (imported) ...{
        'passkey.fido2Extensions': 'never',
        _pin: 'onGrantRuntime',
        _future: 'never',
      },
    },
  };
}

void main() {
  const crypto = EntryV2CryptoService();
  late _Entries entries;
  late CanonicalEntryDetailService service;
  late Map<String, dynamic> head;

  Map<String, dynamic> wire(Object? value) =>
      jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

  Future<Map<String, dynamic>> stored() => crypto.openMemberSecret(
    entryKey: head['entryKey'] as Map<String, dynamic>,
    memberSecret: head['memberSecret'] as Map<String, dynamic>,
    vaultKey: testVaultKey(),
    organizationId: _org,
    vaultId: _vault,
    entryId: _entry,
  );

  Future<void> store(Map<String, Object?> secret) async {
    final content = secret['content']! as Map<String, Object?>;
    final bundle = await crypto.seal(
      organizationId: _org,
      vaultId: _vault,
      entryId: _entry,
      revision: 7,
      entryKeyRevision: 1,
      entryKeyVersion: 2,
      vaultKeyVersion: 4,
      vdkVersion: 6,
      memberKeyGeneration: 3,
      operation: 2,
      secret: MemberSecret(
        entryType: VaultEntryType.passkey,
        memberLabel: secret['memberLabel']! as String,
        agentLabel: secret['agentLabel'] as String?,
        description: secret['description'] as String?,
        icon: null,
        color: secret['color'] as String?,
        discoverable: secret['discoverable']! as bool,
        content: PasskeySecretContent(
          values: Map.of(content)..remove('customFields'),
          customFields: [
            for (final field in content['customFields']! as List)
              VaultCustomField(
                id: VaultCustomField.bareId(field['id'] as String),
                label: field['label'] as String,
                kind: field['type'] as String,
                value: field['value'],
              ),
          ],
        ),
        agentFieldAccess: {
          for (final MapEntry(:key, :value)
              in (secret['agentFieldAccess']! as Map<String, Object>).entries)
            key: AgentFieldAccess.parse(value),
        },
      ),
      vaultKey: testVaultKey(),
      vaultDiscoveryKey: testVaultDiscoveryKey(),
    );
    head = {
      'organizationId': _org,
      'vaultId': _vault,
      'id': _entry,
      'state': 'active',
      'currentRevision': '7',
      'memberIndexRevision': '7',
      'agentDiscoveryRevisionHighWatermark': '7',
      'currentKeyVersion': 2,
      'memberKeyGeneration': 3,
      'updatedAt': '2026-12-16T10:20:30Z',
      'entryKey': wire(bundle.entryKey),
      'memberIndex': wire(bundle.memberIndex),
      'memberSecret': wire(bundle.memberSecret),
    };
    // The seed is exactly the other client's document, not a re-projection.
    expect(
      await stored(),
      VaultPlaintextCodec.parse(
        VaultPlaintextKind.memberSecret,
        VaultPlaintextCodec.encode(VaultPlaintextKind.memberSecret, secret),
      ),
    );
  }

  /// The stored head after the backend accepts [body].
  void commit(Map<String, dynamic> body, {String state = 'active'}) {
    final next = wire(body);
    head = {
      ...head,
      'state': state,
      'currentRevision': '${int.parse(head['currentRevision'] as String) + 1}',
      'memberIndexRevision':
          (next['memberIndex']['descriptor']
                  as Map<String, dynamic>)['resourceRevision']
              as String,
      'memberIndex': next['memberIndex'],
      'memberSecret': next['memberSecret'],
      if (next['newEntryKey'] != null) ...{
        'entryKey': next['newEntryKey'],
        'currentKeyVersion':
            (next['newEntryKey']['descriptor']
                as Map<String, dynamic>)['keyVersion'],
      },
    };
  }

  Future<Map<String, dynamic>> storedIndex() async {
    final dek = await crypto.openEntryDek(
      entryKey: head['entryKey'] as Map<String, dynamic>,
      vaultKey: testVaultKey(),
      organizationId: _org,
      vaultId: _vault,
      entryId: _entry,
    );
    return crypto.openMemberIndex(
      envelope: head['memberIndex'] as Map<String, dynamic>,
      vaultKey: dek,
    );
  }

  EntryEntity expected() => EntryEntity(
    id: _entry,
    vaultId: _vault,
    label: 'Example',
    type: EntryType.passkey,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    currentRevision: head['currentRevision'] as String,
    currentKeyVersion: head['currentKeyVersion'] as int,
  );

  core.SecretKeyHandle memberKey() =>
      testSessionMemberKey(organizationId: _org);

  Response<T> ok<T>() =>
      Response<T>(requestOptions: RequestOptions(path: '/'), statusCode: 200);

  setUpAll(() {
    registerFallbackValue(testVaultKey());
    registerFallbackValue(() => true);
  });

  setUp(() {
    entries = _Entries();
    final vaults = _Vaults();
    final keys = _Keys();
    final vaultCrypto = _VaultCrypto();
    final grants = _Grants();
    service = CanonicalEntryDetailService(
      entries: entries,
      vaults: vaults,
      keys: keys,
      vaultCrypto: vaultCrypto,
      envelopes: _Envelopes(),
      grants: grants,
      entryV2: crypto,
      autoFillMutationNotifier: AutoFillMutationNotifier(),
    );
    when(
      () => entries.getCanonicalEntry(_vault, _entry),
    ).thenAnswer((_) async => wire(head));
    when(
      () => grants.listGrants(
        any(),
        status: any(named: 'status'),
        cursor: any(named: 'cursor'),
        pageSize: any(named: 'pageSize'),
      ),
    ).thenAnswer((_) async => const GrantPage(grants: []));
    when(() => vaults.getEncryptedVault(_vault)).thenAnswer(
      (_) async => {
        'organizationId': _org,
        'memberKeyGeneration': 3,
        'currentKeyEpoch': {'vaultKeyVersion': 4, 'vdkVersion': 6},
        // Sealed for real: restore opens it with the current-format opener.
        'discoveryKey': VaultCryptoService.sealUnderVaultKey(
          organizationId: _org,
          vaultId: _vault,
          purpose: EnvelopePurpose.vaultDiscoveryKeyByVk,
          resourceRevision: 1,
          keyVersion: 6,
          memberKeyGeneration: 3,
          vaultKeyVersion: 4,
          vaultKey: testVaultKey(),
          key: testVaultDiscoveryKey(),
        ),
        'memberVaultKey': {
          'wrappedVaultKey': {
            'descriptor': {
              'scope': {'organizationId': _org, 'vaultId': _vault},
              'wrappedKeyVersion': 4,
              'memberKeyGeneration': 3,
            },
          },
        },
      },
    );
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
    ).thenAnswer((_) async => testVaultKey());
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
        vaultKey: testVaultKey(),
        vaultDiscoveryKey: testVaultDiscoveryKey(),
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
        memberKeyGeneration: 3,
        wrapper: const MemberVaultKeyWrapperMetadata(
          wrapperSuiteId: 'x25519',
          wrappedKeyVersion: 4,
          memberKeyGeneration: 3,
          recipientKeyVersion: 1,
          recipientFingerprint: 'fingerprint',
        ),
      ),
    );
    when(() => entries.updateCanonicalEntry(any(), any(), any())).thenAnswer((
      call,
    ) async {
      commit(call.positionalArguments[2] as Map<String, dynamic>);
      return ok();
    });
    when(() => entries.restoreCanonicalEntry(any(), any(), any())).thenAnswer((
      call,
    ) async {
      commit(call.positionalArguments[2] as Map<String, dynamic>);
      return ok();
    });
    when(
      () => entries.deleteEntry(
        any(),
        any(),
        any(),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    ).thenAnswer((call) async {
      commit(
        call.positionalArguments[2] as Map<String, dynamic>,
        state: 'deleted',
      );
      return ok();
    });
  });

  for (final (name, secret) in [
    ('ES256 imported with extensions', _secret),
    ('ML-DSA-65', () => _secret(algorithm: -49, imported: false)),
    ('hidden from Agents', () => _secret(discoverable: false)),
  ]) {
    test('an edit changes only its four fields: $name', () async {
      final before = secret();
      await store(before);
      final original = await stored();
      final cubit = EditEntryCubit(
        repository: _Repository(),
        canonicalService: service,
      );
      addTearDown(cubit.close);
      await cubit.revealForEdit(entry: expected(), privateKey: memberKey());
      final ready = cubit.state as EditEntryReady;
      expect(ready.entry.type, EntryType.passkey);

      await cubit.updateEntry(
        vaultId: _vault,
        entryId: _entry,
        label: 'Work account',
        description: 'New description',
        icon: 'cloud',
        type: ready.entry.type,
        payload: PasskeyPayload.withNotes(ready.payload, ' New note '),
        privateKey: memberKey(),
        createdAt: ready.entry.createdAt,
        agentVisibilityPolicy: cubit.agentVisibilityPolicy(EntryType.passkey),
        agentLabel: cubit.agentLabel,
      );

      expect(cubit.state, isA<EditEntrySuccess>());
      expect(
        (cubit.state as EditEntrySuccess).entry.username,
        'alice@example.com',
      );
      final after = await stored();
      expect(after, {
        ...original,
        'memberLabel': 'Work account',
        'description': 'New description',
        'icon': {'kind': 'glyph', 'value': 'cloud'},
        'content': {
          ...original['content'] as Map<String, dynamic>,
          'notes': 'New note',
        },
      });
      final body =
          verify(
                () => entries.updateCanonicalEntry(any(), any(), captureAny()),
              ).captured.single
              as Map<String, dynamic>;
      expect(body['deliveryPolicy'], 'injectOnly');
      expect(body['grantEnvelopes'], isEmpty);
      expect(body['scriptGrantPackages'], isEmpty);
      final index = await storedIndex();
      expect(index['entryType'], 'passkey');
      expect(index['urlDomain'], 'login.example.com');
      expect(index['username'], 'alice@example.com');
      expect(
        jsonEncode(index),
        isNot(contains((original['content'] as Map)['privateKey'] as String)),
      );
    });
  }

  test('clearing the notes keeps the field the contract requires', () async {
    await store(_secret());
    final snapshot = await service.reveal(
      expected: expected(),
      memberPrivateKey: memberKey(),
    );
    expect(PasskeyPayload.withNotes(snapshot.payload, '  ')['notes'], isNull);
    await service.update(
      snapshot: snapshot,
      expected: expected(),
      label: 'Example',
      description: '',
      icon: '',
      type: EntryType.passkey,
      content: PasskeyPayload.withNotes(snapshot.payload, ''),
      memberPrivateKey: memberKey(),
    );
    expect((await stored())['content']['notes'], isNull);
  });

  for (final discoverable in [true, false]) {
    test('deleting and restoring keeps the whole passkey '
        '(discoverable=$discoverable)', () async {
      await store(_secret(discoverable: discoverable));
      final original = await stored();

      await service.deleteEntry(
        expected: expected(),
        memberPrivateKey: memberKey(),
        isSessionCurrent: () => true,
      );
      expect(await stored(), original);

      await service.restoreRecoverable(
        vaultId: _vault,
        entry: MemberIndexEntry(
          entryId: _entry,
          entryType: EntryType.passkey.toWire(),
          memberLabel: 'Example',
          searchFields: const [],
          revision: head['currentRevision'] as String,
          currentKeyVersion: head['currentKeyVersion'] as int,
          state: MemberEntryState.deleted,
        ),
        memberPrivateKey: memberKey(),
      );
      expect(head['state'], 'active');
      expect(await stored(), original);
    });
  }

  test('restoring a version without extensions drops their policy', () async {
    await store(_secret());
    final snapshot = await service.reveal(
      expected: expected(),
      memberPrivateKey: memberKey(),
    );
    final older = Map<String, dynamic>.from(snapshot.payload)
      ..remove('fido2Extensions');
    await service.update(
      snapshot: snapshot,
      expected: expected(),
      label: 'Example',
      description: '',
      icon: '',
      type: EntryType.passkey,
      content: older,
      memberPrivateKey: memberKey(),
    );
    final without = await stored();
    expect(without['content'], isNot(contains('fido2Extensions')));
    expect(
      without['agentFieldAccess'],
      isNot(contains('passkey.fido2Extensions')),
    );

    final current = await service.reveal(
      expected: expected(),
      memberPrivateKey: memberKey(),
    );
    await service.update(
      snapshot: current,
      expected: expected(),
      label: 'Example',
      description: '',
      icon: '',
      type: EntryType.passkey,
      content: {
        ...current.payload,
        'fido2Extensions': {'prf': 'c3ludGhldGlj'},
      },
      memberPrivateKey: memberKey(),
    );
    expect(
      (await stored())['agentFieldAccess']['passkey.fido2Extensions'],
      'never',
    );
  });

  // Passkey Agent delivery needs GrantPayload v4 (crypto 0.24), which this
  // app does not produce; approval refuses the type before projection.
  test('no field can be granted through v3 or shared', () async {
    await store(_secret());
    final snapshot = await service.reveal(
      expected: expected(),
      memberPrivateKey: memberKey(),
    );
    final canonical = snapshot.canonicalSecret!;
    expect(
      () => AgentVisibilityProjector.grantPayloadV3(canonical, const [
        'passkey.privateKey',
      ]),
      throwsFormatException,
    );
    expect(
      () => const EntryShareSelectionService().project(snapshot),
      throwsA(isA<EntryShareException>()),
    );
  });

  test('the type is wired to InjectOnly and newer types stay unsupported', () {
    expect(EntryType.passkey.deliveryPolicyWire(), 'injectOnly');
    expect(EntryType.passkey.deliveryPolicyCode(), 2);
    expect(EntryType.passkey.index, VaultEntryType.passkey.index);
    expect(EntryType.unsupported.index, VaultEntryType.unsupported.index);
    expect(EntryTypeExtension.fromWire(5), EntryType.unsupported);
  });
}
