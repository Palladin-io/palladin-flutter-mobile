import 'dart:typed_data';

import '../../../../support/vector_helpers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/entry_v2_contracts.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_v2_contracts.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_import_projection_service.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/import_draft.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _VaultCrypto extends Mock implements VaultCryptoService {}

class _EntryCrypto extends Mock implements EntryV2CryptoService {}

void main() {
  const vaultId = '22222233-4455-4677-8899-aabbccddeeff';
  const organizationId = '00112233-4455-4677-8899-aabbccddeeff';
  final vaults = _Vaults();
  final vaultCrypto = _VaultCrypto();

  setUpAll(() {
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(_fallbackMemberSecret());
  });

  setUp(() {
    when(() => vaults.getEncryptedVault(vaultId)).thenAnswer(
      (_) async => {
        'id': vaultId,
        'organizationId': organizationId,
        'memberKeyGeneration': 3,
        'currentKeyEpoch': {'vaultKeyVersion': 4, 'vdkVersion': 5},
        'memberVaultKey': <String, dynamic>{},
        'discoveryKey': <String, dynamic>{},
      },
    );
  });

  test('preserves the imported password code points verbatim', () async {
    const decomposedPassword = 'synthetic-e\u0301-secret';
    final vaultKey = testVaultKey(1);
    final discoveryKey = testVaultDiscoveryKey(2);
    when(
      () => vaultCrypto.openVaultProjection(
        json: any(named: 'json'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
      ),
    ).thenAnswer(
      (_) async => _openedVault(vaultKey: vaultKey, discoveryKey: discoveryKey),
    );
    final entryCrypto = _EntryCrypto();
    late MemberSecret capturedSecret;
    when(
      () => entryCrypto.seal(
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
        entryId: any(named: 'entryId'),
        revision: any(named: 'revision'),
        vaultKeyVersion: any(named: 'vaultKeyVersion'),
        vdkVersion: any(named: 'vdkVersion'),
        memberKeyGeneration: any(named: 'memberKeyGeneration'),
        operation: any(named: 'operation'),
        secret: any(named: 'secret'),
        vaultKey: any(named: 'vaultKey'),
        vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
      ),
    ).thenAnswer((invocation) async {
      capturedSecret =
          invocation.namedArguments[const Symbol('secret')]! as MemberSecret;
      return const EntryEnvelopeBundleModel(
        entryKey: {'descriptor': 'entry'},
        memberIndex: {'descriptor': 'index'},
        memberSecret: {'descriptor': 'secret'},
        agentDiscovery: {'descriptor': 'discovery'},
      );
    });

    await CanonicalImportProjectionService(
      vaults: vaults,
      vaultCrypto: vaultCrypto,
      entryCrypto: entryCrypto,
    ).prepareCredentialBatch(
      vaultId: vaultId,
      entryIds: const ['33333344-5566-4788-99aa-bbccddeeff00'],
      drafts: const [
        ImportEntryDraft(
          label: 'Production',
          type: EntryType.credential,
          payload: {'username': 'alice', 'password': decomposedPassword},
        ),
      ],
      memberPrivateKey: testSessionMemberKeyFrom(
        Uint8List(32),
        organizationId: '00112233-4455-4677-8899-aabbccddeeff',
      ),
    );

    final content = capturedSecret.content as CredentialSecretContent;
    expect(content.password, decomposedPassword);
    expect(content.password, isNot('synthetic-é-secret'));
    expect(vaultKey.isDisposed, isTrue);
    expect(discoveryKey.isDisposed, isTrue);
  });

  test(
    'uses the canonical create pipeline and emits ciphertext-only contracts',
    () async {
      final retainedVaultKey = testVaultKey(1);
      final openedVaultKey = testVaultKey(1);
      final openedDiscoveryKey = testVaultDiscoveryKey(2);
      when(
        () => vaultCrypto.openVaultProjection(
          json: any(named: 'json'),
          memberPrivateKey: any(named: 'memberPrivateKey'),
          memberKeyVersion: any(named: 'memberKeyVersion'),
          organizationId: any(named: 'organizationId'),
          vaultId: any(named: 'vaultId'),
        ),
      ).thenAnswer(
        (_) async => _openedVault(
          vaultKey: openedVaultKey,
          discoveryKey: openedDiscoveryKey,
        ),
      );
      final entryCrypto = EntryV2CryptoService();

      const decomposedPassword = 'synthetic-e\u0301-secret';
      final result =
          await CanonicalImportProjectionService(
            vaults: vaults,
            vaultCrypto: vaultCrypto,
            entryCrypto: entryCrypto,
          ).prepareCredentialBatch(
            vaultId: vaultId,
            entryIds: const ['33333344-5566-4788-99aa-bbccddeeff00'],
            drafts: const [
              ImportEntryDraft(
                label: 'Production',
                description: 'private folder',
                type: EntryType.credential,
                payload: {
                  'username': 'alice',
                  'password': decomposedPassword,
                  'url': 'example.invalid/login',
                  'totp':
                      'otpauth://totp/Example:alice?secret=JBSWY3DPEHPK3PXP&issuer=Example',
                },
                urlDomain: 'example.invalid',
              ),
            ],
            memberPrivateKey: testSessionMemberKeyFrom(
              Uint8List(32),
              organizationId: '00112233-4455-4677-8899-aabbccddeeff',
            ),
          );

      final wire = result.single.toString();
      expect(wire, isNot(contains(decomposedPassword)));
      expect(wire, isNot(contains('Production')));
      expect(result.single, isNot(contains('vaultId')));
      expect(
        result.single.keys,
        containsAll([
          'entryId',
          'entryKey',
          'memberIndex',
          'memberSecret',
          'agentDiscovery',
          'deliveryPolicy',
        ]),
      );
      final entryKey = Map<String, dynamic>.from(
        result.single['entryKey']! as Map,
      );
      expect(entryKey.keys, containsAll(['descriptor', 'encodedSuitePayload']));
      expect(entryKey, isNot(contains('header')));

      final secret = await entryCrypto.openMemberSecret(
        entryKey: entryKey,
        memberSecret: Map<String, dynamic>.from(
          result.single['memberSecret']! as Map,
        ),
        vaultKey: retainedVaultKey,
        organizationId: entryScope(entryKey).organizationId,
        vaultId: entryScope(entryKey).vaultId,
        entryId: entryScope(entryKey).entryId,
      );
      final content = Map<String, dynamic>.from(secret['content']! as Map);
      final policy = Map<String, dynamic>.from(
        secret['agentFieldAccess']! as Map,
      );
      expect(secret['memberLabel'], 'Production');
      expect(content['password'], decomposedPassword);
      expect(content['urlDomain'], 'example.invalid');
      expect(content['totp'], isA<Map>());
      expect(policy['credential.username'], 'discovery');
      expect(policy['credential.urlDomain'], 'discovery');
      expect(policy['credential.totp'], 'onGrantDerived');
      expect(openedVaultKey.isDisposed, isTrue);
      expect(openedDiscoveryKey.isDisposed, isTrue);
      retainedVaultKey.dispose();
    },
  );

  test('rejects a decrypted Vault wrapper bound to another Vault', () async {
    final vaultKey = testVaultKey(1);
    final discoveryKey = testVaultDiscoveryKey(2);
    when(
      () => vaultCrypto.openVaultProjection(
        json: any(named: 'json'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
      ),
    ).thenAnswer(
      (_) async => _openedVault(
        vaultId: '33333344-5566-4788-99aa-bbccddeeff00',
        vaultKey: vaultKey,
        discoveryKey: discoveryKey,
      ),
    );

    await expectLater(
      CanonicalImportProjectionService(
        vaults: vaults,
        vaultCrypto: vaultCrypto,
        entryCrypto: EntryV2CryptoService(),
      ).prepareCredentialBatch(
        vaultId: vaultId,
        entryIds: const ['33333344-5566-4788-99aa-bbccddeeff00'],
        drafts: const [
          ImportEntryDraft(
            label: 'Entry',
            type: EntryType.credential,
            payload: {'username': 'user', 'password': 'password'},
          ),
        ],
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: '00112233-4455-4677-8899-aabbccddeeff',
        ),
      ),
      throwsA(
        isA<CanonicalImportPreparationException>().having(
          (error) => error.stage,
          'stage',
          CanonicalImportPreparationStage.wrapperVaultBinding,
        ),
      ),
    );
    expect(vaultKey.isDisposed, isTrue);
    expect(discoveryKey.isDisposed, isTrue);
  });
}

OpenedVaultProjection _openedVault({
  String vaultId = '22222233-4455-4677-8899-aabbccddeeff',
  core.SecretKeyHandle? vaultKey,
  core.SecretKeyHandle? discoveryKey,
}) => OpenedVaultProjection(
  organizationId: '00112233-4455-4677-8899-aabbccddeeff',
  vaultId: vaultId,
  vaultKey: vaultKey ?? testVaultKey(0),
  vaultDiscoveryKey: discoveryKey ?? testVaultDiscoveryKey(0),
  metadata: const MemberVaultMetadata(
    name: 'Personal',
    description: null,
    icon: null,
    color: null,
    grantMode: 'full',
  ),
  epoch: const VaultKeyEpochModel(
    vaultKeyVersion: 4,
    vdkVersion: 5,
    agentMessageKeyVersion: 6,
    manifestSigningKeyVersion: 7,
  ),
  memberKeyGeneration: 3,
  wrapper: const MemberVaultKeyWrapperMetadata(
    wrapperSuiteId: 'palladin-x25519-sealed-box-v1',
    wrappedKeyVersion: 4,
    memberKeyGeneration: 3,
    recipientKeyVersion: 1,
    recipientFingerprint: 'fingerprint',
  ),
);

MemberSecret _fallbackMemberSecret() => MemberSecret(
  entryType: VaultEntryType.credential,
  memberLabel: 'fallback',
  agentLabel: 'fallback',
  description: null,
  icon: null,
  color: null,
  discoverable: true,
  content: const CredentialSecretContent(
    username: '',
    password: '',
    url: null,
    urlDomain: null,
    totp: null,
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
    'credential.username': AgentFieldAccess.discovery,
    'credential.password': AgentFieldAccess.onGrantValue,
    'credential.url': AgentFieldAccess.onGrantValue,
    'credential.urlDomain': AgentFieldAccess.discovery,
    'credential.totp': AgentFieldAccess.onGrantDerived,
    'notes': AgentFieldAccess.onGrantValue,
  },
);
