import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_suite.dart';
import '../../../../support/xwing.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/grants/data/datasources/grants_remote_datasource.dart';
import 'package:mobile_palladin/features/grants/data/models/grant_model.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/entry_v2_contracts.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_v2_contracts.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_visibility_projector.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_aad.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/agent_visibility_policy.dart'
    as visibility;
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_plaintext_codec.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';
import 'package:mobile_palladin/features/vault/domain/entities/sign_in_method.dart';
import 'package:mobile_palladin/features/vault/domain/repositories/entry_repository.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/edit_entry_cubit.dart';
import 'package:mobile_palladin/features/vault/presentation/widgets/entry_form_utils.dart';
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import '../../../../support/vector_helpers.dart';
import '../../../../support/agent_key_wrapper.dart';

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Repository extends Mock implements EntryRepository {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Keys extends Mock implements VaultRotationCryptoService {}

class _VaultCrypto extends Mock implements VaultCryptoService {}

class _Grants extends Mock implements GrantsRemoteDatasource {}

class _EntryV2 extends Mock implements EntryV2CryptoService {}

bool _containsNull(Object? value) => switch (value) {
  null => true,
  Map() => value.values.any(_containsNull),
  List() => value.any(_containsNull),
  _ => false,
};

class _UnusedEnvelopes implements VaultEnvelopeCryptography {
  Never _unused() => throw StateError('legacy envelope path used');
  @override
  Future<Uint8List> decrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> envelope,
    required core.SecretKeyHandle key,
    required VaultEnvelopeExpectations expected,
  }) async => _unused();
  @override
  Future<Map<String, String>> encrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> context,
    required Uint8List plaintext,
    required core.SecretKeyHandle key,
  }) async => _unused();
  @override
  Future<core.SecretKeyHandle> randomKey(String kind) async => _unused();

  @override
  Future<core.SecretKeyHandle> decryptKey({
    required VaultAadProfile profile,
    required Map<String, Object?> envelope,
    required core.SecretKeyHandle key,
    required VaultEnvelopeExpectations expected,
    required String kind,
  }) async => _unused();
  @override
  Future<Map<String, String>> encryptKey({
    required VaultAadProfile profile,
    required Map<String, Object?> context,
    required core.SecretKeyHandle wrapped,
    required core.SecretKeyHandle key,
  }) async => _unused();
}

void main() {
  const orgId = '11111111-1111-4111-8111-111111111111';
  const vaultId = '22222222-2222-4222-8222-222222222222';
  const entryId = '33333333-3333-4333-8333-333333333333';
  late _Entries entries;
  late _Vaults vaults;
  late _Keys keys;
  late _VaultCrypto vaultCrypto;
  late _Grants grants;
  late _EntryV2 crypto;
  late CanonicalEntryDetailService service;
  late AutoFillMutationNotifier notifier;
  final bundle = const EntryEnvelopeBundleModel(
    entryKey: {
      'descriptor': {'resourceRevision': '4'},
    },
    memberIndex: {
      'descriptor': {'resourceRevision': '8'},
    },
    memberSecret: {
      'descriptor': {'resourceRevision': '8'},
    },
    agentDiscovery: {
      'descriptor': {'resourceRevision': '6'},
    },
  );
  Map<String, dynamic> descriptor(int purpose, String revision) => {
    'protocolVersion': 2,
    'cryptoSuiteId': 'palladin.vault.xchacha20poly1305.v1',
    'purpose': purpose,
    'scope': {'organizationId': orgId, 'vaultId': vaultId, 'entryId': entryId},
    'resourceRevision': revision,
    'keyVersion': 2,
    'memberKeyGeneration': 3,
    'binding': {'wrappingVaultKeyVersion': 4},
  };
  Map<String, dynamic> memberVaultKey(String wrappedVaultId) => {
    'wrappedVaultKey': {
      'descriptor': {
        'scope': {'organizationId': orgId, 'vaultId': wrappedVaultId},
        'wrappedKeyVersion': 4,
        'memberKeyGeneration': 3,
      },
    },
  };
  Map<String, dynamic> head({int state = 1}) => {
    'organizationId': orgId,
    'vaultId': vaultId,
    'id': entryId,
    'state': state,
    'currentRevision': '7',
    'memberIndexRevision': '3',
    'agentDiscoveryRevisionHighWatermark': '5',
    'currentKeyVersion': 2,
    'entryKey': {
      'descriptor': descriptor(5, '4'),
      'encodedSuitePayload': 'opaque',
    },
    'memberSecret': {
      'descriptor': descriptor(3, '7'),
      'encodedSuitePayload': 'opaque',
    },
  };
  final canonicalSecret = <String, dynamic>{
    'schema': MemberSecret.schema,
    'entryType': 'key',
    'memberLabel': 'Key',
    'agentLabel': 'Key',
    'description': null,
    'icon': null,
    'color': null,
    'discoverable': true,
    'content': {'value': 'secret', 'notes': null, 'customFields': []},
    'agentFieldAccess': {
      'memberLabel': 'never',
      'agentLabel': 'discovery',
      'description': 'never',
      'icon': 'never',
      'color': 'never',
      'entryType': 'discovery',
      'key.value': 'onGrantValue',
      'notes': 'onGrantValue',
    },
  };

  setUpAll(() {
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(WrapperSuite.xwingV1);
    registerFallbackValue(() => true);
    registerFallbackValue(
      MemberSecret(
        entryType: VaultEntryType.key,
        memberLabel: 'x',
        agentLabel: 'x',
        description: null,
        icon: null,
        color: null,
        discoverable: true,
        content: const KeySecretContent(
          value: '',
          notes: null,
          customFields: [],
        ),
        agentFieldAccess: const {
          'memberLabel': AgentFieldAccess.never,
          'agentLabel': AgentFieldAccess.discovery,
          'description': AgentFieldAccess.never,
          'icon': AgentFieldAccess.never,
          'color': AgentFieldAccess.never,
          'entryType': AgentFieldAccess.discovery,
          'key.value': AgentFieldAccess.onGrantValue,
          'notes': AgentFieldAccess.onGrantValue,
        },
      ),
    );
  });
  setUp(() {
    entries = _Entries();
    vaults = _Vaults();
    keys = _Keys();
    vaultCrypto = _VaultCrypto();
    grants = _Grants();
    crypto = _EntryV2();
    notifier = AutoFillMutationNotifier();
    service = CanonicalEntryDetailService(
      entries: entries,
      vaults: vaults,
      keys: keys,
      vaultCrypto: vaultCrypto,
      envelopes: _UnusedEnvelopes(),
      grants: grants,
      entryV2: crypto,
      autoFillMutationNotifier: notifier,
    );
    when(() => vaults.getEncryptedVault(vaultId)).thenAnswer(
      (_) async => {
        'organizationId': orgId,
        'memberKeyGeneration': 3,
        'currentKeyEpoch': {'vaultKeyVersion': 4, 'vdkVersion': 6},
        'memberVaultKey': memberVaultKey(vaultId),
        'discoveryKey': VaultCryptoService.sealUnderVaultKey(
          organizationId: orgId,
          vaultId: vaultId,
          purpose: EnvelopePurpose.vaultDiscoveryKeyByVk,
          resourceRevision: 1,
          keyVersion: 6,
          memberKeyGeneration: 3,
          vaultKeyVersion: 4,
          vaultKey: testVaultKey(),
          key: testVaultDiscoveryKey(),
        ),
      },
    );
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
        organizationId: orgId,
        vaultId: vaultId,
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
    when(
      () => keys.openMemberVaultKey(
        any(),
        any(),
        expectedOrganizationId: any(named: 'expectedOrganizationId'),
        expectedVaultId: any(named: 'expectedVaultId'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
      ),
    ).thenAnswer((_) async => testVaultKey());
    when(
      () => keys.openMemberVaultKey(
        any(),
        any(),
        expectedOrganizationId: any(named: 'expectedOrganizationId'),
        expectedVaultId: any(named: 'expectedVaultId'),
        expectedVaultKeyVersion: any(named: 'expectedVaultKeyVersion'),
        expectedMemberKeyGeneration: any(named: 'expectedMemberKeyGeneration'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
      ),
    ).thenAnswer((_) async => testVaultKey());
    when(
      () => grants.listGrants(
        vaultId,
        status: 'active',
        cursor: any(named: 'cursor'),
        pageSize: 100,
      ),
    ).thenAnswer((_) async => const GrantPage(grants: []));
    when(
      () => crypto.openEntryDek(
        entryKey: any(named: 'entryKey'),
        vaultKey: any(named: 'vaultKey'),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
        entryId: any(named: 'entryId'),
      ),
    ).thenAnswer((_) async => testEntryKey());
    when(
      () => crypto.openMemberSecret(
        entryKey: any(named: 'entryKey'),
        memberSecret: any(named: 'memberSecret'),
        vaultKey: any(named: 'vaultKey'),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
        entryId: any(named: 'entryId'),
      ),
    ).thenAnswer((_) async => jsonDecode(jsonEncode(canonicalSecret)));
    when(
      () => crypto.seal(
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
        entryId: any(named: 'entryId'),
        revision: any(named: 'revision'),
        entryKeyRevision: any(named: 'entryKeyRevision'),
        memberIndexRevision: any(named: 'memberIndexRevision'),
        agentDiscoveryRevision: any(named: 'agentDiscoveryRevision'),
        entryKeyVersion: any(named: 'entryKeyVersion'),
        vaultKeyVersion: any(named: 'vaultKeyVersion'),
        vdkVersion: any(named: 'vdkVersion'),
        memberKeyGeneration: any(named: 'memberKeyGeneration'),
        operation: any(named: 'operation'),
        secret: any(named: 'secret'),
        vaultKey: any(named: 'vaultKey'),
        vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
        existingEntryDek: any(named: 'existingEntryDek'),
      ),
    ).thenAnswer((_) async => bundle);
  });

  EntryEntity deletionTarget() => EntryEntity(
    id: entryId,
    vaultId: vaultId,
    label: 'Key',
    type: EntryType.key,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    currentRevision: '7',
    currentKeyVersion: 2,
  );

  test(
    'delete seals operation 5, retries identical ciphertext and rebuilds AutoFill',
    () async {
      when(
        () => entries.getCanonicalEntry(vaultId, entryId),
      ).thenAnswer((_) async => head());
      final actions = <AutoFillMutationAction>[];
      final subscription = notifier.changes.listen(actions.add);
      addTearDown(subscription.cancel);
      final requests = <Object?>[];
      when(
        () => entries.deleteEntry(
          vaultId,
          entryId,
          any(),
          isSessionCurrent: any(named: 'isSessionCurrent'),
        ),
      ).thenAnswer((call) async {
        expect(actions, [AutoFillMutationAction.invalidate]);
        requests.add(call.positionalArguments[2]);
        if (requests.length == 1) {
          throw DioException(
            requestOptions: RequestOptions(path: '/delete'),
            type: DioExceptionType.connectionError,
          );
        }
        return Response(
          requestOptions: RequestOptions(path: '/delete'),
          statusCode: 200,
        );
      });
      await service.deleteEntry(
        expected: deletionTarget(),
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: orgId,
        ),
        isSessionCurrent: () => true,
      );
      expect(requests, hasLength(2));
      expect(identical(requests.first, requests.last), isTrue);
      expect(requests.first, {
        'baseRevision': '7',
        'newEntryKey': bundle.entryKey,
        'memberSecret': bundle.memberSecret,
        'memberIndex': bundle.memberIndex,
      });
      final call = verify(
        () => crypto.seal(
          organizationId: orgId,
          vaultId: vaultId,
          entryId: entryId,
          revision: 8,
          entryKeyRevision: 1,
          memberIndexRevision: 8,
          entryKeyVersion: 3,
          vaultKeyVersion: 4,
          vdkVersion: 6,
          memberKeyGeneration: 3,
          operation: 5,
          secret: captureAny(named: 'secret'),
          vaultKey: captureAny(named: 'vaultKey'),
          vaultDiscoveryKey: captureAny(named: 'vaultDiscoveryKey'),
        ),
      ).captured;
      expect((call[0] as MemberSecret).memberLabel, 'Key');
      expect((call[1] as core.SecretKeyHandle).isDisposed, isTrue);
      expect((call[2] as core.SecretKeyHandle).isDisposed, isTrue);
      expect(actions, [
        AutoFillMutationAction.invalidate,
        AutoFillMutationAction.rebuild,
      ]);
    },
  );

  test('delete preserves a non-discoverable secret and its policy', () async {
    when(
      () => entries.getCanonicalEntry(vaultId, entryId),
    ).thenAnswer((_) async => head());
    final privateSecret = <String, dynamic>{
      ...canonicalSecret,
      'discoverable': false,
      'agentLabel': null,
      'agentFieldAccess': {
        ...canonicalSecret['agentFieldAccess'] as Map,
        'entryType': 'never',
        'agentLabel': 'never',
      },
    };
    when(
      () => crypto.openMemberSecret(
        entryKey: any(named: 'entryKey'),
        memberSecret: any(named: 'memberSecret'),
        vaultKey: any(named: 'vaultKey'),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
        entryId: any(named: 'entryId'),
      ),
    ).thenAnswer((_) async => privateSecret);
    when(
      () => entries.deleteEntry(
        vaultId,
        entryId,
        any(),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    ).thenAnswer(
      (_) async => Response(
        requestOptions: RequestOptions(path: '/delete'),
        statusCode: 200,
      ),
    );
    await service.deleteEntry(
      expected: deletionTarget(),
      memberPrivateKey: testSessionMemberKeyFrom(
        Uint8List(32),
        organizationId: orgId,
      ),
      isSessionCurrent: () => true,
    );
    final secret =
        verify(
              () => crypto.seal(
                organizationId: orgId,
                vaultId: vaultId,
                entryId: entryId,
                revision: 8,
                entryKeyRevision: 1,
                memberIndexRevision: 8,
                entryKeyVersion: 3,
                vaultKeyVersion: 4,
                vdkVersion: 6,
                memberKeyGeneration: 3,
                operation: 5,
                secret: captureAny(named: 'secret'),
                vaultKey: any(named: 'vaultKey'),
                vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
              ),
            ).captured.single
            as MemberSecret;
    expect(secret.discoverable, isFalse);
    expect(secret.agentLabel, isNull);
    expect(
      secret.agentFieldAccess.values,
      isNot(contains(AgentFieldAccess.discovery)),
    );
  });

  test(
    'delete aborts after session replacement during native cache invalidation',
    () async {
      var current = true;
      when(
        () => entries.getCanonicalEntry(vaultId, entryId),
      ).thenAnswer((_) async => head());
      final subscription = notifier.changes.listen((action) {
        if (action == AutoFillMutationAction.invalidate) current = false;
      });
      addTearDown(subscription.cancel);
      await expectLater(
        service.deleteEntry(
          expected: deletionTarget(),
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: orgId,
          ),
          isSessionCurrent: () => current,
        ),
        throwsA(isA<CanonicalEntryDetailException>()),
      );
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

  test('ambiguous delete failure leaves AutoFill invalidated', () async {
    when(
      () => entries.getCanonicalEntry(vaultId, entryId),
    ).thenAnswer((_) async => head());
    final actions = <AutoFillMutationAction>[];
    final subscription = notifier.changes.listen(actions.add);
    addTearDown(subscription.cancel);
    when(
      () => entries.deleteEntry(
        vaultId,
        entryId,
        any(),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    ).thenThrow(
      DioException(
        requestOptions: RequestOptions(path: '/delete'),
        type: DioExceptionType.connectionError,
      ),
    );
    await expectLater(
      service.deleteEntry(
        expected: deletionTarget(),
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: orgId,
        ),
        isSessionCurrent: () => true,
      ),
      throwsA(
        isA<CanonicalEntryDetailException>().having(
          (error) => error.kind,
          'kind',
          CanonicalEntryDetailError.network,
        ),
      ),
    );
    expect(actions, [AutoFillMutationAction.invalidate]);
  });

  test('delete preserves optimistic conflict as a typed error', () async {
    when(
      () => entries.getCanonicalEntry(vaultId, entryId),
    ).thenAnswer((_) async => head());
    when(
      () => entries.deleteEntry(
        vaultId,
        entryId,
        any(),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    ).thenAnswer(
      (_) async => Response(
        requestOptions: RequestOptions(path: '/delete'),
        statusCode: 409,
      ),
    );
    await expectLater(
      service.deleteEntry(
        expected: deletionTarget(),
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: orgId,
        ),
        isSessionCurrent: () => true,
      ),
      throwsA(
        isA<CanonicalEntryDetailException>().having(
          (error) => error.kind,
          'kind',
          CanonicalEntryDetailError.conflict,
        ),
      ),
    );
  });

  test('canonical custom fields survive the detail/edit adapter', () {
    const fieldId = '88888888-8888-4888-8888-888888888888';
    final source = <String, dynamic>{
      ...canonicalSecret,
      'content': {
        'value': 'synthetic-key',
        'customFields': [
          {
            'id': fieldId,
            'label': 'QA later field',
            'kind': 'concealed',
            'value': 'synthetic-later-field',
          },
        ],
      },
      'agentFieldAccess': {
        ...canonicalSecret['agentFieldAccess'] as Map,
        'custom:$fieldId': 'onGrantValue',
      },
    };
    final adapted = service.adaptCanonicalSecret(source);
    final payload = adapted['content'] as Map<String, dynamic>;
    expect(payload['fields'], [
      {
        'id': fieldId,
        'label': 'QA later field',
        'type': 'concealed',
        'value': 'synthetic-later-field',
        'agentVisible': false,
      },
    ]);
    expect(payload.containsKey('customFields'), isFalse);
    expect((source['content'] as Map)['customFields'], hasLength(1));
  });

  test(
    'web-shaped custom fields round-trip as canonical MemberSecret',
    () async {
      const textId = '44444444-4444-4444-8444-444444444444';
      const signInId = 'AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA';
      const signInValue = {
        'provider': 'google',
        'account': 'qa@example.test',
        'entry': null,
      };
      final source = <String, dynamic>{
        'schema': MemberSecret.schema,
        'entryType': 'credential',
        'memberLabel': 'Fixture',
        'agentLabel': 'Fixture',
        'description': null,
        'icon': null,
        'color': null,
        'discoverable': true,
        'content': {
          'username': 'fixture',
          'password': '',
          'url': 'https://example.test',
          'urlDomain': 'example.test',
          'totp': null,
          'notes': null,
          'customFields': [
            {
              'id': 'custom:$textId',
              'label': 'Team',
              'type': 'text',
              'value': 'qa',
            },
            {
              'id': 'custom:$signInId',
              'label': 'Sign-in method',
              'type': 'palladin.signin.v2',
              'value': signInValue,
            },
          ],
        },
        'agentFieldAccess': {
          'memberLabel': 'never',
          'agentLabel': 'discovery',
          'description': 'never',
          'icon': 'never',
          'color': 'never',
          'entryType': 'discovery',
          'credential.username': 'onGrantValue',
          'credential.password': 'onGrantValue',
          'credential.url': 'onGrantValue',
          'credential.urlDomain': 'discovery',
          'credential.totp': 'never',
          'notes': 'onGrantValue',
          'custom:$textId': 'onGrantValue',
          'custom:$signInId': 'never',
        },
      };
      final adapted = service.adaptCanonicalSecret(source);
      final payload = adapted['content'] as Map<String, dynamic>;
      expect(payload['fields'], [
        {
          'id': textId,
          'label': 'Team',
          'type': 'text',
          'value': 'qa',
          'agentVisible': false,
        },
        {
          'id': signInId,
          'label': 'Sign-in method',
          'type': 'palladin.signin.v2',
          'value': signInValue,
          'agentVisible': false,
        },
      ]);

      when(
        () => entries.updateCanonicalEntry(vaultId, entryId, any()),
      ).thenAnswer(
        (_) async => Response(
          requestOptions: RequestOptions(path: '/update'),
          statusCode: 200,
        ),
      );
      final edited = <String, dynamic>{
        ...payload,
        'fields': [
          {...(payload['fields'] as List).first as Map, 'value': 'qa-edited'},
          (payload['fields'] as List).last,
        ],
      };
      await service.update(
        snapshot: CanonicalEntrySnapshot(
          entry: head(),
          secret: adapted,
          payload: payload,
        ),
        expected: EntryEntity(
          id: entryId,
          vaultId: vaultId,
          label: 'Fixture',
          type: EntryType.credential,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
        label: 'Fixture',
        description: '',
        icon: '',
        type: EntryType.credential,
        content: edited,
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: orgId,
        ),
      );
      final captured =
          verify(
                () => crypto.seal(
                  organizationId: orgId,
                  vaultId: vaultId,
                  entryId: entryId,
                  revision: 8,
                  entryKeyRevision: 4,
                  memberIndexRevision: 4,
                  agentDiscoveryRevision: any(named: 'agentDiscoveryRevision'),
                  entryKeyVersion: 2,
                  vaultKeyVersion: 4,
                  vdkVersion: 6,
                  memberKeyGeneration: 3,
                  operation: 2,
                  secret: captureAny(named: 'secret'),
                  vaultKey: any(named: 'vaultKey'),
                  vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
                  existingEntryDek: any(named: 'existingEntryDek'),
                ),
              ).captured.single
              as MemberSecret;
      final written = jsonDecode(
        utf8.decode(canonicalVaultJson(captured.toJson())),
      );
      expect((written['content'] as Map)['customFields'], [
        {
          'id': 'custom:$textId',
          'label': 'Team',
          'type': 'text',
          'value': 'qa-edited',
        },
        {
          'id': 'custom:$signInId',
          'label': 'Sign-in method',
          'type': 'palladin.signin.v2',
          'value': signInValue,
        },
      ]);
      expect((written['agentFieldAccess'] as Map)['custom:$signInId'], 'never');
      expect(
        (written['agentFieldAccess'] as Map)['custom:$textId'],
        'onGrantValue',
      );
      expect((written['content'] as Map)['password'], '');
      // MemberIndex lists text fields regardless of Agent visibility.
      expect(
        MemberIndex.fromJson(
          VaultPlaintextCodec.memberIndex(captured),
        ).customIndex.map((field) => field.toJson()),
        [
          {'id': 'custom:$textId', 'label': 'Team', 'value': 'qa-edited'},
        ],
      );
      expect(VaultPlaintextCodec.agentDiscovery(captured)!['fields'], [
        {'id': 'credential.urlDomain', 'value': 'example.test'},
      ]);
    },
  );

  Map<String, dynamic> privateCredentialSecret() => <String, dynamic>{
    'schema': MemberSecret.schema,
    'entryType': 'credential',
    'memberLabel': 'Private service',
    'agentLabel': null,
    'description': null,
    'icon': null,
    'color': null,
    'discoverable': false,
    'content': {
      'username': 'me@example.test',
      'password': '',
      'url': 'https://example.test',
      'urlDomain': 'example.test',
      'totp': null,
      'notes': null,
      'customFields': <Object?>[],
    },
    'agentFieldAccess': {
      'memberLabel': 'never',
      'agentLabel': 'never',
      'description': 'never',
      'icon': 'never',
      'color': 'never',
      'entryType': 'never',
      'credential.username': 'onGrantValue',
      'credential.password': 'never',
      'credential.url': 'never',
      'credential.urlDomain': 'never',
      'credential.totp': 'never',
      'notes': 'never',
    },
  };

  test(
    'sign-in save on a private Credential keeps it non-discoverable',
    () async {
      final privateCredential = privateCredentialSecret();
      when(
        () => entries.getCanonicalEntry(vaultId, entryId),
      ).thenAnswer((_) async => head());
      when(
        () => crypto.openMemberSecret(
          entryKey: any(named: 'entryKey'),
          memberSecret: any(named: 'memberSecret'),
          vaultKey: any(named: 'vaultKey'),
          organizationId: any(named: 'organizationId'),
          vaultId: any(named: 'vaultId'),
          entryId: any(named: 'entryId'),
        ),
      ).thenAnswer((_) async => privateCredential);
      when(
        () => entries.updateCanonicalEntry(vaultId, entryId, any()),
      ).thenAnswer(
        (_) async => Response(
          requestOptions: RequestOptions(path: '/update'),
          statusCode: 200,
        ),
      );
      final cubit = EditEntryCubit(
        repository: _Repository(),
        canonicalService: service,
      );
      addTearDown(cubit.close);

      await cubit.saveSignInMethod(
        entry: EntryEntity(
          id: entryId,
          vaultId: vaultId,
          label: 'Private service',
          type: EntryType.credential,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
        privateKey: testSessionMemberKeyFrom(
          Uint8List.fromList(List.filled(32, 7)),
          organizationId: orgId,
        ),
        binding: const SignInMethodBinding(provider: SignInProvider.google),
        fieldLabel: 'Sign-in method',
      );

      expect(cubit.state, isA<EditEntrySuccess>());
      final sealed =
          verify(
                () => crypto.seal(
                  organizationId: any(named: 'organizationId'),
                  vaultId: any(named: 'vaultId'),
                  entryId: any(named: 'entryId'),
                  revision: any(named: 'revision'),
                  entryKeyRevision: any(named: 'entryKeyRevision'),
                  memberIndexRevision: any(named: 'memberIndexRevision'),
                  agentDiscoveryRevision: any(named: 'agentDiscoveryRevision'),
                  entryKeyVersion: any(named: 'entryKeyVersion'),
                  vaultKeyVersion: any(named: 'vaultKeyVersion'),
                  vdkVersion: any(named: 'vdkVersion'),
                  memberKeyGeneration: any(named: 'memberKeyGeneration'),
                  operation: any(named: 'operation'),
                  secret: captureAny(named: 'secret'),
                  vaultKey: any(named: 'vaultKey'),
                  vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
                  existingEntryDek: any(named: 'existingEntryDek'),
                ),
              ).captured.single
              as MemberSecret;
      expect(sealed.discoverable, isFalse);
      expect(sealed.agentLabel, isNull);
      final field = sealed.content.customFields.single;
      expect(field.kind, 'palladin.signin.v2');
      expect(sealed.agentFieldAccess[field.fieldId], AgentFieldAccess.never);
      expect(VaultPlaintextCodec.agentDiscovery(sealed), isNull);
    },
  );

  test('form edit of a private Credential keeps a null Agent label', () async {
    final privateCredential = privateCredentialSecret();
    when(
      () => entries.getCanonicalEntry(vaultId, entryId),
    ).thenAnswer((_) async => head());
    when(
      () => entries.updateCanonicalEntry(vaultId, entryId, any()),
    ).thenAnswer(
      (_) async => Response(
        requestOptions: RequestOptions(path: '/update'),
        statusCode: 200,
      ),
    );
    final adapted = service.adaptCanonicalSecret(privateCredential);
    final payload = adapted['content'] as Map<String, dynamic>;
    // Mirrors EditEntryCubit.updateEntry: the form passes the snapshot's
    // (null) Agent label and its unchanged policy.
    await service.update(
      snapshot: CanonicalEntrySnapshot(
        entry: head(),
        secret: adapted,
        payload: payload,
      ),
      expected: EntryEntity(
        id: entryId,
        vaultId: vaultId,
        label: 'Private service',
        type: EntryType.credential,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
      label: 'Private service',
      description: '',
      icon: '',
      type: EntryType.credential,
      // An Agent submission decides the AutoFill domain of a bare address.
      content: {...payload, 'url': 'example.com', 'urlDomain': null},
      useContentUrlDomain: true,
      memberPrivateKey: testSessionMemberKeyFrom(
        Uint8List(32),
        organizationId: orgId,
      ),
      agentLabel: adapted['agentLabel'] as String?,
    );
    final sealed =
        verify(
              () => crypto.seal(
                organizationId: any(named: 'organizationId'),
                vaultId: any(named: 'vaultId'),
                entryId: any(named: 'entryId'),
                revision: any(named: 'revision'),
                entryKeyRevision: any(named: 'entryKeyRevision'),
                memberIndexRevision: any(named: 'memberIndexRevision'),
                agentDiscoveryRevision: any(named: 'agentDiscoveryRevision'),
                entryKeyVersion: any(named: 'entryKeyVersion'),
                vaultKeyVersion: any(named: 'vaultKeyVersion'),
                vdkVersion: any(named: 'vdkVersion'),
                memberKeyGeneration: any(named: 'memberKeyGeneration'),
                operation: any(named: 'operation'),
                secret: captureAny(named: 'secret'),
                vaultKey: any(named: 'vaultKey'),
                vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
                existingEntryDek: any(named: 'existingEntryDek'),
              ),
            ).captured.single
            as MemberSecret;
    expect(sealed.discoverable, isFalse);
    expect(sealed.agentLabel, isNull);
    final content = sealed.toJson()['content'] as Map;
    expect(content['url'], 'example.com');
    expect(content['urlDomain'], isNull);
  });

  test('legacy mobile custom field shape is rewritten canonically', () {
    const fieldId = '88888888-8888-4888-8888-888888888888';
    final adapted = service.adaptCanonicalSecret({
      ...canonicalSecret,
      'content': {
        'value': 'synthetic-key',
        'notes': null,
        'customFields': [
          {'id': fieldId, 'label': 'Legacy', 'kind': 'text', 'value': 'legacy'},
        ],
      },
      'agentFieldAccess': {
        ...canonicalSecret['agentFieldAccess'] as Map,
        'custom:$fieldId': 'discovery',
      },
    });
    final field = ((adapted['content'] as Map)['fields'] as List).single as Map;
    expect(field['id'], fieldId);
    expect(field['type'], 'text');
    // The form's Agent visibility comes from agentFieldAccess only.
    expect(field['agentVisible'], isTrue);
    final rewritten = VaultCustomField(
      id: field['id'] as String,
      label: field['label'] as String,
      kind: field['type'] as String,
      value: field['value'],
    );
    expect(rewritten.toJson(), {
      'id': 'custom:$fieldId',
      'label': 'Legacy',
      'type': 'text',
      'value': 'legacy',
    });
  });

  for (final representation in ['map', 'uri']) {
    for (final access in ['never', 'onGrantDerived', 'missing']) {
      test(
        'native TOTP $representation edit preserves $access and canonical identity',
        () async {
          const config = {
            'secret': 'JBSWY3DPEHPK3PXP',
            'algorithm': 'SHA1',
            'digits': 6,
            'period': 30,
          };
          final dynamic native = representation == 'map'
              ? config
              : 'otpauth://totp/?secret=JBSWY3DPEHPK3PXP';
          final parsed = CredentialPayload.fromJson({
            'username': 'fixture',
            'password': 'fixture',
            'totp': native,
          });
          final content = EntryFormUtils.buildPayload(
            type: EntryType.credential,
            username: parsed.username,
            password: parsed.password,
            credentialTotp: parsed.totp,
          );
          when(
            () => entries.updateCanonicalEntry(vaultId, entryId, any()),
          ).thenAnswer(
            (_) async => Response(
              requestOptions: RequestOptions(path: '/update'),
              statusCode: 200,
            ),
          );
          await service.update(
            snapshot: CanonicalEntrySnapshot(
              entry: head(),
              secret: {
                'entryType': EntryType.credential.toWire(),
                'agentVisibilityPolicy': {
                  'discoverable': true,
                  'fields': {
                    'agentLabel': 'discovery',
                    'urlDomain': 'discovery',
                    if (access != 'missing') 'totp': access,
                  },
                },
              },
              payload: content,
            ),
            expected: EntryEntity(
              id: entryId,
              vaultId: vaultId,
              label: 'Fixture',
              type: EntryType.credential,
              createdAt: DateTime.utc(2026),
              updatedAt: DateTime.utc(2026),
            ),
            label: 'Fixture',
            description: '',
            icon: '',
            type: EntryType.credential,
            content: content,
            memberPrivateKey: testSessionMemberKeyFrom(
              Uint8List(32),
              organizationId: orgId,
            ),
          );
          final captured =
              verify(
                    () => crypto.seal(
                      organizationId: orgId,
                      vaultId: vaultId,
                      entryId: entryId,
                      revision: 8,
                      entryKeyRevision: 4,
                      memberIndexRevision: 4,
                      agentDiscoveryRevision: 6,
                      entryKeyVersion: 2,
                      vaultKeyVersion: 4,
                      vdkVersion: 6,
                      memberKeyGeneration: 3,
                      operation: 2,
                      secret: captureAny(named: 'secret'),
                      vaultKey: any(named: 'vaultKey'),
                      vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
                      existingEntryDek: any(named: 'existingEntryDek'),
                    ),
                  ).captured.single
                  as MemberSecret;
          expect((captured.content as CredentialSecretContent).totp, {
            ...config,
            'issuer': null,
            'account': null,
          });
          expect(captured.content.customFields, isEmpty);
          expect(
            captured.agentFieldAccess['credential.totp']?.name,
            access == 'missing' ? 'never' : access,
          );
        },
      );
    }
  }

  for (final kind in ['concealed', 'totp']) {
    for (final mode in ['all', 'selected', 'never']) {
      test(
        'v2 $mode grant refresh emits V3 for a later $kind field',
        () async {
          const fieldId = '88888888-8888-4888-8888-888888888888';
          when(
            () => grants.listGrants(
              vaultId,
              status: 'active',
              cursor: any(named: 'cursor'),
              pageSize: 100,
            ),
          ).thenAnswer(
            (_) async => GrantPage(
              grants: [
                GrantModel(
                  id: '44444444-4444-4444-8444-444444444444',
                  vaultId: vaultId,
                  agentId: '55555555-5555-4555-8555-555555555555',
                  status: 'active',
                  type: GrantScope.granular,
                  createdAt: '2026-09-19T00:00:00Z',
                  agentPublicKey: base64.encode(List<int>.filled(32, 4)),
                  agentKeySuiteId: 'palladin-xwing-v1',
                  recipientAgentKeyVersion: 1,
                  methods: 'Inject',
                  entryScopes: [
                    GrantEntryScope(
                      entryId: entryId,
                      fieldIds: ['key.value'],
                      fieldSelectionMode: mode == 'never' ? 'all' : mode,
                      selectedFieldIds: mode == 'selected'
                          ? ['key.value']
                          : null,
                      grantEnvelopeRevision: '1',
                      grantKeyVersion: 1,
                    ),
                  ],
                ),
              ],
            ),
          );
          Map<String, Object?>? delivered;
          when(
            () => crypto.sealGrant(
              organizationId: any(named: 'organizationId'),
              vaultId: any(named: 'vaultId'),
              entryId: any(named: 'entryId'),
              grantId: any(named: 'grantId'),
              agentId: any(named: 'agentId'),
              entryRevision: any(named: 'entryRevision'),
              memberKeyGeneration: any(named: 'memberKeyGeneration'),
              agentPublicKey: any(named: 'agentPublicKey'),
              agentKeySuite: any(named: 'agentKeySuite'),
              recipientKeyVersion: any(named: 'recipientKeyVersion'),
              approvedMethods: any(named: 'approvedMethods'),
              deliveryPolicy: any(named: 'deliveryPolicy'),
              secret: any(named: 'secret'),
              approvedFieldIds: any(named: 'approvedFieldIds'),
              grantEnvelopeRevision: any(named: 'grantEnvelopeRevision'),
              grantKeyVersion: any(named: 'grantKeyVersion'),
              expiresAt: any(named: 'expiresAt'),
              remainingUses: any(named: 'remainingUses'),
            ),
          ).thenAnswer((invocation) {
            final fieldIds =
                invocation.namedArguments[#approvedFieldIds]! as List<String>;
            delivered = AgentVisibilityProjector.grantPayloadV3(
              invocation.namedArguments[#secret]! as Map<String, Object?>,
              fieldIds,
            );
            return {'fieldIds': fieldIds};
          });
          when(
            () => entries.updateCanonicalEntry(vaultId, entryId, any()),
          ).thenAnswer(
            (_) async => Response(
              requestOptions: RequestOptions(path: '/update'),
              statusCode: 200,
            ),
          );
          await service.update(
            snapshot: CanonicalEntrySnapshot(
              entry: head(),
              secret: {
                'agentLabel': 'Key',
                'agentVisibilityPolicy': {
                  'discoverable': true,
                  'fields': {
                    'agentLabel': 'discovery',
                    'value': 'onGrantValue',
                  },
                },
              },
              payload: {'value': 'synthetic-key'},
            ),
            expected: EntryEntity(
              id: entryId,
              vaultId: vaultId,
              label: 'Key',
              type: EntryType.key,
              createdAt: DateTime.utc(2026),
              updatedAt: DateTime.utc(2026),
            ),
            label: 'Key',
            description: '',
            icon: '',
            type: EntryType.key,
            agentVisibilityPolicy: visibility.AgentVisibilityPolicy(
              discoverable: true,
              fields: {
                'agentLabel': visibility.AgentFieldAccess.discovery,
                'value': visibility.AgentFieldAccess.onGrantValue,
                fieldId: mode == 'never'
                    ? visibility.AgentFieldAccess.never
                    : kind == 'totp'
                    ? visibility.AgentFieldAccess.onGrantDerived
                    : visibility.AgentFieldAccess.onGrantValue,
                '99999999-9999-4999-8999-999999999999':
                    visibility.AgentFieldAccess.never,
              },
            ),
            content: {
              'value': 'synthetic-key',
              'fields': [
                {
                  'id': fieldId,
                  'label': 'Later',
                  'type': kind,
                  'value': kind == 'totp'
                      ? {
                          'secret': 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
                          'algorithm': 'SHA1',
                          'digits': 6,
                          'period': 30,
                        }
                      : 'synthetic-new',
                  'agentVisible': false,
                },
              ],
            },
            memberPrivateKey: testSessionMemberKeyFrom(
              Uint8List(32),
              organizationId: orgId,
            ),
          );
          expect(
            (delivered!['fields'] as List).map((field) => (field as Map)['id']),
            // The policy-authorized empty notes field is grantable, as on web.
            switch (mode) {
              'all' => ['custom:$fieldId', 'key.notes', 'key.value'],
              'never' => ['key.notes', 'key.value'],
              _ => ['key.value'],
            },
          );
          expect(delivered!['schema'], 'palladin.grant-payload.v3');
          if (mode == 'all') {
            expect((delivered!['fields'] as List).first['label'], 'Later');
          }
          if (mode == 'all' && kind == 'totp') {
            final value = (delivered!['fields'] as List).first['value'] as Map;
            expect(value['source'], 'totp');
            expect(value.containsKey('code'), isFalse);
          }
          final saved =
              verify(
                    () => crypto.seal(
                      organizationId: any(named: 'organizationId'),
                      vaultId: any(named: 'vaultId'),
                      entryId: any(named: 'entryId'),
                      revision: any(named: 'revision'),
                      entryKeyRevision: any(named: 'entryKeyRevision'),
                      memberIndexRevision: any(named: 'memberIndexRevision'),
                      agentDiscoveryRevision: any(
                        named: 'agentDiscoveryRevision',
                      ),
                      entryKeyVersion: any(named: 'entryKeyVersion'),
                      vaultKeyVersion: any(named: 'vaultKeyVersion'),
                      vdkVersion: any(named: 'vdkVersion'),
                      memberKeyGeneration: any(named: 'memberKeyGeneration'),
                      operation: any(named: 'operation'),
                      secret: captureAny(named: 'secret'),
                      vaultKey: any(named: 'vaultKey'),
                      vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
                      existingEntryDek: any(named: 'existingEntryDek'),
                    ),
                  ).captured.single
                  as MemberSecret;
          expect(saved.content.customFields.single.id, fieldId);
        },
      );
    }
  }

  test(
    'canonical update preserves independent revisions and reuses EntryDEK',
    () async {
      when(
        () => entries.updateCanonicalEntry(vaultId, entryId, any()),
      ).thenAnswer(
        (_) async => Response(
          requestOptions: RequestOptions(path: '/update'),
          statusCode: 200,
        ),
      );
      final snapshot = CanonicalEntrySnapshot(
        entry: head(),
        secret: {
          'agentLabel': 'Key',
          'description': null,
          'agentVisibilityPolicy': {
            'discoverable': true,
            'fields': {'agentLabel': 'discovery', 'value': 'onGrantValue'},
          },
        },
        payload: {'type': 'KEY', 'value': 'secret'},
      );
      await service.update(
        snapshot: snapshot,
        expected: EntryEntity(
          id: entryId,
          vaultId: vaultId,
          label: 'Key',
          type: EntryType.key,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
        label: 'Key 2',
        description: '',
        icon: '',
        type: EntryType.key,
        content: {'type': 'KEY', 'value': 'secret-2'},
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: orgId,
        ),
      );
      verify(
        () => crypto.seal(
          organizationId: orgId,
          vaultId: vaultId,
          entryId: entryId,
          revision: 8,
          entryKeyRevision: 4,
          memberIndexRevision: 4,
          agentDiscoveryRevision: 6,
          entryKeyVersion: 2,
          vaultKeyVersion: 4,
          vdkVersion: 6,
          memberKeyGeneration: 3,
          operation: 2,
          secret: any(named: 'secret'),
          vaultKey: any(named: 'vaultKey'),
          vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
          existingEntryDek: any(named: 'existingEntryDek'),
        ),
      ).called(1);
    },
  );

  group('canonical update rejects wrappers from another scope', () {
    const otherVaultId = '22222222-2222-4222-8222-2222222b0000';
    const otherEntryId = '33333333-3333-4333-8333-3333333b0000';
    final expected = EntryEntity(
      id: entryId,
      vaultId: vaultId,
      label: 'Key',
      type: EntryType.key,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

    Map<String, dynamic> foreignEntryKeyHead({required bool localCache}) {
      final value = head();
      if (localCache) value.remove('agentDiscoveryRevisionHighWatermark');
      final entryKey = Map<String, dynamic>.from(value['entryKey'] as Map);
      entryKey['descriptor'] = {
        ...descriptor(5, '4'),
        'scope': {
          'organizationId': orgId,
          'vaultId': otherVaultId,
          'entryId': otherEntryId,
        },
      };
      value['entryKey'] = entryKey;
      return value;
    }

    Future<void> expectRejectedBeforeSeal(Map<String, dynamic> entry) async {
      await expectLater(
        service.update(
          snapshot: CanonicalEntrySnapshot(
            entry: entry,
            secret: {
              'agentVisibilityPolicy': {
                'discoverable': true,
                'fields': {'agentLabel': 'discovery'},
              },
            },
            payload: {'type': 'KEY', 'value': 'secret'},
          ),
          expected: expected,
          label: 'Key',
          description: '',
          icon: '',
          type: EntryType.key,
          content: {'type': 'KEY', 'value': 'edited'},
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: orgId,
          ),
        ),
        throwsA(
          isA<CanonicalEntryDetailException>().having(
            (error) => error.kind,
            'kind',
            CanonicalEntryDetailError.corrupt,
          ),
        ),
      );
      verifyNever(
        () => crypto.openEntryDek(
          entryKey: any(named: 'entryKey'),
          vaultKey: any(named: 'vaultKey'),
          organizationId: any(named: 'organizationId'),
          vaultId: any(named: 'vaultId'),
          entryId: any(named: 'entryId'),
        ),
      );
      verifyNever(
        () => crypto.seal(
          organizationId: any(named: 'organizationId'),
          vaultId: any(named: 'vaultId'),
          entryId: any(named: 'entryId'),
          revision: any(named: 'revision'),
          entryKeyRevision: any(named: 'entryKeyRevision'),
          memberIndexRevision: any(named: 'memberIndexRevision'),
          agentDiscoveryRevision: any(named: 'agentDiscoveryRevision'),
          entryKeyVersion: any(named: 'entryKeyVersion'),
          vaultKeyVersion: any(named: 'vaultKeyVersion'),
          vdkVersion: any(named: 'vdkVersion'),
          memberKeyGeneration: any(named: 'memberKeyGeneration'),
          operation: any(named: 'operation'),
          secret: any(named: 'secret'),
          vaultKey: any(named: 'vaultKey'),
          vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
          existingEntryDek: any(named: 'existingEntryDek'),
        ),
      );
      verifyNever(() => entries.updateCanonicalEntry(any(), any(), any()));
    }

    for (final localCache in [true, false]) {
      test(
        'Entry key scoped to another Vault (localCache=$localCache)',
        () async {
          when(
            () => entries.getCanonicalEntry(vaultId, entryId),
          ).thenAnswer((_) async => foreignEntryKeyHead(localCache: false));
          await expectRejectedBeforeSeal(
            foreignEntryKeyHead(localCache: localCache),
          );
        },
      );
    }

    test('Vault key wrapper for another Vault is never opened', () async {
      when(() => vaults.getEncryptedVault(vaultId)).thenAnswer(
        (_) async => {
          'organizationId': orgId,
          'memberKeyGeneration': 3,
          'currentKeyEpoch': {'vaultKeyVersion': 4, 'vdkVersion': 6},
          'memberVaultKey': memberVaultKey(otherVaultId),
          'discoveryKey': <String, dynamic>{},
        },
      );
      await expectRejectedBeforeSeal(head());
      verifyNever(
        () => vaultCrypto.openVaultProjection(
          json: any(named: 'json'),
          memberPrivateKey: any(named: 'memberPrivateKey'),
          memberKeyVersion: any(named: 'memberKeyVersion'),
          organizationId: any(named: 'organizationId'),
          vaultId: any(named: 'vaultId'),
        ),
      );
    });

    test('opened Vault key for another Vault is rejected and wiped', () async {
      final openedKey = testVaultKey(7);
      final openedDiscoveryKey = testVaultDiscoveryKey(9);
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
          organizationId: orgId,
          vaultId: otherVaultId,
          vaultKey: openedKey,
          vaultDiscoveryKey: openedDiscoveryKey,
          metadata: const MemberVaultMetadata(
            name: 'Other',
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
      await expectRejectedBeforeSeal(head());
      expect(openedKey.isDisposed, isTrue);
      expect(openedDiscoveryKey.isDisposed, isTrue);
    });
  });

  test(
    'Script conversion requests atomic revocation of its direct grant',
    () async {
      const grantId = '77777777-7777-4777-8777-777777777777';
      when(
        () => grants.listGrants(
          vaultId,
          status: 'active',
          cursor: any(named: 'cursor'),
          pageSize: 100,
        ),
      ).thenAnswer(
        (_) async => const GrantPage(
          grants: [
            GrantModel(
              id: grantId,
              vaultId: vaultId,
              agentId: '88888888-8888-4888-8888-888888888888',
              status: 'active',
              type: GrantScope.scriptExecution,
              createdAt: '2026-08-25T00:00:00Z',
              entryId: entryId,
              scriptScopes: [
                ScriptExecutionGrantScope(
                  entryId: entryId,
                  entryRevision: '7',
                  isScript: true,
                ),
              ],
            ),
          ],
        ),
      );
      when(
        () => entries.updateCanonicalEntry(vaultId, entryId, any()),
      ).thenAnswer(
        (_) async => Response(
          requestOptions: RequestOptions(path: '/update'),
          statusCode: 200,
        ),
      );
      final snapshot = CanonicalEntrySnapshot(
        entry: head(),
        secret: {
          'entryType': EntryType.script.toWire(),
          'agentLabel': 'Maintenance script',
          'description': null,
          'agentVisibilityPolicy': {
            'discoverable': true,
            'fields': {
              'agentLabel': 'discovery',
              'interpreter': 'discovery',
              'script': 'onGrantRuntime',
              'refs': 'onGrantRuntime',
              'notes': 'onGrantRuntime',
            },
          },
        },
        payload: {
          'type': 'SCRIPT',
          'script': 'echo ok',
          'interpreter': 'bash',
          'refs': const <Object?>[],
          'notes': null,
        },
      );

      await service.update(
        snapshot: snapshot,
        expected: EntryEntity(
          id: entryId,
          vaultId: vaultId,
          label: 'Maintenance script',
          type: EntryType.script,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
        label: 'Converted key',
        description: '',
        icon: '',
        type: EntryType.key,
        content: {'type': 'KEY', 'value': 'new-value', 'notes': null},
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: orgId,
        ),
      );

      final payload =
          verify(
                () => entries.updateCanonicalEntry(
                  vaultId,
                  entryId,
                  captureAny(),
                ),
              ).captured.single
              as Map<String, dynamic>;
      expect(payload['scriptGrantPackages'], isEmpty);
      expect(payload['revokedScriptGrantIds'], [grantId]);
    },
  );

  test(
    'credit card update reconciles custom runtime and derived policy fields',
    () async {
      const removedId = '44444444-4444-4444-8444-444444444444';
      const runtimeId = '55555555-5555-4555-8555-555555555555';
      const derivedId = '66666666-6666-4666-8666-666666666666';
      when(
        () => entries.updateCanonicalEntry(vaultId, entryId, any()),
      ).thenAnswer(
        (_) async => Response(
          requestOptions: RequestOptions(path: '/update'),
          statusCode: 200,
        ),
      );
      final snapshot = CanonicalEntrySnapshot(
        entry: head(),
        secret: {
          'agentLabel': 'Card',
          'description': null,
          'agentVisibilityPolicy': {
            'discoverable': true,
            'fields': {
              'agentLabel': 'discovery',
              'cardholderName': 'onGrantRuntime',
              'cardNumber': 'onGrantRuntime',
              'expiryMonth': 'onGrantRuntime',
              'expiryYear': 'onGrantRuntime',
              'billingAddress': 'onGrantRuntime',
              'notes': 'never',
              removedId: 'onGrantRuntime',
            },
          },
        },
        payload: {
          'type': 'CREDIT_CARD',
          'cardholderName': 'Old name',
          'cardNumber': '4111111111111111',
          'expiryMonth': '12',
          'expiryYear': '2030',
          'billingAddress': 'Old address',
          'notes': null,
          'fields': [
            {
              'id': removedId,
              'label': 'Removed',
              'type': 'concealed',
              'value': 'old',
            },
          ],
        },
      );

      await service.update(
        snapshot: snapshot,
        expected: EntryEntity(
          id: entryId,
          vaultId: vaultId,
          label: 'Card',
          type: EntryType.creditCard,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
        label: 'Card',
        description: '',
        icon: '',
        type: EntryType.creditCard,
        content: {
          'type': 'CREDIT_CARD',
          'cardholderName': 'New name',
          'cardNumber': '5555555555554444',
          'cvv': '0123',
          'expiryMonth': '01',
          'expiryYear': '2032',
          'billingAddress': 'New address',
          'notes': null,
          'fields': [
            {
              'id': runtimeId,
              'label': 'Account reference',
              'type': 'text',
              'value': 'primary',
            },
            {
              'id': derivedId,
              'label': 'Card TOTP',
              'type': 'totp',
              'value': {
                'secret': 'JBSWY3DPEHPK3PXP',
                'algorithm': 'SHA1',
                'digits': 6,
                'period': 30,
              },
            },
          ],
        },
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: orgId,
        ),
      );

      final captured =
          verify(
                () => crypto.seal(
                  organizationId: orgId,
                  vaultId: vaultId,
                  entryId: entryId,
                  revision: 8,
                  entryKeyRevision: 4,
                  memberIndexRevision: 4,
                  agentDiscoveryRevision: 6,
                  entryKeyVersion: 2,
                  vaultKeyVersion: 4,
                  vdkVersion: 6,
                  memberKeyGeneration: 3,
                  operation: 2,
                  secret: captureAny(named: 'secret'),
                  vaultKey: any(named: 'vaultKey'),
                  vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
                  existingEntryDek: any(named: 'existingEntryDek'),
                ),
              ).captured.single
              as MemberSecret;
      expect(captured.content.toJson()['cvv'], '0123');
      expect(
        captured.agentFieldAccess['creditCard.cvv'],
        AgentFieldAccess.never,
      );
      expect(
        captured.agentFieldAccess['custom:$runtimeId'],
        AgentFieldAccess.onGrantRuntime,
      );
      expect(
        captured.agentFieldAccess['custom:$derivedId'],
        AgentFieldAccess.onGrantDerived,
      );
      expect(captured.agentFieldAccess, isNot(contains(removedId)));
      expect(captured.agentFieldAccess, isNot(contains('custom:$removedId')));
    },
  );

  for (final type in [
    EntryType.credential,
    EntryType.key,
    EntryType.creditCard,
  ]) {
    for (final scenario in [
      'new',
      'new-never',
      'never',
      'derived',
      'missing',
      'missing-canonical',
    ]) {
      test(
        '${type.name} TOTP edit preserves identity and $scenario policy',
        () async {
          const id = '66666666-6666-4666-8666-666666666666';
          Map<String, dynamic> field(String secret) => {
            'id': id,
            'label': 'TOTP',
            'type': 'totp',
            'value': {
              'secret': secret,
              'algorithm': 'SHA1',
              'digits': 6,
              'period': 30,
            },
          };
          final base = <String, dynamic>{
            if (type == EntryType.credential) ...{
              'username': 'fixture',
              'password': 'fixture',
            },
            if (type == EntryType.key) 'value': 'fixture',
            if (type == EntryType.creditCard) ...{
              'cardholderName': 'Fixture',
              'cardNumber': '4111111111111111',
              'expiryMonth': '12',
              'expiryYear': '2030',
            },
          };
          when(
            () => entries.updateCanonicalEntry(vaultId, entryId, any()),
          ).thenAnswer(
            (_) async => Response(
              requestOptions: RequestOptions(path: '/update'),
              statusCode: 200,
            ),
          );
          Map<String, Object?>? refreshedPayload;
          if (scenario == 'derived' && type != EntryType.creditCard) {
            const grantId = '77777777-7777-4777-8777-777777777777';
            const agentId = '88888888-8888-4888-8888-888888888888';
            when(
              () => grants.listGrants(
                vaultId,
                status: 'active',
                cursor: any(named: 'cursor'),
                pageSize: 100,
              ),
            ).thenAnswer(
              (_) async => GrantPage(
                grants: [
                  GrantModel(
                    id: grantId,
                    vaultId: vaultId,
                    agentId: agentId,
                    status: 'active',
                    type: GrantScope.granular,
                    createdAt: '2026-07-01T00:00:00Z',
                    agentPublicKey: base64.encode(List<int>.filled(32, 4)),
                    agentKeySuiteId: 'palladin-xwing-v1',
                    recipientAgentKeyVersion: 3,
                    methods: 'Inject',
                    entryScopes: const [
                      GrantEntryScope(
                        entryId: entryId,
                        fieldIds: ['custom:$id'],
                        grantEnvelopeRevision: '4',
                        entryRevision: '7',
                        grantKeyVersion: 5,
                        memberKeyGeneration: 3,
                        recipientAgentKeyVersion: 3,
                        agentKeyFingerprint: 'fixture',
                      ),
                    ],
                  ),
                ],
              ),
            );
            when(
              () => crypto.sealGrant(
                organizationId: orgId,
                vaultId: vaultId,
                entryId: entryId,
                grantId: grantId,
                agentId: agentId,
                entryRevision: 8,
                memberKeyGeneration: 3,
                agentPublicKey: any(named: 'agentPublicKey'),
                agentKeySuite: any(named: 'agentKeySuite'),
                recipientKeyVersion: 3,
                approvedMethods: any(named: 'approvedMethods'),
                deliveryPolicy: 0,
                secret: any(named: 'secret'),
                approvedFieldIds: ['custom:$id'],
                grantEnvelopeRevision: 5,
                grantKeyVersion: 6,
                expiresAt: null,
                remainingUses: null,
              ),
            ).thenAnswer((invocation) {
              refreshedPayload = AgentVisibilityProjector.grantPayloadV3(
                invocation.namedArguments[#secret]! as Map<String, Object?>,
                ['custom:$id'],
              );
              return {
                'fixture': true,
                'fieldIds': ['custom:$id'],
              };
            });
          }
          final snapshot = CanonicalEntrySnapshot(
            entry: head(),
            secret: {
              'entryType': type.toWire(),
              'agentVisibilityPolicy': {
                'discoverable': true,
                'fields': {
                  'agentLabel': 'discovery',
                  if (type == EntryType.creditCard) ...{
                    'cardholderName': 'onGrantRuntime',
                    'cardNumber': 'onGrantRuntime',
                    'expiryMonth': 'onGrantRuntime',
                    'expiryYear': 'onGrantRuntime',
                  },
                  if (type == EntryType.credential) 'urlDomain': 'discovery',
                  if (scenario == 'never' || scenario == 'new-never')
                    id: 'never',
                  if (scenario == 'derived') id: 'onGrantDerived',
                },
              },
            },
            payload: {
              ...base,
              if (scenario == 'missing-canonical')
                'customFields': [
                  {
                    ...field('GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ'),
                    'kind': 'totp',
                  },
                ]
              else
                'fields': [
                  if (!scenario.startsWith('new'))
                    field('GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ'),
                ],
            },
          );
          await service.update(
            snapshot: snapshot,
            expected: EntryEntity(
              id: entryId,
              vaultId: vaultId,
              label: 'Fixture',
              type: type,
              createdAt: DateTime.utc(2026),
              updatedAt: DateTime.utc(2026),
            ),
            label: 'Fixture',
            description: '',
            icon: '',
            type: type,
            content: {
              ...base,
              'fields': [field('GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ')],
            },
            memberPrivateKey: testSessionMemberKeyFrom(
              Uint8List(32),
              organizationId: orgId,
            ),
          );
          final captured =
              verify(
                    () => crypto.seal(
                      organizationId: orgId,
                      vaultId: vaultId,
                      entryId: entryId,
                      revision: 8,
                      entryKeyRevision: 4,
                      memberIndexRevision: 4,
                      agentDiscoveryRevision: 6,
                      entryKeyVersion: 2,
                      vaultKeyVersion: 4,
                      vdkVersion: 6,
                      memberKeyGeneration: 3,
                      operation: 2,
                      secret: captureAny(named: 'secret'),
                      vaultKey: any(named: 'vaultKey'),
                      vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
                      existingEntryDek: any(named: 'existingEntryDek'),
                    ),
                  ).captured.single
                  as MemberSecret;
          expect(captured.content.customFields.single.id, id);
          if (scenario == 'derived' && type != EntryType.creditCard) {
            expect(refreshedPayload, isNotNull);
            final fields = refreshedPayload!['fields'] as List;
            expect(fields, hasLength(1));
            expect(fields.single, containsPair('id', 'custom:$id'));
            expect(fields.single, containsPair('mode', 'derived'));
            final value = (fields.single as Map)['value'] as Map;
            expect(refreshedPayload!['schema'], 'palladin.grant-payload.v3');
            expect(value['source'], 'totp');
            expect(value['secret'], 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ');
            expect(value, isNot(contains('code')));
          }

          expect(
            captured.agentFieldAccess['custom:$id'],
            scenario == 'new' || scenario == 'derived'
                ? AgentFieldAccess.onGrantDerived
                : AgentFieldAccess.never,
          );
        },
      );
    }
  }

  for (final (type, expected) in [
    (EntryType.credential, AgentFieldAccess.onGrantValue),
    (EntryType.key, AgentFieldAccess.onGrantValue),
    (EntryType.creditCard, AgentFieldAccess.onGrantRuntime),
  ]) {
    test(
      '${type.name} edit gives a newly added custom field the creation access '
      'and keeps an existing restriction',
      () async {
        const restrictedId = '99999999-9999-4999-8999-999999999999';
        const tokenId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
        const ct0Id = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
        Map<String, dynamic> field(String id, String label, String kind) => {
          'id': id,
          'label': label,
          'type': kind,
          'value': 'synthetic',
        };
        final base = <String, dynamic>{
          if (type == EntryType.credential) ...{
            'username': 'fixture',
            'password': 'fixture',
          },
          if (type == EntryType.key) 'value': 'fixture',
          if (type == EntryType.creditCard) ...{
            'cardholderName': 'Fixture',
            'cardNumber': '4111111111111111',
            'expiryMonth': '12',
            'expiryYear': '2030',
          },
        };
        when(
          () => entries.updateCanonicalEntry(vaultId, entryId, any()),
        ).thenAnswer(
          (_) async => Response(
            requestOptions: RequestOptions(path: '/update'),
            statusCode: 200,
          ),
        );
        final snapshot = CanonicalEntrySnapshot(
          entry: head(),
          secret: {
            'entryType': type.toWire(),
            'agentVisibilityPolicy': {
              'discoverable': true,
              'fields': {
                'agentLabel': 'discovery',
                if (type == EntryType.creditCard) ...{
                  'cardholderName': 'onGrantRuntime',
                  'cardNumber': 'onGrantRuntime',
                  'expiryMonth': 'onGrantRuntime',
                  'expiryYear': 'onGrantRuntime',
                },
                if (type == EntryType.credential) 'urlDomain': 'discovery',
                restrictedId: 'never',
              },
            },
          },
          payload: {
            ...base,
            'fields': [field(restrictedId, 'restricted', 'text')],
          },
        );

        await service.update(
          snapshot: snapshot,
          expected: EntryEntity(
            id: entryId,
            vaultId: vaultId,
            label: 'Fixture',
            type: type,
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          ),
          label: 'Fixture',
          description: '',
          icon: '',
          type: type,
          content: {
            ...base,
            'fields': [
              field(restrictedId, 'restricted', 'text'),
              field(tokenId, 'auth_token', 'concealed'),
              field(ct0Id, 'ct0', 'text'),
            ],
          },
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: orgId,
          ),
        );

        final captured =
            verify(
                  () => crypto.seal(
                    organizationId: orgId,
                    vaultId: vaultId,
                    entryId: entryId,
                    revision: 8,
                    entryKeyRevision: 4,
                    memberIndexRevision: 4,
                    agentDiscoveryRevision: 6,
                    entryKeyVersion: 2,
                    vaultKeyVersion: 4,
                    vdkVersion: 6,
                    memberKeyGeneration: 3,
                    operation: 2,
                    secret: captureAny(named: 'secret'),
                    vaultKey: any(named: 'vaultKey'),
                    vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
                    existingEntryDek: any(named: 'existingEntryDek'),
                  ),
                ).captured.single
                as MemberSecret;
        expect(captured.agentFieldAccess['custom:$tokenId'], expected);
        expect(captured.agentFieldAccess['custom:$ct0Id'], expected);
        expect(
          captured.agentFieldAccess['custom:$restrictedId'],
          AgentFieldAccess.never,
        );
      },
    );
  }

  test('canonical reveal rejects the retired strict card payload', () async {
    when(
      () => entries.getCanonicalEntry(vaultId, entryId),
    ).thenAnswer((_) async => head());
    when(
      () => crypto.openMemberSecret(
        entryKey: any(named: 'entryKey'),
        memberSecret: any(named: 'memberSecret'),
        vaultKey: any(named: 'vaultKey'),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
        entryId: any(named: 'entryId'),
      ),
    ).thenAnswer(
      (_) async => <String, dynamic>{
        'schema': MemberSecret.schema,
        'entryType': 'creditCard',
        'memberLabel': 'Legacy card',
        'agentLabel': 'Legacy card',
        'description': null,
        'icon': null,
        'color': null,
        'discoverable': true,
        'content': {
          'cardholderName': 'Ada Lovelace',
          'cardNumber': '4242424242424242',
          'expiryMonth': '12',
          'expiryYear': '2030',
          'securityCode': '123',
          'pin': '4321',
          'billingAddress': null,
          'notes': null,
          'customFields': const <Object?>[],
        },
        'agentFieldAccess': const <String, String>{},
      },
    );

    await expectLater(
      service.reveal(
        expected: EntryEntity(
          id: entryId,
          vaultId: vaultId,
          label: 'Legacy card',
          type: EntryType.creditCard,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: orgId,
        ),
      ),
      throwsA(
        isA<CanonicalEntryDetailException>().having(
          (error) => error.kind,
          'kind',
          CanonicalEntryDetailError.corrupt,
        ),
      ),
    );
  });

  test(
    'canonical reveal rejects a protocol-v2 scope not bound to the requested Entry',
    () async {
      final response = head();
      final entryKey = Map<String, dynamic>.from(response['entryKey'] as Map);
      final descriptor = Map<String, dynamic>.from(
        entryKey['descriptor'] as Map,
      );
      descriptor['scope'] = {
        ...Map<String, dynamic>.from(descriptor['scope'] as Map),
        'entryId': '44444444-4444-4444-8444-444444444444',
      };
      entryKey['descriptor'] = descriptor;
      response['entryKey'] = entryKey;
      when(
        () => entries.getCanonicalEntry(vaultId, entryId),
      ).thenAnswer((_) async => response);

      await expectLater(
        service.reveal(
          expected: EntryEntity(
            id: entryId,
            vaultId: vaultId,
            label: 'Key',
            type: EntryType.key,
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          ),
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: orgId,
          ),
        ),
        throwsA(
          isA<CanonicalEntryDetailException>().having(
            (error) => error.kind,
            'kind',
            CanonicalEntryDetailError.corrupt,
          ),
        ),
      );
      verifyNever(
        () => crypto.openMemberSecret(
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

  test(
    'canonical reveal rejects a protocol-v2 wrapper not bound to the current Vault key',
    () async {
      final response = head();
      final entryKey = Map<String, dynamic>.from(response['entryKey'] as Map);
      final descriptor = Map<String, dynamic>.from(
        entryKey['descriptor'] as Map,
      );
      descriptor['binding'] = {'wrappingVaultKeyVersion': 99};
      entryKey['descriptor'] = descriptor;
      response['entryKey'] = entryKey;
      when(
        () => entries.getCanonicalEntry(vaultId, entryId),
      ).thenAnswer((_) async => response);

      await expectLater(
        service.reveal(
          expected: EntryEntity(
            id: entryId,
            vaultId: vaultId,
            label: 'Key',
            type: EntryType.key,
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          ),
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: orgId,
          ),
        ),
        throwsA(
          isA<CanonicalEntryDetailException>().having(
            (error) => error.kind,
            'kind',
            CanonicalEntryDetailError.corrupt,
          ),
        ),
      );
      verifyNever(
        () => crypto.openMemberSecret(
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

  test(
    'canonical reveal rejects a fetched head older than the expected revision',
    () async {
      when(
        () => entries.getCanonicalEntry(vaultId, entryId),
      ).thenAnswer((_) async => head());
      await expectLater(
        service.reveal(
          expected: EntryEntity(
            id: entryId,
            vaultId: vaultId,
            label: 'Key',
            type: EntryType.key,
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
            currentRevision: '8',
            currentKeyVersion: 2,
          ),
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: orgId,
          ),
        ),
        throwsA(
          isA<CanonicalEntryDetailException>().having(
            (error) => error.kind,
            'kind',
            CanonicalEntryDetailError.conflict,
          ),
        ),
      );
      verifyNever(
        () => crypto.openMemberSecret(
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

  test(
    'canonical reveal rejects a fetched head with the wrong expected key version',
    () async {
      when(
        () => entries.getCanonicalEntry(vaultId, entryId),
      ).thenAnswer((_) async => head());
      await expectLater(
        service.reveal(
          expected: EntryEntity(
            id: entryId,
            vaultId: vaultId,
            label: 'Key',
            type: EntryType.key,
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
            currentRevision: '7',
            currentKeyVersion: 3,
          ),
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: orgId,
          ),
        ),
        throwsA(
          isA<CanonicalEntryDetailException>().having(
            (error) => error.kind,
            'kind',
            CanonicalEntryDetailError.conflict,
          ),
        ),
      );
      verifyNever(
        () => crypto.openMemberSecret(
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

  test(
    'canonical restore emits operation 4 and retries identical request',
    () async {
      when(
        () => entries.getCanonicalEntry(vaultId, entryId),
      ).thenAnswer((_) async => head(state: 2));
      final requests = <Object?>[];
      var attempt = 0;
      when(
        () => entries.restoreCanonicalEntry(vaultId, entryId, any()),
      ).thenAnswer((call) async {
        requests.add(call.positionalArguments[2]);
        if (attempt++ == 0) {
          throw DioException(
            requestOptions: RequestOptions(path: '/restore'),
            type: DioExceptionType.connectionError,
          );
        }
        return Response(
          requestOptions: RequestOptions(path: '/restore'),
          statusCode: 200,
        );
      });
      await service.restoreArchived(
        vaultId: vaultId,
        archived: const MemberIndexEntry(
          entryId: entryId,
          entryType: 0,
          memberLabel: 'Key',
          searchFields: [],
          revision: '7',
          currentKeyVersion: 2,
          state: MemberEntryState.archived,
        ),
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: orgId,
        ),
      );
      expect(requests, hasLength(2));
      expect(identical(requests[0], requests[1]), isTrue);
      verify(
        () => crypto.seal(
          organizationId: orgId,
          vaultId: vaultId,
          entryId: entryId,
          revision: 8,
          entryKeyRevision: 4,
          memberIndexRevision: 4,
          agentDiscoveryRevision: 6,
          entryKeyVersion: 2,
          vaultKeyVersion: 4,
          vdkVersion: 6,
          memberKeyGeneration: 3,
          operation: 4,
          secret: any(named: 'secret'),
          vaultKey: any(named: 'vaultKey'),
          vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
          existingEntryDek: any(named: 'existingEntryDek'),
        ),
      ).called(1);
    },
  );

  group('granular grant refresh on Entry edit', () {
    const grantId = '77777777-7777-4777-8777-777777777777';
    const agentId = '88888888-8888-4888-8888-888888888888';

    GrantModel activeGrant({
      required String agentPublicKey,
      required String? agentKeySuiteId,
    }) => GrantModel(
      id: grantId,
      vaultId: vaultId,
      agentId: agentId,
      status: 'active',
      type: GrantScope.granular,
      createdAt: '2026-11-01T00:00:00Z',
      agentPublicKey: agentPublicKey,
      agentKeySuiteId: agentKeySuiteId,
      recipientAgentKeyVersion: 2,
      methods: 'Get',
      queryLimit: 5,
      queryCount: 1,
      entryScopes: [
        GrantEntryScope(
          entryId: entryId,
          fieldIds: const ['key.value'],
          grantEnvelopeRevision: '1',
          grantKeyVersion: 1,
        ),
      ],
    );

    void stubGrants(GrantModel grant) => when(
      () => grants.listGrants(
        vaultId,
        status: 'active',
        cursor: any(named: 'cursor'),
        pageSize: 100,
      ),
    ).thenAnswer((_) async => GrantPage(grants: [grant]));

    void forwardSealGrant(EntryV2CryptoService real) =>
        when(
          () => crypto.sealGrant(
            organizationId: any(named: 'organizationId'),
            vaultId: any(named: 'vaultId'),
            entryId: any(named: 'entryId'),
            grantId: any(named: 'grantId'),
            agentId: any(named: 'agentId'),
            entryRevision: any(named: 'entryRevision'),
            memberKeyGeneration: any(named: 'memberKeyGeneration'),
            agentPublicKey: any(named: 'agentPublicKey'),
            agentKeySuite: any(named: 'agentKeySuite'),
            recipientKeyVersion: any(named: 'recipientKeyVersion'),
            approvedMethods: any(named: 'approvedMethods'),
            deliveryPolicy: any(named: 'deliveryPolicy'),
            secret: any(named: 'secret'),
            approvedFieldIds: any(named: 'approvedFieldIds'),
            grantEnvelopeRevision: any(named: 'grantEnvelopeRevision'),
            grantKeyVersion: any(named: 'grantKeyVersion'),
            expiresAt: any(named: 'expiresAt'),
            remainingUses: any(named: 'remainingUses'),
          ),
        ).thenAnswer(
          (invocation) =>
              Function.apply(
                    real.sealGrant,
                    const [],
                    invocation.namedArguments,
                  )
                  as Map<String, Object?>,
        );

    Future<void> editKey() => service.update(
      snapshot: CanonicalEntrySnapshot(
        entry: head(),
        secret: {
          'agentLabel': 'Key',
          'agentVisibilityPolicy': {
            'discoverable': true,
            'fields': {'agentLabel': 'discovery', 'value': 'onGrantValue'},
          },
        },
        payload: {'value': 'synthetic-old'},
      ),
      expected: EntryEntity(
        id: entryId,
        vaultId: vaultId,
        label: 'Key',
        type: EntryType.key,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
      label: 'Key',
      description: '',
      icon: '',
      type: EntryType.key,
      content: {'value': 'synthetic-new'},
      memberPrivateKey: testSessionMemberKeyFrom(
        Uint8List(32),
        organizationId: orgId,
      ),
    );

    test(
      'seals the GrantDEK to an X-Wing Agent in the canonical key-wrapper shape',
      () async {
        final xwing = const XWing();
        final agentSeed = xwing.generateSeed();
        final agentPublicKey = xwing.publicKeyFromSeed(agentSeed);
        addTearDown(() => agentSeed.fillRange(0, agentSeed.length, 0));
        stubGrants(
          activeGrant(
            agentPublicKey: base64.encode(agentPublicKey),
            agentKeySuiteId: 'palladin-xwing-v1',
          ),
        );
        forwardSealGrant(EntryV2CryptoService());
        Map<String, dynamic>? request;
        when(
          () => entries.updateCanonicalEntry(vaultId, entryId, any()),
        ).thenAnswer((invocation) async {
          request = invocation.positionalArguments[2] as Map<String, dynamic>;
          return Response(
            requestOptions: RequestOptions(path: '/update'),
            statusCode: 200,
          );
        });

        await editKey();

        final envelope = Map<String, dynamic>.from(
          (request!['grantEnvelopes'] as List).single as Map,
        );
        expect(envelope.keys.toSet(), {
          'descriptor',
          'encodedSuitePayload',
          'wrappedGrantDek',
          'fieldIds',
        });
        expect(envelope.values.any((value) => value == null), isFalse);
        expect(envelope['fieldIds'], ['key.value']);
        final descriptorJson = Map<String, dynamic>.from(
          envelope['descriptor'] as Map,
        );
        final binding = Map<String, dynamic>.from(
          descriptorJson['binding'] as Map,
        );
        expect(descriptorJson['resourceRevision'], '2');
        expect(descriptorJson['keyVersion'], 2);
        expect(descriptorJson['memberKeyGeneration'], 3);
        expect(binding['entryRevision'], '8');
        expect(binding['wrapperSuiteId'], 'palladin-xwing-v1');
        expect(binding['recipientKeyVersion'], 2);
        expect(binding['approvedMethods'], 1);
        expect(binding['deliveryPolicy'], 0);
        expect(binding['remainingUses'], 4);

        final wrapped = Map<String, dynamic>.from(
          envelope['wrappedGrantDek'] as Map,
        );
        final wrapperJson = Map<String, dynamic>.from(
          wrapped['descriptor'] as Map,
        );
        expect(
          _containsNull(wrapped),
          isFalse,
          reason: 'key-wrapper/v1 omits absent fields; null is malformed',
        );
        expect(wrapperJson['wrapperSuiteId'], 'palladin-xwing-v1');
        expect(wrapperJson['purpose'], WrapperPurpose.grantDek.id);
        expect((wrapperJson['scope'] as Map).keys.toSet(), {
          'organizationId',
          'vaultId',
          'entryId',
          'grantOrRequestId',
          'agentId',
        });

        final fingerprint = recipientFingerprint(
          WrapperSuite.xwingV1,
          RecipientKeyKind.agentEncryption.id,
          agentPublicKey,
        );
        final scope = EnvelopeScope(
          organizationId: EnvelopeId.parse(orgId),
          vaultId: EnvelopeId.parse(vaultId),
          entryId: EnvelopeId.parse(entryId),
          grantOrRequestId: EnvelopeId.parse(grantId),
          agentId: EnvelopeId.parse(agentId),
        );
        final descriptor = EnvelopeDescriptor(
          purpose: EnvelopePurpose.grant,
          scope: scope,
          resourceRevision: 2,
          keyVersion: 2,
          memberKeyGeneration: 3,
          purposeData: GrantPurposeData(
            entryRevision: 8,
            wrapperSuite: WrapperSuite.xwingV1,
            recipientKeyVersion: 2,
            recipientFingerprint: fingerprint,
            methods: 1,
            deliveryPolicy: 0,
            fieldSetCommitment: computeFieldSetCommitment(['key.value']),
            remainingUses: 4,
          ),
        );
        core.SecretKeyHandle? grantDek;
        Uint8List? plaintext;
        try {
          grantDek = agentOpenWrappedKey(
            wrapped: base64Url.decode(
              base64Url.normalize(wrapped['encodedSealedKeyPackage'] as String),
            ),
            context: WrapperContext(
              suiteId: WrapperSuite.xwingV1,
              purpose: WrapperPurpose.grantDek,
              scope: scope,
              resourceRevision: 2,
              wrappedKeyVersion: 2,
              memberKeyGeneration: 3,
              recipientKeyVersion: 2,
              recipientFingerprint: fingerprint,
              parentDescriptorHash: WrapperContext.hashParent(descriptor),
            ),
            agentSeed: agentSeed,
          );
          plaintext = await XChaChaVaultEnvelopeSuite().open(
            descriptor: descriptor,
            rootKey: grantDek,
            payload: EncodedSuitePayload.fromBase64Url(
              envelope['encodedSuitePayload'] as String,
            ),
          );
          final payload = jsonDecode(utf8.decode(plaintext)) as Map;
          expect(payload['schema'], 'palladin.grant-payload.v3');
          expect(
            (payload['fields'] as List).single,
            containsPair('value', 'synthetic-new'),
          );
        } finally {
          grantDek?.dispose();
          plaintext?.fillRange(0, plaintext.length, 0);
        }
      },
    );

    for (final suiteId in [null, 'palladin-x25519-sealed-box-v1']) {
      test(
        'fails closed for an Agent publishing only a legacy key ($suiteId)',
        () async {
          stubGrants(
            activeGrant(
              agentPublicKey: base64.encode(vectors.boxKeypair().publicKey),
              agentKeySuiteId: suiteId,
            ),
          );
          forwardSealGrant(EntryV2CryptoService());

          await expectLater(
            editKey(),
            throwsA(isA<KeyMigrationPendingException>()),
          );
          verifyNever(
            () => entries.updateCanonicalEntry(vaultId, entryId, any()),
          );
        },
      );
    }
  });
}
