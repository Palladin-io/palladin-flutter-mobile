import 'dart:convert';
import 'dart:typed_data';

import '../../../../support/vector_helpers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/kem/xwing.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_signing_key_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/agent_discovery_provisioning.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_signing_key_migration.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_signing_key.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_signing_key_migration_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

const _organizationId = '0b6f0e2a-1c3d-4e5f-8a9b-0c1d2e3f4a5b';
const _memberId = '3e9c3b5d-4f60-4b82-9d2e-3f4a5b6c7d8e';
const _vaultId = '1c7a1f3b-2d4e-4f60-9b0c-1d2e3f4a5b6c';
const _agentId = '2d8b2a4c-3e5f-4a71-8c1d-2e3f4a5b6c7d';
const _grantId = '5ab1d7f8-6b82-4da4-9f4a-5b6c7d8e9fa0';

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Remote extends Mock implements VaultSigningKeyRemoteDatasource {}

final class _Rebuilder implements VaultScriptPackageRebuilder {
  List<VaultSigningKeyMigrationScriptGrant>? grants;
  VaultSigner? signer;

  @override
  Future<List<Map<String, Object?>>> rebuildScriptPackagesForSigningKey({
    required String organizationId,
    required String vaultId,
    required List<VaultSigningKeyMigrationScriptGrant> grants,
    required VaultSigner signer,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    this.grants = grants;
    this.signer = signer;
    return [
      for (final grant in grants)
        {'grantId': grant.grantId, 'rebuiltWith': signer.keyVersion},
    ];
  }
}

void main() {
  late SignatureSuiteService suites;
  late VaultCryptoService vaultCrypto;
  late VaultRotationCryptoService keys;

  setUpAll(() async {
    suites = SignatureSuiteService();
    vaultCrypto = VaultCryptoService();
    keys = VaultRotationCryptoService();
    registerFallbackValue(<String, Object?>{});
  });

  late Uint8List memberPrivateKey;
  late CreatedVaultBundle bundle;
  late Map<String, dynamic> hybridVault;
  late Map<String, dynamic> ed25519Vault;
  late SigningKeyPublication ed25519Publication;
  late VaultSigner ed25519Signer;
  late Uint8List agentSeed;
  late Map<String, Object?> agentWrappedVaultKey;
  late Map<String, Object?> agentJson;
  late Map<String, dynamic> storedDiscovery;
  late _Vaults vaults;
  late _Remote remote;
  late _Rebuilder rebuilder;
  late VaultSigningKeyMigrationService service;

  setUp(() async {
    final xwing = const XWing();
    memberPrivateKey = xwing.generateSeed();
    bundle = await vaultCrypto.createVaultBundle(
      organizationId: _organizationId,
      memberId: _memberId,
      memberKeyVersion: 1,
      vaultId: _vaultId,
      memberPrivateKey: testSessionMemberKeyFrom(
        memberPrivateKey,
        organizationId: '0b6f0e2a-1c3d-4e5f-8a9b-0c1d2e3f4a5b',
      ),
      name: 'Fictional Vault',
      grantMode: GrantMode.full,
    );
    final request = jsonDecode(jsonEncode(bundle.request.toJson())) as Map;
    final creatorKey = request['creatorVaultKey'] as Map;
    hybridVault = {
      'id': _vaultId,
      'organizationId': _organizationId,
      'memberKeyGeneration':
          ((creatorKey['wrappedVaultKey'] as Map)['descriptor']
              as Map)['memberKeyGeneration'],
      'metadataRevision': '1',
      'memberVaultMetadata': request['memberVaultMetadata'],
      'memberVaultKey': creatorKey,
      'currentKeyEpoch': request['currentKeyEpoch'],
      'discoveryKey': request['discoveryKey'],
      'vaultPrivateKeys': request['vaultPrivateKeys'],
      'vaultAgentMessageKeySuiteId': 'palladin-xwing-v1',
      'vaultManifestSigningPublicKey': request['vaultManifestSigningPublicKey'],
    };

    // A Vault created before client-signing-keys v1: an Ed25519 signing key
    // whose envelope stores the legacy seed || public key.
    final seed = core.randomBytes(length: 32);
    final seedKey = testSigningKey(seed);
    final publicKey = suites.derivePublicKey(
      SignatureSuiteIds.ed25519,
      seedKey,
    );
    seedKey.dispose();
    ed25519Publication = SigningKeyPublication(
      signatureSuiteId: SignatureSuiteIds.ed25519,
      keyKind: SigningKeyKinds.vaultSigning,
      keyVersion: 1,
      publicKey: VaultProtocolBytes.base64UrlEncode(publicKey),
    );
    ed25519Signer = testVaultSigner(ed25519Publication, seed);
    final legacyKey = testSigningKey([...seed, ...publicKey]);
    final legacyEnvelope = VaultCryptoService.sealUnderVaultKey(
      organizationId: _organizationId,
      vaultId: _vaultId,
      purpose: EnvelopePurpose.manifestPrivateByVk,
      resourceRevision: 1,
      keyVersion: 1,
      memberKeyGeneration: 1,
      vaultKeyVersion: 1,
      vaultKey: bundle.vaultKey,
      key: legacyKey,
    );
    legacyKey.dispose();
    ed25519Vault =
        jsonDecode(
              jsonEncode({
                ...hybridVault,
                'vaultPrivateKeys': [
                  (hybridVault['vaultPrivateKeys'] as List).first,
                  legacyEnvelope,
                ],
                'vaultManifestSigningPublicKey': ed25519Signer
                    .publicKeyContract(),
              }),
            )
            as Map<String, dynamic>;

    agentSeed = xwing.generateSeed();
    agentWrappedVaultKey = await EntryV2CryptoService().sealAgentVaultKey(
      vaultKey: bundle.vaultKey,
      organizationId: _organizationId,
      vaultId: _vaultId,
      grantId: _grantId,
      agentId: _agentId,
      agentAccessEpoch: 3,
      vaultKeyVersion: 1,
      agentPublicKey: xwing.publicKeyFromSeed(agentSeed),
      agentKeySuite: WrapperSuite.xwingV1,
      recipientKeyVersion: 1,
      signer: ed25519Signer,
    );

    // The Agent's current Discovery material, provisioned under the Ed25519
    // key in the frozen manifest format.
    final agentSigning = vectors.ed25519SeedKeypair(
      seed: core.randomBytes(length: 32),
    );
    agentJson = {
      'agentId': _agentId,
      'agentName': 'Fictional Agent',
      'recipientKeyVersion': 1,
      'status': 'current',
      'publicKey': base64.encode(xwing.publicKeyFromSeed(agentSeed)),
      'keySuiteId': 'palladin-xwing-v1',
      'ed25519PublicKey': base64.encode(agentSigning.publicKey),
      'manifestRevision': '4',
      'agentSigningKey': {
        'signatureSuiteId': SignatureSuiteIds.ed25519,
        'keyKind': SigningKeyKinds.agentSigning,
        'keyVersion': 1,
        'publicKey': VaultProtocolBytes.base64UrlEncode(agentSigning.publicKey),
      },
    };
    final messageKey = await keys.openCanonicalAgentMessagePrivateKey(
      VaultRotationCryptoService.canonicalPrivateKeyEnvelope(
        hybridVault,
        EnvelopePurpose.agentMessagePrivateByVk,
      ),
      bundle.vaultKey,
      organizationId: _organizationId,
      vaultId: _vaultId,
      expectedKeyVersion: 1,
    );
    storedDiscovery =
        jsonDecode(
              jsonEncode(
                await keys.createAgentDiscoveryMaterial(
                  agent: AgentDiscoveryProvisioning.fromJson({
                    ...agentJson,
                    'manifestRevision': '3',
                  }),
                  organizationId: _organizationId,
                  vaultId: _vaultId,
                  vdkVersion: 1,
                  agentMessageKeyVersion: 1,
                  vdk: bundle.vaultDiscoveryKey,
                  agentMessageKeySuite: WrapperSuite.xwingV1,
                  agentMessagePrivateKey: messageKey,
                  signer: ed25519Signer,
                ),
              ),
            )
            as Map<String, dynamic>;

    vaults = _Vaults();
    remote = _Remote();
    rebuilder = _Rebuilder();
    service = VaultSigningKeyMigrationService(
      vaults: vaults,
      remote: remote,
      vaultCrypto: vaultCrypto,
      keys: keys,
      scriptPackages: () => rebuilder,
    );
  });

  tearDown(() => ed25519Signer.dispose());

  VaultSigningKeyMigrationSource source({
    Map<String, Object?>? wrapper,
    Map<String, dynamic>? envelope,
    Map<String, dynamic>? manifest,
    List<VaultSigningKeyMigrationScriptGrant> scripts = const [],
  }) {
    return VaultSigningKeyMigrationSource(
      manifestSigningKeyVersion: 1,
      signatureSuiteId: SignatureSuiteIds.ed25519,
      discoveryAgents: [
        VaultSigningKeyMigrationDiscovery.fromJson({
          ...agentJson,
          'envelope': envelope ?? storedDiscovery['envelope'],
          'manifest': manifest ?? storedDiscovery['manifest'],
        }),
      ],
      fullGrants: [
        VaultSigningKeyMigrationFullGrant(
          grantId: _grantId,
          agentId: _agentId,
          agentWrappedVaultKey:
              jsonDecode(jsonEncode(wrapper ?? agentWrappedVaultKey))
                  as Map<String, dynamic>,
        ),
      ],
      scriptGrants: scripts,
    );
  }

  Map<String, Object?> captureRequest() =>
      verify(() => remote.migrate(_vaultId, captureAny())).captured.single
          as Map<String, Object?>;

  void stubVaults(List<Map<String, dynamic>> responses) {
    final queue = [...responses];
    when(() => vaults.getEncryptedVault(_vaultId)).thenAnswer(
      (_) async => queue.length > 1 ? queue.removeAt(0) : queue.first,
    );
  }

  void verifySigned(
    SigningKeyPublication key,
    String context,
    Map<String, Object?> object,
    String field,
  ) {
    final unsigned = Map<String, Object?>.of(object)..remove(field);
    suites.verify(
      pinned: PinnedSigningKey(
        signatureSuiteId: key.signatureSuiteId,
        keyKind: key.keyKind,
        keyVersion: key.keyVersion,
        fingerprint: VaultProtocolBytes.base64UrlEncode(
          suites.fingerprint(key),
        ),
      ),
      publication: key,
      envelope: SignatureEnvelope(
        signatureSuiteId: key.signatureSuiteId,
        signature: object[field]! as String,
      ),
      context: context,
      message: vaultSignatureInput(context, unsigned),
    );
  }

  test('a new Vault gets a hybrid signing key at keyVersion 1', () async {
    final publication = vaultSigningPublication(
      hybridVault['vaultManifestSigningPublicKey'],
      suites,
    );
    expect(publication.signatureSuiteId, SignatureSuiteIds.ed25519MlDsa65);
    expect(publication.keyVersion, 1);
    expect(publication.publicKey, hasLength(2646));

    final signer = await keys.openVaultSigner(
      vault: hybridVault,
      vaultKey: bundle.vaultKey,
    );
    expect(signer.publication.publicKey, publication.publicKey);
    expect(vectors.exportKeyBytes(key: signer.privateKey), hasLength(64));
    signer.dispose();
  });

  test('a hybrid Vault is returned without a migration', () async {
    final result = await service.requireHybridSigningKey(
      organizationId: _organizationId,
      vaultId: _vaultId,
      memberPrivateKey: testSessionMemberKeyFrom(
        memberPrivateKey,
        organizationId: '0b6f0e2a-1c3d-4e5f-8a9b-0c1d2e3f4a5b',
      ),
      vault: hybridVault,
    );

    expect(result, same(hybridVault));
    verifyZeroInteractions(remote);
  });

  test('migrates an Ed25519 Vault in one complete request', () async {
    when(
      () => remote.migrationSource(_vaultId),
    ).thenAnswer((_) async => source());
    when(() => remote.migrate(_vaultId, any())).thenAnswer((_) async {});
    stubVaults([hybridVault]);

    final result = await service.requireHybridSigningKey(
      organizationId: _organizationId,
      vaultId: _vaultId,
      memberPrivateKey: testSessionMemberKeyFrom(
        memberPrivateKey,
        organizationId: '0b6f0e2a-1c3d-4e5f-8a9b-0c1d2e3f4a5b',
      ),
      vault: ed25519Vault,
    );

    expect(result, same(hybridVault));
    final request = captureRequest();
    expect(request['expectedManifestSigningKeyVersion'], 1);
    final next = vaultSigningPublication(
      request['vaultManifestSigningPublicKey'],
      suites,
    );
    expect(next.signatureSuiteId, SignatureSuiteIds.ed25519MlDsa65);
    expect(next.keyVersion, 2);
    expect(
      next.publicKey.substring(next.publicKey.length - 43),
      isNot(ed25519Publication.publicKey),
    );

    // Continuity: the current Ed25519 key signs the contract transcript.
    suites.verify(
      pinned: PinnedSigningKey(
        signatureSuiteId: SignatureSuiteIds.ed25519,
        keyKind: SigningKeyKinds.vaultSigning,
        keyVersion: 1,
        fingerprint: ed25519Signer.fingerprint,
      ),
      publication: ed25519Publication,
      envelope: SignatureEnvelope(
        signatureSuiteId: SignatureSuiteIds.ed25519,
        signature: request['continuitySignature']! as String,
      ),
      context: VaultSignatureContexts.continuity,
      message: vaultSigningKeyContinuityTranscript(
        suites: suites,
        organizationId: _organizationId,
        vaultId: _vaultId,
        previous: ed25519Publication,
        next: next,
      ),
    );

    // The new private key is sealed for keyVersion 2 under the current VK.
    final envelope = Map<String, dynamic>.from(
      request['manifestSigningPrivateKey']! as Map,
    );
    final descriptor = envelope['descriptor'] as Map;
    expect(descriptor['keyVersion'], 2);
    expect(descriptor['resourceRevision'], '2');
    expect((descriptor['binding'] as Map)['wrappingVaultKeyVersion'], 1);
    VaultSigner.open(
      suites: suites,
      publication: next,
      envelope: envelope,
      vaultKey: bundle.vaultKey,
      organizationId: _organizationId,
      vaultId: _vaultId,
    ).dispose();

    // Discovery: a hybrid manifest naming the Agent's current signing key.
    final discovery =
        (request['agentDiscoveryEnvelopes']! as List).single
            as Map<String, Object?>;
    expect(discovery['agentId'], _agentId);
    final stored = storedDiscovery['envelope'] as Map<String, dynamic>;
    final resignedEnvelope = discovery['envelope']! as Map<String, Object?>;
    expect(
      jsonEncode(resignedEnvelope['wrappedVdk']),
      jsonEncode(stored['wrappedVdk']),
    );
    expect(resignedEnvelope['manifestRevision'], '5');
    final manifest = discovery['manifest']! as Map<String, Object?>;
    expect(manifest['signatureSuiteId'], SignatureSuiteIds.ed25519MlDsa65);
    expect(manifest['manifestSigningKeyVersion'], 2);
    expect(manifest['manifestRevision'], '5');
    expect(manifest.containsKey('agentEd25519Fingerprint'), isFalse);
    expect(manifest['agentSigningKeyVersion'], 1);
    expect(
      manifest['agentWrappedVdkDigest'],
      (storedDiscovery['manifest'] as Map)['agentWrappedVdkDigest'],
    );
    expect(resignedEnvelope['manifestSignature'], manifest['signature']);
    verifySigned(next, VaultSignatureContexts.manifest, manifest, 'signature');

    // FULL grant: the sealed Vault key is reused verbatim, re-signed hybrid.
    final wrapper = (request['agentWrappedVaultKeys']! as List).single as Map;
    expect(wrapper['grantId'], _grantId);
    final resigned = Map<String, Object?>.from(
      wrapper['agentWrappedVaultKey'] as Map,
    );
    expect(
      jsonEncode(resigned['wrappedVaultKey']),
      jsonEncode(agentWrappedVaultKey['wrappedVaultKey']),
    );
    expect(resigned['signatureSuiteId'], SignatureSuiteIds.ed25519MlDsa65);
    verifyVaultProducerSignature(
      suites: suites,
      pinned: next,
      context: VaultSignatureContexts.agentWrappedVaultKey,
      object: resigned,
    );
    expect(request['scriptExecutionPackages'], isEmpty);
  });

  test(
    'Script packages are rebuilt with the new key, in source order',
    () async {
      final scripts = [
        for (final id in [
          '6c7d8e9f-a0b1-4c2d-8e3f-4a5b6c7d8e9f',
          '7d8e9fa0-b1c2-4d3e-9f4a-5b6c7d8e9fa0',
        ])
          VaultSigningKeyMigrationScriptGrant(
            grantId: id,
            agentId: _agentId,
            publicKey: 'opaque',
            keySuiteId: 'palladin-xwing-v1',
            recipientKeyVersion: 1,
            scriptExecutionPackage: const {},
          ),
      ];
      when(
        () => remote.migrationSource(_vaultId),
      ).thenAnswer((_) async => source(scripts: scripts));
      when(() => remote.migrate(_vaultId, any())).thenAnswer((_) async {});
      stubVaults([hybridVault]);

      await service.requireHybridSigningKey(
        organizationId: _organizationId,
        vaultId: _vaultId,
        memberPrivateKey: testSessionMemberKeyFrom(
          memberPrivateKey,
          organizationId: '0b6f0e2a-1c3d-4e5f-8a9b-0c1d2e3f4a5b',
        ),
        vault: ed25519Vault,
      );

      expect(rebuilder.grants, scripts);
      expect(rebuilder.signer!.keyVersion, 2);
      expect(captureRequest()['scriptExecutionPackages'], [
        {
          'grantId': scripts[0].grantId,
          'scriptExecutionPackage': {
            'grantId': scripts[0].grantId,
            'rebuiltWith': 2,
          },
        },
        {
          'grantId': scripts[1].grantId,
          'scriptExecutionPackage': {
            'grantId': scripts[1].grantId,
            'rebuiltWith': 2,
          },
        },
      ]);
      expect(
        rebuilder.signer!.privateKey.isDisposed,
        isTrue,
        reason: 'the new key is disposed after the migration',
      );
    },
  );

  test(
    'a FULL wrapper not signed by the current key is never re-signed',
    () async {
      final forged = Map<String, Object?>.of(agentWrappedVaultKey);
      final otherSeed = Uint8List(32)..fillRange(0, 32, 9);
      final otherKey = testSigningKey(otherSeed);
      final otherPublicKey = suites.derivePublicKey(
        SignatureSuiteIds.ed25519,
        otherKey,
      );
      otherKey.dispose();
      final otherSigner = testVaultSigner(
        SigningKeyPublication(
          signatureSuiteId: SignatureSuiteIds.ed25519,
          keyKind: SigningKeyKinds.vaultSigning,
          keyVersion: 1,
          publicKey: VaultProtocolBytes.base64UrlEncode(otherPublicKey),
        ),
        otherSeed,
      );
      forged['producerSignature'] = otherSigner
          .signProducer(VaultSignatureContexts.agentWrappedVaultKey, {
            ...Map<String, Object?>.of(forged)..remove('producerSignature'),
            'vaultSigningKeyFingerprint': otherSigner.fingerprint,
          });
      otherSigner.dispose();
      when(
        () => remote.migrationSource(_vaultId),
      ).thenAnswer((_) async => source(wrapper: forged));

      await expectLater(
        service.requireHybridSigningKey(
          organizationId: _organizationId,
          vaultId: _vaultId,
          memberPrivateKey: testSessionMemberKeyFrom(
            memberPrivateKey,
            organizationId: '0b6f0e2a-1c3d-4e5f-8a9b-0c1d2e3f4a5b',
          ),
          vault: ed25519Vault,
        ),
        throwsA(isA<ClientSigningKeyException>()),
      );
      verifyNever(() => remote.migrate(any(), any()));
    },
  );

  Future<void> expectRefused(VaultSigningKeyMigrationSource refused) async {
    when(
      () => remote.migrationSource(_vaultId),
    ).thenAnswer((_) async => refused);
    await expectLater(
      service.requireHybridSigningKey(
        organizationId: _organizationId,
        vaultId: _vaultId,
        memberPrivateKey: testSessionMemberKeyFrom(
          memberPrivateKey,
          organizationId: '0b6f0e2a-1c3d-4e5f-8a9b-0c1d2e3f4a5b',
        ),
        vault: ed25519Vault,
      ),
      throwsA(anyOf(isA<ClientSigningKeyException>(), isFormatException)),
    );
    verifyNever(() => remote.migrate(any(), any()));
  }

  test('a stored manifest not signed by the current key is refused', () async {
    await expectRefused(
      source(
        manifest: Map<String, dynamic>.of(
          storedDiscovery['manifest'] as Map<String, dynamic>,
        )..['issuedAt'] = '2026-01-01T00:00:00Z',
      ),
    );
  });

  test('a substituted wrapped VDK is never re-signed', () async {
    final envelope =
        jsonDecode(jsonEncode(storedDiscovery['envelope']))
            as Map<String, dynamic>;
    final wrapped = envelope['wrappedVdk'] as Map<String, dynamic>;
    final package = VaultProtocolBytes.base64UrlDecode(
      wrapped['encodedSealedKeyPackage'] as String,
    );
    package[package.length - 1] ^= 1;
    wrapped['encodedSealedKeyPackage'] = VaultProtocolBytes.base64UrlEncode(
      package,
    );
    await expectRefused(source(envelope: envelope));
  });

  test('a stored envelope for another Agent key version is refused', () async {
    final envelope =
        jsonDecode(jsonEncode(storedDiscovery['envelope']))
            as Map<String, dynamic>;
    ((envelope['wrappedVdk'] as Map)['descriptor']
            as Map)['recipientKeyVersion'] =
        2;
    await expectRefused(source(envelope: envelope));
  });

  test('a Script grant Agent on a read-only key suite stops the migration '
      'before any request', () async {
    when(() => remote.migrationSource(_vaultId)).thenAnswer(
      (_) async => source(
        scripts: const [
          VaultSigningKeyMigrationScriptGrant(
            grantId: '6c7d8e9f-a0b1-4c2d-8e3f-4a5b6c7d8e9f',
            agentId: _agentId,
            publicKey: 'opaque',
            keySuiteId: 'palladin-x25519-sealed-box-v1',
            recipientKeyVersion: 1,
            scriptExecutionPackage: {},
          ),
        ],
      ),
    );

    await expectLater(
      service.requireHybridSigningKey(
        organizationId: _organizationId,
        vaultId: _vaultId,
        memberPrivateKey: testSessionMemberKeyFrom(
          memberPrivateKey,
          organizationId: '0b6f0e2a-1c3d-4e5f-8a9b-0c1d2e3f4a5b',
        ),
        vault: ed25519Vault,
      ),
      throwsA(
        isA<VaultSigningKeyMigrationException>().having(
          (error) => error.kind,
          'kind',
          VaultSigningKeyMigrationErrorKind.agentKeyPending,
        ),
      ),
    );
    expect(rebuilder.grants, isNull);
    verifyNever(() => remote.migrate(any(), any()));
  });

  test('a lost compare-and-swap reloads and retries once', () async {
    when(
      () => remote.migrationSource(_vaultId),
    ).thenAnswer((_) async => source());
    var attempts = 0;
    when(() => remote.migrate(_vaultId, any())).thenAnswer((_) async {
      if (attempts++ == 0) {
        throw const VaultSigningKeyMigrationException(
          VaultSigningKeyMigrationErrorKind.changed,
        );
      }
    });
    stubVaults([ed25519Vault, hybridVault]);

    final result = await service.requireHybridSigningKey(
      organizationId: _organizationId,
      vaultId: _vaultId,
      memberPrivateKey: testSessionMemberKeyFrom(
        memberPrivateKey,
        organizationId: '0b6f0e2a-1c3d-4e5f-8a9b-0c1d2e3f4a5b',
      ),
      vault: ed25519Vault,
    );

    expect(result, same(hybridVault));
    expect(attempts, 2);
  });

  test('a second lost compare-and-swap is reported', () async {
    when(
      () => remote.migrationSource(_vaultId),
    ).thenAnswer((_) async => source());
    when(() => remote.migrate(_vaultId, any())).thenThrow(
      const VaultSigningKeyMigrationException(
        VaultSigningKeyMigrationErrorKind.changed,
      ),
    );
    stubVaults([ed25519Vault]);

    await expectLater(
      service.requireHybridSigningKey(
        organizationId: _organizationId,
        vaultId: _vaultId,
        memberPrivateKey: testSessionMemberKeyFrom(
          memberPrivateKey,
          organizationId: '0b6f0e2a-1c3d-4e5f-8a9b-0c1d2e3f4a5b',
        ),
        vault: ed25519Vault,
      ),
      throwsA(
        isA<VaultSigningKeyMigrationException>().having(
          (error) => error.kind,
          'kind',
          VaultSigningKeyMigrationErrorKind.changed,
        ),
      ),
    );
    verify(() => remote.migrate(_vaultId, any())).called(2);
  });

  test('a too-large Vault is reported without a request', () async {
    when(() => remote.migrationSource(_vaultId)).thenThrow(
      const VaultSigningKeyMigrationException(
        VaultSigningKeyMigrationErrorKind.tooLarge,
      ),
    );

    await expectLater(
      service.requireHybridSigningKey(
        organizationId: _organizationId,
        vaultId: _vaultId,
        memberPrivateKey: testSessionMemberKeyFrom(
          memberPrivateKey,
          organizationId: '0b6f0e2a-1c3d-4e5f-8a9b-0c1d2e3f4a5b',
        ),
        vault: ed25519Vault,
      ),
      throwsA(
        isA<VaultSigningKeyMigrationException>().having(
          (error) => error.kind,
          'kind',
          VaultSigningKeyMigrationErrorKind.tooLarge,
        ),
      ),
    );
    verifyNever(() => remote.migrate(any(), any()));
  });
}
