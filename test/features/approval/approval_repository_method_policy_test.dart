import 'dart:convert';
import 'dart:typed_data';

import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/approval/data/models/pending_grant_model.dart';
import 'package:mobile_palladin/features/approval/domain/entities/encrypted_reason.dart';
import 'package:mobile_palladin/features/vault/data/models/agent_discovery_provisioning.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart'
    show WrapperSuite;
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_visibility_projector.dart';
import 'package:mocktail/mocktail.dart';

import 'package:mobile_palladin/features/approval/data/datasources/approval_remote_datasource.dart';
import 'package:mobile_palladin/features/approval/data/repositories/approval_repository_impl.dart';
import 'package:mobile_palladin/features/approval/domain/exceptions/approval_exceptions.dart';
import 'package:mobile_palladin/features/approval/domain/repositories/approval_repository.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant_method.dart';
import 'package:mobile_palladin/features/vault/data/datasources/agent_discovery_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_signing_key_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_signing_key.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_signing_key_migration_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';

import '../../support/vector_helpers.dart';
import '../../support/xwing.dart';

class _TypedIndex extends Fake implements MemberIndexReader {
  _TypedIndex(this.entryId, this.type);
  final String entryId;
  final int type;

  @override
  List<MemberIndexEntry> entries(String vaultId) => [
    MemberIndexEntry(
      entryId: entryId,
      entryType: type,
      memberLabel: 'VPN',
      searchFields: const [],
      revision: '1',
      state: MemberEntryState.active,
    ),
  ];
}

class _Approval extends Mock implements ApprovalRemoteDatasource {}

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Crypto extends Mock implements EntryV2CryptoService {}

class _VaultKeys extends Mock implements VaultRotationCryptoService {}

class _CanonicalEntries extends Mock implements CanonicalEntryDetailService {}

class _Discovery extends Mock implements AgentDiscoveryRemote {}

class _Migration extends Mock implements VaultSigningKeyMigrationService {}

/// Returns the loaded Vault unchanged: its signing key is already hybrid.
_Migration _hybridVaults() {
  final migration = _Migration();
  when(
    () => migration.requireHybridSigningKey(
      organizationId: any(named: 'organizationId'),
      vaultId: any(named: 'vaultId'),
      memberPrivateKey: any(named: 'memberPrivateKey'),
      vault: any(named: 'vault'),
    ),
  ).thenAnswer(
    (invocation) async =>
        invocation.namedArguments[#vault] as Map<String, dynamic>,
  );
  return migration;
}

class _Entry extends Fake implements EntryEntity {}

void main() {
  const vaultId = '22222222-2222-4222-8222-222222222222';
  const entryId = '33333333-3333-4333-8333-333333333333';
  const agentId = '55555555-5555-4555-8555-555555555555';

  late SignatureSuiteService suites;

  setUpAll(() async {
    suites = SignatureSuiteService();
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(WrapperSuite.xwingV1);
    registerFallbackValue(<String, Object?>{});
    registerFallbackValue(_Entry());
    registerFallbackValue(<String, dynamic>{});
    registerFallbackValue(VaultSigner.generate(suites: suites, keyVersion: 1));
  });

  group('Hermes and Playwright approval', () {
    const grantId = '77777777-7777-4777-8777-777777777777';
    final agentPublicKey = const XWing().publicKeyFromSeed(
      Uint8List.fromList(List<int>.filled(32, 9)),
    );
    const fields = {
      'agentLabel': 'discovery',
      'username': 'onGrantValue',
      'password': 'onGrantValue',
      'url': 'onGrantValue',
      'notes': 'onGrantValue',
    };

    Future<({Map<String, Object?> envelope, String methods})> approve({
      required Map<String, dynamic> content,
      required List<GrantMethod> methods,
    }) async {
      final approval = _Approval();
      final entries = _Entries();
      final vaults = _Vaults();
      final canonical = _CanonicalEntries();
      final discovery = _Discovery();
      final secret = _canonicalSecret(EntryType.credential, content, fields);
      when(
        () => canonical.reveal(
          expected: any(named: 'expected'),
          memberPrivateKey: any(named: 'memberPrivateKey'),
        ),
      ).thenAnswer(
        (_) async => CanonicalEntrySnapshot(
          entry: {
            'organizationId': '11111111-1111-4111-8111-111111111111',
            'currentRevision': '7',
            'memberKeyGeneration': 3,
          },
          secret: {'entryType': EntryType.credential.toWire()},
          payload: Map<String, dynamic>.from(content),
          canonicalSecret: secret,
        ),
      );
      final pending = PendingGrantModel(
        grantId: grantId,
        vaultId: vaultId,
        agentId: agentId,
        entryId: entryId,
        agentPublicKey: base64.encode(agentPublicKey),
        createdAt: '2026-12-19T00:00:00Z',
        methods: 'Inject',
        encryptedReason: const EncryptedReason(
          descriptor: {
            'protocolVersion': 2,
            'cryptoSuiteId': 'palladin-vault-xchacha-v1',
            'purpose': 'encryptedReason',
            'resourceRevision': '1',
            'scope': {
              'vaultId': vaultId,
              'entryId': entryId,
              'agentId': agentId,
              'grantOrRequestId': grantId,
            },
            'binding': {
              'wrapperSuiteId': 'palladin-xwing-v1',
              'requestedMethods': 4,
            },
          },
          encodedSuitePayload: 'synthetic',
          wrappedReasonDek: {},
          agentSignature: 'synthetic',
        ),
      );
      when(
        () => approval.getGrant(vaultId, grantId),
      ).thenAnswer((_) async => pending);
      when(
        () => vaults.getEncryptedVault(vaultId),
      ).thenAnswer((_) async => {'memberKeyGeneration': 3});
      when(() => discovery.list(vaultId)).thenAnswer(
        (_) async => [
          AgentDiscoveryProvisioning(
            agentId: agentId,
            recipientKeyVersion: 3,
            status: 'current',
            keySuiteId: 'palladin-xwing-v1',
            publicKey: pending.agentPublicKey,
            ed25519PublicKey: pending.agentPublicKey,
          ),
        ],
      );
      when(
        () => entries.getCanonicalEntry(vaultId, entryId),
      ).thenAnswer((_) async => {'currentRevision': '7'});
      when(
        () => approval.approveGrant(
          vaultId: vaultId,
          grantId: grantId,
          grantEntry: any(named: 'grantEntry'),
          methods: any(named: 'methods'),
          expiresAt: any(named: 'expiresAt'),
          queryLimit: any(named: 'queryLimit'),
        ),
      ).thenAnswer((_) async {});
      final repository = ApprovalRepositoryImpl(
        approvalDatasource: approval,
        entryDatasource: entries,
        vaultDatasource: vaults,
        cryptoService: const EntryV2CryptoService(),
        vaultKeys: _VaultKeys(),
        canonicalEntries: canonical,
        discovery: discovery,
        signingKeyMigration: _hybridVaults(),
      );
      await repository.approveGrant(
        grant: pending.toEntity(),
        privateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: '11111111-1111-4111-8111-111111111111',
        ),
        limit: const GrantLifetime(),
        methods: methods,
        fieldIds: AgentVisibilityProjector.grantableFieldIds(secret),
        reviewedEntryRevision: '7',
      );
      final submitted = verify(
        () => approval.approveGrant(
          vaultId: vaultId,
          grantId: grantId,
          grantEntry: captureAny(named: 'grantEntry'),
          methods: captureAny(named: 'methods'),
          expiresAt: any(named: 'expiresAt'),
          queryLimit: any(named: 'queryLimit'),
        ),
      ).captured;
      return (
        envelope: Map<String, Object?>.from(submitted[0] as Map),
        methods: submitted[1] as String,
      );
    }

    test('the approver may widen an Inject request with Hermes (mask 21) '
        'into a GrantPayload v5 grant that keeps every field', () async {
      final result = await approve(
        content: const {
          'password': 'secret',
          'url': 'https://example.test/login',
          'notes': 'private',
        },
        methods: const [
          GrantMethod.get,
          GrantMethod.inject,
          GrantMethod.hermes,
        ],
      );
      expect(result.methods, 'Get, Inject, Hermes');
      final binding =
          (result.envelope['descriptor']! as Map)['binding']! as Map;
      expect(binding['approvedMethods'], 21);
      expect(result.envelope['fieldIds'], contains('credential.notes'));
      expect(result.envelope['fieldIds'], contains('credential.url'));
    });

    test('Hermes and Playwright alone (mask 48) seal for a credential with a '
        'URL', () async {
      final result = await approve(
        content: const {'password': 'secret', 'url': 'https://example.test'},
        methods: const [GrantMethod.hermes, GrantMethod.playwright],
      );
      expect(result.methods, 'Hermes, Playwright');
      final binding =
          (result.envelope['descriptor']! as Map)['binding']! as Map;
      expect(binding['approvedMethods'], 48);
    });

    test('Get with Hermes (mask 17) without an Entry URL fails closed', () {
      expect(
        approve(
          content: const {'password': 'secret'},
          methods: const [GrantMethod.get, GrantMethod.hermes],
        ),
        throwsA(
          isA<ApprovalException>().having(
            (error) => error.kind,
            'kind',
            ApprovalErrorKind.cryptoFailure,
          ),
        ),
      );
    });

    test('a widened grant without browser channels seals v3', () async {
      final result = await approve(
        content: const {
          'password': 'secret',
          'url': 'https://example.test',
          'notes': 'private',
        },
        methods: const [GrantMethod.get, GrantMethod.inject],
      );
      final binding =
          (result.envelope['descriptor']! as Map)['binding']! as Map;
      expect(binding['approvedMethods'], 5);
      expect(result.envelope['fieldIds'], contains('credential.notes'));
    });
  });

  for (final (type, kind) in [
    (-1, ApprovalErrorKind.unsupportedEntryType),
    (4, ApprovalErrorKind.passkeyEntry),
    (7, ApprovalErrorKind.bankAccountEntry),
  ]) {
    test('an Entry of type $type cannot be granted to an Agent', () async {
      final canonical = _CanonicalEntries();
      final approval = _Approval();
      final repository = ApprovalRepositoryImpl(
        approvalDatasource: approval,
        entryDatasource: _Entries(),
        vaultDatasource: _Vaults(),
        cryptoService: _Crypto(),
        vaultKeys: _VaultKeys(),
        canonicalEntries: canonical,
        discovery: _Discovery(),
        signingKeyMigration: _hybridVaults(),
        memberIndex: _TypedIndex(entryId, type),
      );
      await expectLater(
        repository.createGranularGrant(
          vaultId: vaultId,
          entryId: entryId,
          agentId: agentId,
          agentPublicKey: base64.encode(List<int>.filled(32, 4)),
          agentKeySuiteId: 'palladin-xwing-v1',
          recipientKeyVersion: 3,
          agentAccessEpoch: 1,
          privateKey: testMemberPrivateKey(),
          limit: const GrantLifetime(),
          methods: const [GrantMethod.get],
        ),
        throwsA(
          isA<ApprovalException>().having((error) => error.kind, 'kind', kind),
        ),
      );
      verifyZeroInteractions(canonical);
      verifyZeroInteractions(approval);
    });
  }

  test('a pre-canonical Entry cannot be granted to an Agent', () async {
    final canonical = _CanonicalEntries();
    final crypto = _Crypto();
    when(
      () => canonical.reveal(
        expected: any(named: 'expected'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    ).thenAnswer(
      (_) async => CanonicalEntrySnapshot(
        entry: {
          'organizationId': '11111111-1111-4111-8111-111111111111',
          'currentRevision': '7',
          'memberKeyGeneration': 3,
        },
        secret: {
          'entryType': EntryType.key.toWire(),
          'memberLabel': 'Entry',
          'agentVisibilityPolicy': {
            'discoverable': true,
            'fields': {'agentLabel': 'discovery', 'value': 'onGrantValue'},
          },
        },
        payload: {'value': 'secret'},
      ),
    );
    final repository = ApprovalRepositoryImpl(
      approvalDatasource: _Approval(),
      entryDatasource: _Entries(),
      vaultDatasource: _Vaults(),
      cryptoService: crypto,
      vaultKeys: _VaultKeys(),
      canonicalEntries: canonical,
      discovery: _Discovery(),
      signingKeyMigration: _hybridVaults(),
    );
    await expectLater(
      repository.createGranularGrant(
        vaultId: vaultId,
        entryId: entryId,
        agentId: agentId,
        agentPublicKey: base64.encode(List<int>.filled(32, 4)),
        agentKeySuiteId: 'palladin-xwing-v1',
        recipientKeyVersion: 3,
        agentAccessEpoch: 1,
        privateKey: testSessionMemberKeyFrom(
          Uint8List.fromList(List<int>.filled(32, 7)),
          organizationId: '11111111-1111-4111-8111-111111111111',
        ),
        limit: const GrantLifetime(),
        methods: const [GrantMethod.get],
      ),
      throwsA(
        isA<ApprovalException>().having(
          (error) => error.kind,
          'kind',
          ApprovalErrorKind.legacyEntryFormat,
        ),
      ),
    );
  });

  for (final fixture
      in <
        ({
          EntryType type,
          Map<String, dynamic> content,
          Map<String, dynamic> fields,
        })
      >[
        (
          type: EntryType.key,
          content: const {'value': 'secret'},
          fields: const {'agentLabel': 'discovery', 'value': 'onGrantValue'},
        ),
        (
          type: EntryType.credential,
          content: const {
            'password': 'secret',
            'totp': {
              'secret': 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
              'algorithm': 'SHA1',
              'digits': 6,
              'period': 30,
            },
          },
          fields: const {
            'agentLabel': 'discovery',
            'password': 'onGrantValue',
            'totp': 'onGrantDerived',
          },
        ),
        (
          type: EntryType.creditCard,
          content: const {'cardNumber': '4242424242424242'},
          fields: const {
            'agentLabel': 'discovery',
            'cardNumber': 'onGrantRuntime',
          },
        ),
      ]) {
    test(
      '${fixture.type.name} preserves selected methods and its delivery policy',
      () async {
        final approval = _Approval();
        final entries = _Entries();
        final vaults = _Vaults();
        final crypto = _Crypto();
        final vaultKeys = _VaultKeys();
        final canonical = _CanonicalEntries();
        final discovery = _Discovery();
        int? approvedMethods;
        int? deliveryPolicy;
        Map<String, Object?>? deliveredPayload;

        when(
          () => canonical.reveal(
            expected: any(named: 'expected'),
            memberPrivateKey: any(named: 'memberPrivateKey'),
          ),
        ).thenAnswer(
          (_) async => CanonicalEntrySnapshot(
            entry: {
              'organizationId': '11111111-1111-4111-8111-111111111111',
              'currentRevision': '7',
              'memberKeyGeneration': 3,
            },
            secret: {
              'entryType': fixture.type.toWire(),
              'memberLabel': 'Entry',
              'agentVisibilityPolicy': {
                'discoverable': true,
                'fields': fixture.fields,
              },
            },
            payload: Map<String, dynamic>.from(fixture.content),
            canonicalSecret: _canonicalSecret(
              fixture.type,
              fixture.content,
              fixture.fields,
            ),
          ),
        );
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
          deliveredPayload = AgentVisibilityProjector.grantPayloadV3(
            invocation.namedArguments[#secret]! as Map<String, Object?>,
            invocation.namedArguments[#approvedFieldIds]! as List<String>,
          );
          approvedMethods = invocation.namedArguments[#approvedMethods]! as int;
          deliveryPolicy = invocation.namedArguments[#deliveryPolicy]! as int;
          return <String, Object?>{'sealed': true};
        });
        when(
          () => approval.createGranularGrant(
            vaultId: any(named: 'vaultId'),
            entryId: any(named: 'entryId'),
            grantId: any(named: 'grantId'),
            agentId: any(named: 'agentId'),
            grantEntry: any(named: 'grantEntry'),
            expiresAt: any(named: 'expiresAt'),
            queryLimit: any(named: 'queryLimit'),
            methods: any(named: 'methods'),
          ),
        ).thenAnswer((_) async => 'grant-id');

        final repository = ApprovalRepositoryImpl(
          approvalDatasource: approval,
          entryDatasource: entries,
          vaultDatasource: vaults,
          cryptoService: crypto,
          vaultKeys: vaultKeys,
          canonicalEntries: canonical,
          discovery: discovery,
          signingKeyMigration: _hybridVaults(),
        );
        final create = repository.createGranularGrant(
          vaultId: vaultId,
          entryId: entryId,
          agentId: agentId,
          agentPublicKey: base64.encode(List<int>.filled(32, 4)),
          agentKeySuiteId: 'palladin-xwing-v1',
          recipientKeyVersion: 3,
          agentAccessEpoch: 1,
          privateKey: testSessionMemberKeyFrom(
            Uint8List.fromList(List<int>.filled(32, 7)),
            organizationId: '11111111-1111-4111-8111-111111111111',
          ),
          limit: const GrantLifetime(),
          methods: const [GrantMethod.get, GrantMethod.exec],
        );

        if (fixture.type == EntryType.creditCard) {
          await expectLater(
            create,
            throwsA(
              isA<ApprovalException>().having(
                (error) => error.kind,
                'kind',
                ApprovalErrorKind.cryptoFailure,
              ),
            ),
          );
          verifyNever(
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
          );
          return;
        }

        await create;

        expect(deliveredPayload!['schema'], 'palladin.grant-payload.v3');
        if (fixture.type == EntryType.credential) {
          final totp =
              (deliveredPayload!['fields'] as List).singleWhere(
                    (dynamic f) => f['id'] == 'credential.totp',
                  )['value']
                  as Map;
          expect(totp['source'], 'totp');
          expect(totp.containsKey('code'), isFalse);
        }
        expect(approvedMethods, 3);
        expect(deliveryPolicy, fixture.type.deliveryPolicyCode());
        if (fixture.type == EntryType.credential) {
          const grantId = '77777777-7777-4777-8777-777777777777';
          final pending = PendingGrantModel(
            grantId: grantId,
            vaultId: vaultId,
            agentId: agentId,
            entryId: entryId,
            agentPublicKey: base64.encode(List<int>.filled(32, 4)),
            createdAt: '2026-09-19T00:00:00Z',
            methods: 'Inject',
            encryptedReason: const EncryptedReason(
              descriptor: {
                'protocolVersion': 2,
                'cryptoSuiteId': 'palladin-vault-xchacha-v1',
                'purpose': 'encryptedReason',
                'resourceRevision': '1',
                'scope': {
                  'vaultId': vaultId,
                  'entryId': entryId,
                  'agentId': agentId,
                  'grantOrRequestId': grantId,
                },
                'binding': {
                  'wrapperSuiteId': 'palladin-xwing-v1',
                  'requestedMethods': 4,
                },
              },
              encodedSuitePayload: 'synthetic',
              wrappedReasonDek: {},
              agentSignature: 'synthetic',
            ),
          );
          when(
            () => approval.getGrant(vaultId, grantId),
          ).thenAnswer((_) async => pending);
          when(
            () => vaults.getEncryptedVault(vaultId),
          ).thenAnswer((_) async => {'memberKeyGeneration': 3});
          when(() => discovery.list(vaultId)).thenAnswer(
            (_) async => [
              AgentDiscoveryProvisioning(
                agentId: agentId,
                recipientKeyVersion: 3,
                status: 'current',
                keySuiteId: 'palladin-xwing-v1',
                publicKey: pending.agentPublicKey,
                ed25519PublicKey: pending.agentPublicKey,
              ),
            ],
          );
          when(
            () => entries.getCanonicalEntry(vaultId, entryId),
          ).thenAnswer((_) async => {'currentRevision': '7'});
          when(
            () => approval.approveGrant(
              vaultId: vaultId,
              grantId: grantId,
              grantEntry: any(named: 'grantEntry'),
              methods: any(named: 'methods'),
              expiresAt: any(named: 'expiresAt'),
              queryLimit: any(named: 'queryLimit'),
            ),
          ).thenAnswer((_) async {});
          deliveredPayload = null;
          await repository.approveGrant(
            grant: pending.toEntity(),
            privateKey: testSessionMemberKeyFrom(
              Uint8List(32),
              organizationId: '11111111-1111-4111-8111-111111111111',
            ),
            limit: const GrantLifetime(),
            methods: const [GrantMethod.inject],
            fieldIds: const ['password', 'totp'],
            reviewedEntryRevision: '7',
          );
          expect(deliveredPayload!['schema'], 'palladin.grant-payload.v3');
          final source =
              (deliveredPayload!['fields'] as List).last['value'] as Map;
          expect(source['source'], 'totp');
          expect(source.containsKey('code'), isFalse);
          expect(approvedMethods, 4);
        }
      },
    );
  }

  test(
    'FULL seals one Vault key wrapper, never creates a per-Entry envelope, and wipes the opened key',
    () async {
      final approval = _Approval();
      final entries = _Entries();
      final vaults = _Vaults();
      final crypto = _Crypto();
      final vaultKeys = _VaultKeys();
      final canonical = _CanonicalEntries();
      final discovery = _Discovery();
      final openedVaultKey = testKeyFrom(
        'vault-key',
        List<int>.generate(32, (i) => i + 1),
      );
      final signer = VaultSigner.generate(suites: suites, keyVersion: 9);
      final migration = _hybridVaults();
      const wrappedVaultKey = <String, Object?>{
        'wrappedVaultKey': <String, Object?>{
          'encodedSealedKeyPackage': 'synthetic',
        },
      };

      when(() => vaults.getEncryptedVault(vaultId)).thenAnswer(
        (_) async => <String, dynamic>{
          'organizationId': '11111111-1111-4111-8111-111111111111',
          'memberKeyGeneration': 4,
          'currentKeyEpoch': <String, dynamic>{
            'vaultKeyVersion': 7,
            'manifestSigningKeyVersion': 9,
          },
          'memberVaultKey': <String, dynamic>{
            'wrappedVaultKey': <String, dynamic>{},
          },
          'vaultPrivateKeys': <Map<String, dynamic>>[
            <String, dynamic>{
              'descriptor': <String, dynamic>{'purpose': 4},
            },
          ],
        },
      );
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
      ).thenAnswer((_) async => openedVaultKey);
      when(
        () => vaultKeys.openVaultSigner(
          vault: any(named: 'vault'),
          vaultKey: any(named: 'vaultKey'),
        ),
      ).thenAnswer((_) async => signer);
      when(
        () => crypto.sealAgentVaultKey(
          vaultKey: any(named: 'vaultKey'),
          organizationId: any(named: 'organizationId'),
          vaultId: any(named: 'vaultId'),
          grantId: any(named: 'grantId'),
          agentId: any(named: 'agentId'),
          agentAccessEpoch: any(named: 'agentAccessEpoch'),
          vaultKeyVersion: any(named: 'vaultKeyVersion'),
          agentPublicKey: any(named: 'agentPublicKey'),
          agentKeySuite: any(named: 'agentKeySuite'),
          recipientKeyVersion: any(named: 'recipientKeyVersion'),
          signer: any(named: 'signer'),
        ),
      ).thenAnswer((_) async => wrappedVaultKey);
      when(
        () => approval.createFullGrant(
          vaultId: any(named: 'vaultId'),
          grantId: any(named: 'grantId'),
          agentId: any(named: 'agentId'),
          agentWrappedVaultKey: any(named: 'agentWrappedVaultKey'),
          expiresAt: any(named: 'expiresAt'),
          queryLimit: any(named: 'queryLimit'),
          methods: any(named: 'methods'),
        ),
      ).thenAnswer((_) async => 'grant-id');

      final repository = ApprovalRepositoryImpl(
        approvalDatasource: approval,
        entryDatasource: entries,
        vaultDatasource: vaults,
        cryptoService: crypto,
        vaultKeys: vaultKeys,
        canonicalEntries: canonical,
        discovery: discovery,
        signingKeyMigration: migration,
      );

      await repository.createFullGrant(
        vaultId: vaultId,
        agentId: agentId,
        agentPublicKey: base64.encode(List<int>.filled(32, 4)),
        agentKeySuiteId: 'palladin-xwing-v1',
        recipientKeyVersion: 3,
        agentAccessEpoch: 2,
        privateKey: testSessionMemberKeyFrom(
          Uint8List.fromList(List<int>.filled(32, 7)),
          organizationId: '11111111-1111-4111-8111-111111111111',
        ),
        limit: const GrantUseLimit(5),
        methods: const [GrantMethod.get, GrantMethod.inject],
      );

      verify(
        () => crypto.sealAgentVaultKey(
          vaultKey: openedVaultKey,
          organizationId: '11111111-1111-4111-8111-111111111111',
          vaultId: vaultId,
          grantId: any(named: 'grantId'),
          agentId: agentId,
          agentAccessEpoch: 2,
          vaultKeyVersion: 7,
          agentPublicKey: any(named: 'agentPublicKey'),
          agentKeySuite: any(named: 'agentKeySuite'),
          recipientKeyVersion: 3,
          signer: signer,
        ),
      ).called(1);
      verify(
        () => migration.requireHybridSigningKey(
          organizationId: '11111111-1111-4111-8111-111111111111',
          vaultId: vaultId,
          memberPrivateKey: any(named: 'memberPrivateKey'),
          vault: any(named: 'vault'),
        ),
      ).called(1);
      verify(
        () => approval.createFullGrant(
          vaultId: vaultId,
          grantId: any(named: 'grantId'),
          agentId: agentId,
          agentWrappedVaultKey: wrappedVaultKey,
          expiresAt: null,
          queryLimit: 5,
          methods: 'Get, Inject',
        ),
      ).called(1);
      verifyNever(
        () => approval.createGranularGrant(
          vaultId: any(named: 'vaultId'),
          entryId: any(named: 'entryId'),
          grantId: any(named: 'grantId'),
          agentId: any(named: 'agentId'),
          grantEntry: any(named: 'grantEntry'),
          expiresAt: any(named: 'expiresAt'),
          queryLimit: any(named: 'queryLimit'),
          methods: any(named: 'methods'),
        ),
      );
      expect(openedVaultKey.isDisposed, isTrue);
      expect(signer.privateKey.isDisposed, isTrue);
    },
  );

  test(
    'a Vault too large to migrate its signing key is reported, not signed',
    () async {
      final approval = _Approval();
      final vaults = _Vaults();
      final crypto = _Crypto();
      final migration = _Migration();
      when(() => vaults.getEncryptedVault(vaultId)).thenAnswer(
        (_) async => <String, dynamic>{
          'organizationId': '11111111-1111-4111-8111-111111111111',
        },
      );
      when(
        () => migration.requireHybridSigningKey(
          organizationId: any(named: 'organizationId'),
          vaultId: any(named: 'vaultId'),
          memberPrivateKey: any(named: 'memberPrivateKey'),
          vault: any(named: 'vault'),
        ),
      ).thenThrow(
        const VaultSigningKeyMigrationException(
          VaultSigningKeyMigrationErrorKind.tooLarge,
        ),
      );
      final repository = ApprovalRepositoryImpl(
        approvalDatasource: approval,
        entryDatasource: _Entries(),
        vaultDatasource: vaults,
        cryptoService: crypto,
        vaultKeys: _VaultKeys(),
        canonicalEntries: _CanonicalEntries(),
        discovery: _Discovery(),
        signingKeyMigration: migration,
      );

      await expectLater(
        repository.createFullGrant(
          vaultId: vaultId,
          agentId: agentId,
          agentPublicKey: base64.encode(List<int>.filled(32, 4)),
          agentKeySuiteId: 'palladin-xwing-v1',
          recipientKeyVersion: 3,
          agentAccessEpoch: 2,
          privateKey: testSessionMemberKeyFrom(
            Uint8List.fromList(List<int>.filled(32, 7)),
            organizationId: '11111111-1111-4111-8111-111111111111',
          ),
          limit: const GrantUseLimit(5),
          methods: const [GrantMethod.get],
        ),
        throwsA(
          isA<ApprovalException>().having(
            (error) => error.kind,
            'kind',
            ApprovalErrorKind.vaultSigningKeyMigrationTooLarge,
          ),
        ),
      );
      verifyNever(
        () => approval.createFullGrant(
          vaultId: any(named: 'vaultId'),
          grantId: any(named: 'grantId'),
          agentId: any(named: 'agentId'),
          agentWrappedVaultKey: any(named: 'agentWrappedVaultKey'),
          expiresAt: any(named: 'expiresAt'),
          queryLimit: any(named: 'queryLimit'),
          methods: any(named: 'methods'),
        ),
      );
    },
  );
}

/// The canonical MemberSecret behind a legacy-shaped test snapshot.
Map<String, dynamic> _canonicalSecret(
  EntryType type,
  Map<String, dynamic> content,
  Map<String, dynamic> fields,
) {
  final body = switch (type) {
    EntryType.key => {
      'value': content['value'] ?? 'secret',
      'url': content['url'],
      'notes': content['notes'],
    },
    EntryType.credential => {
      'username': 'user',
      'password': content['password'] ?? 'secret',
      'url': content['url'],
      'urlDomain': null,
      'totp': content['totp'] == null
          ? null
          : {
              'algorithm': 'SHA1',
              'digits': 6,
              'period': 30,
              ...(content['totp'] as Map),
              'issuer': null,
              'account': null,
            },
      'notes': content['notes'],
    },
    _ => {
      'cardholderName': 'Holder',
      'cardNumber': content['cardNumber'] ?? '4242424242424242',
      'expiryMonth': '09',
      'expiryYear': '2030',
      'billingAddress': null,
      'notes': null,
    },
  };
  final ids = switch (type) {
    EntryType.key => ['key.value', 'key.url', 'notes'],
    EntryType.credential => [
      'credential.username',
      'credential.password',
      'credential.url',
      'credential.urlDomain',
      'credential.totp',
      'notes',
    ],
    _ => [
      'creditCard.cardholderName',
      'creditCard.cardNumber',
      'creditCard.expiryMonth',
      'creditCard.expiryYear',
      'creditCard.billingAddress',
      'notes',
    ],
  };
  return {
    'schema': 'palladin.member-secret.v1',
    'entryType': type.name,
    'memberLabel': 'Entry',
    'agentLabel': 'Entry',
    'description': null,
    'icon': null,
    'color': null,
    'discoverable': true,
    'content': {...body, 'customFields': const []},
    'agentFieldAccess': {
      'memberLabel': 'never',
      'agentLabel': 'discovery',
      'description': 'never',
      'icon': 'never',
      'color': 'never',
      'entryType': 'discovery',
      for (final id in ids) id: 'never',
      for (final field in fields.entries)
        if (field.key != 'agentLabel')
          AgentVisibilityProjector.memberSecretFieldId(type, field.key):
              field.value,
    },
  };
}
