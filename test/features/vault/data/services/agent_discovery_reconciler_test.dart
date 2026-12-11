import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../../../support/vector_helpers.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/kem/xwing.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/core/network/auth_interceptor.dart';
import 'package:mobile_palladin/features/vault/data/models/agent_discovery_provisioning.dart';
import 'package:mobile_palladin/features/vault/data/datasources/agent_discovery_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_discovery_reconciler.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_signing_key_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_signing_key.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_signing_key_migration_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/test_vectors.dart' as vectors;

const _organizationId = '0b6f0e2a-1c3d-4e5f-8a9b-0c1d2e3f4a5b';
const _memberId = '3e9c3b5d-4f60-4b82-9d2e-3f4a5b6c7d8e';
const _vaultId = '1c7a1f3b-2d4e-4f60-9b0c-1d2e3f4a5b6c';
const _pendingAgentId = '2d8b2a4c-3e5f-4a71-8c1d-2e3f4a5b6c7d';
const _currentAgentId = '4fa0c6e7-5a71-4c93-8e3f-4a5b6c7d8e9f';

class _Migration extends Mock implements VaultSigningKeyMigrationService {}

/// In-memory backend for one Vault: records every request and the uploaded
/// Discovery material.
class _Backend {
  _Backend({required this.vault, required this.agents, this.onDiscoveryList});

  final Map<String, dynamic> vault;
  final List<Map<String, Object?>> agents;
  final FutureOr<void> Function()? onDiscoveryList;
  final requests = <String>[];
  final uploads = <Map<String, dynamic>>[];
  final uploadGuards = <bool Function()>[];

  late final Dio dio = Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          requests.add('${options.method} ${options.path}');
          Object? data;
          if (options.method == 'GET' && options.path == '/api/vaults') {
            data = {
              'vaults': [_summary(vault)],
              'total': 1,
            };
          } else if (options.path == '/api/vaults/$_vaultId/discovery/agents') {
            await onDiscoveryList?.call();
            data = {'items': agents, 'nextAfterId': null};
          } else if (options.path == '/api/vaults/$_vaultId') {
            data = vault;
          } else if (options.method == 'PUT') {
            uploads.add(Map<String, dynamic>.from(options.data as Map));
            uploadGuards.add(
              options.extra[AuthInterceptor.sessionGuardKey] as bool Function(),
            );
          }
          handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: data),
          );
        },
      ),
    );

  static Map<String, dynamic> _summary(Map<String, dynamic> vault) => {
    ...vault,
    'isDefault': false,
    'protocolVersion': 2,
    'memberSequence': '1',
    'discoverySequence': '1',
    'createdAt': '2026-12-02T10:00:00Z',
    'updatedAt': '2026-12-02T10:00:00Z',
    'memberCount': 1,
    'entryCount': 0,
    'activeGrantCount': 0,
  };
}

void main() {
  setUpAll(() async {
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(<String, dynamic>{});
  });

  late Uint8List memberPrivateKey;
  late CreatedVaultBundle bundle;
  late Map<String, dynamic> vault;
  late Uint8List agentPrivateKey;
  late List<Map<String, Object?>> agents;
  late _Migration migration;

  setUp(() async {
    const xwing = XWing();
    memberPrivateKey = xwing.generateSeed();
    bundle = await VaultCryptoService().createVaultBundle(
      organizationId: _organizationId,
      memberId: _memberId,
      memberKeyVersion: 1,
      vaultId: _vaultId,
      memberPrivateKey: testSessionMemberKeyFrom(
        memberPrivateKey,
        organizationId: '0b6f0e2a-1c3d-4e5f-8a9b-0c1d2e3f4a5b',
      ),
      name: 'Fictional Vault',
      grantMode: GrantMode.granular,
    );
    final request = jsonDecode(jsonEncode(bundle.request.toJson())) as Map;
    final creatorKey = request['creatorVaultKey'] as Map;
    vault = {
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
    migration = _Migration();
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
    final agentSign = vectors.ed25519SeedKeypair(
      seed: core.randomBytes(length: 32),
    );
    agentPrivateKey = xwing.generateSeed();
    Map<String, Object?> agent(String id, String status) => {
      'agentId': id,
      'agentName': 'Fictional Agent',
      'recipientKeyVersion': 1,
      'status': status,
      'publicKey': base64.encode(xwing.publicKeyFromSeed(agentPrivateKey)),
      'keySuiteId': 'palladin-xwing-v1',
      'ed25519PublicKey': base64.encode(agentSign.publicKey),
      'agentSigningKey': {
        'signatureSuiteId': SignatureSuiteIds.ed25519,
        'keyKind': SigningKeyKinds.agentSigning,
        'keyVersion': 1,
        'publicKey': VaultProtocolBytes.base64UrlEncode(agentSign.publicKey),
      },
      'manifestRevision': null,
    };
    agents = [
      agent(_pendingAgentId, 'pending'),
      agent(_currentAgentId, 'current'),
    ];
  });

  AgentDiscoveryReconciler reconciler(
    _Backend backend, {
    String? organizationId = _organizationId,
    void Function()? afterMaterial,
  }) {
    return AgentDiscoveryReconciler(
      vaults: VaultRemoteDatasource(backend.dio),
      discovery: AgentDiscoveryRemoteDatasource(backend.dio),
      vaultCrypto: VaultCryptoService(),
      crypto: _Crypto(afterMaterial: afterMaterial),
      signingKeyMigration: migration,
      organizationId: () async => organizationId,
    );
  }

  test('provisions only pending Agents with material they can open', () async {
    final backend = _Backend(vault: vault, agents: agents);

    expect(
      await reconciler(backend).reconcile(
        testSessionMemberKeyFrom(
          memberPrivateKey,
          organizationId: _organizationId,
        ),
      ),
      isTrue,
    );

    expect(backend.uploads, hasLength(1));
    final upload = backend.uploads.single;
    expect(upload['agentId'], _pendingAgentId);
    expect(
      backend.requests.last,
      'PUT /api/vaults/$_vaultId/discovery/agents/$_pendingAgentId',
    );
    final envelope = upload['envelope'] as Map<String, Object?>;
    final wrapped = envelope['wrappedVdk']! as Map<String, Object?>;
    final descriptor = wrapped['descriptor']! as Map<String, Object?>;
    final epoch = vault['currentKeyEpoch'] as Map;
    final vdk = await RecipientKeyWrapper().open(
      kind: 'vault-discovery-key',
      wrapped: VaultProtocolBytes.base64UrlDecode(
        wrapped['encodedSealedKeyPackage']! as String,
      ),
      context: WrapperContext(
        suiteId: WrapperSuite.xwingV1,
        purpose: WrapperPurpose.agentVdk,
        scope: EnvelopeScope(
          organizationId: EnvelopeId.parse(_organizationId),
          vaultId: EnvelopeId.parse(_vaultId),
          agentId: EnvelopeId.parse(_pendingAgentId),
        ),
        resourceRevision: epoch['vdkVersion'] as int,
        wrappedKeyVersion: epoch['vdkVersion'] as int,
        recipientKeyVersion: 1,
        recipientFingerprint: VaultProtocolBytes.base64UrlDecode(
          descriptor['recipientFingerprint']! as String,
        ),
      ),
      recipientSecretKey: testMemberPrivateKeyFrom(agentPrivateKey),
    );
    expect(vdk.matches(other: bundle.vaultDiscoveryKey), isTrue);
    vdk.dispose();

    final manifest = Map<String, Object?>.of(
      upload['manifest'] as Map<String, Object?>,
    );
    final signature = manifest.remove('signature')! as String;
    final request = bundle.request.toJson();
    final suites = SignatureSuiteService();
    final publication = vaultSigningPublication(
      request['vaultManifestSigningPublicKey'],
      suites,
    );
    expect(manifest['signatureSuiteId'], SignatureSuiteIds.ed25519MlDsa65);
    expect(manifest['vaultSigningPublicKey'], publication.publicKey);
    suites.verify(
      pinned: PinnedSigningKey(
        signatureSuiteId: publication.signatureSuiteId,
        keyKind: publication.keyKind,
        keyVersion: publication.keyVersion,
        fingerprint: manifest['vaultSigningKeyFingerprint']! as String,
      ),
      publication: publication,
      envelope: SignatureEnvelope(
        signatureSuiteId: publication.signatureSuiteId,
        signature: signature,
      ),
      context: VaultSignatureContexts.manifest,
      message: vaultSignatureInput(VaultSignatureContexts.manifest, manifest),
    );
  });

  test('the signing key is made hybrid before anything is signed', () async {
    final backend = _Backend(vault: vault, agents: agents);

    expect(
      await reconciler(backend).reconcile(
        testSessionMemberKeyFrom(
          memberPrivateKey,
          organizationId: _organizationId,
        ),
      ),
      isTrue,
    );

    verify(
      () => migration.requireHybridSigningKey(
        organizationId: _organizationId,
        vaultId: _vaultId,
        memberPrivateKey: any(named: 'memberPrivateKey'),
        vault: any(named: 'vault'),
      ),
    ).called(1);
  });

  test('a failed signing key migration defers provisioning', () async {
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
    final backend = _Backend(vault: vault, agents: agents);

    expect(
      await reconciler(backend).reconcile(
        testSessionMemberKeyFrom(
          memberPrivateKey,
          organizationId: _organizationId,
        ),
      ),
      isFalse,
    );
    expect(backend.uploads, isEmpty);
  });

  test('an Agent still on the read-only suite is left for migration', () async {
    final backend = _Backend(
      vault: vault,
      agents: [
        {
          ...agents.first,
          'publicKey': base64.encode(Uint8List(32)..fillRange(0, 32, 7)),
          'keySuiteId': 'palladin-x25519-sealed-box-v1',
        },
      ],
    );

    expect(
      await reconciler(backend).reconcile(
        testSessionMemberKeyFrom(
          memberPrivateKey,
          organizationId: _organizationId,
        ),
      ),
      isTrue,
    );
    expect(backend.uploads, isEmpty);
  });

  test('the upload carries a session guard that a lock revokes', () async {
    final backend = _Backend(vault: vault, agents: agents);
    final subject = reconciler(backend);

    expect(
      await subject.reconcile(
        testSessionMemberKeyFrom(
          memberPrivateKey,
          organizationId: _organizationId,
        ),
      ),
      isTrue,
    );
    final guard = backend.uploadGuards.single;
    expect(guard(), isTrue);
    subject.suspend();
    expect(guard(), isFalse);
  });

  test('a lock while material is built prevents the upload', () async {
    late AgentDiscoveryReconciler subject;
    final backend = _Backend(vault: vault, agents: agents);
    subject = reconciler(backend, afterMaterial: () => subject.suspend());

    expect(
      await subject.reconcile(
        testSessionMemberKeyFrom(
          memberPrivateKey,
          organizationId: _organizationId,
        ),
      ),
      isFalse,
    );

    expect(backend.uploads, isEmpty);
    expect(backend.requests.where((r) => r.startsWith('PUT')), isEmpty);
  });

  test('a call queued behind a pass is abandoned by a lock', () async {
    final gate = Completer<void>();
    var first = true;
    final backend = _Backend(
      vault: vault,
      agents: agents,
      onDiscoveryList: () async {
        if (!first) return;
        first = false;
        await gate.future;
      },
    );
    final subject = reconciler(backend);

    final running = subject.reconcile(
      testSessionMemberKeyFrom(
        memberPrivateKey,
        organizationId: _organizationId,
      ),
    );
    await pumpEventQueue();
    final queued = subject.reconcile(
      testSessionMemberKeyFrom(
        memberPrivateKey,
        organizationId: _organizationId,
      ),
    );
    await pumpEventQueue();
    subject.suspend();
    gate.complete();

    expect(await running, isFalse);
    expect(await queued, isFalse);
    expect(backend.requests.where((r) => r == 'GET /api/vaults'), hasLength(1));
    expect(backend.uploads, isEmpty);
  });

  test(
    'nothing starts while suspended; the resume repair provisions',
    () async {
      final backend = _Backend(vault: vault, agents: agents);
      final subject = reconciler(backend)..suspend();

      // An approval finishing in background must not open keys or upload.
      expect(
        await subject.reconcile(
          testSessionMemberKeyFrom(
            memberPrivateKey,
            organizationId: _organizationId,
          ),
        ),
        isFalse,
      );
      expect(backend.requests, isEmpty);

      subject.resume();
      expect(
        await subject.reconcile(
          testSessionMemberKeyFrom(
            memberPrivateKey,
            organizationId: _organizationId,
          ),
        ),
        isTrue,
      );
      expect(backend.uploads, hasLength(1));
    },
  );

  test('a Vault from another organization is never provisioned', () async {
    final backend = _Backend(vault: vault, agents: agents);

    final result =
        await reconciler(
          backend,
          organizationId: '5ab1d7f8-6b82-4da4-9f4a-5b6c7d8e9fa0',
        ).reconcile(
          testSessionMemberKeyFrom(
            memberPrivateKey,
            organizationId: _organizationId,
          ),
        );

    expect(result, isFalse);
    expect(backend.uploads, isEmpty);
  });

  test('Vault keys stay closed when every Agent is current', () async {
    final backend = _Backend(
      vault: vault,
      agents: [
        for (final agent in agents) {...agent, 'status': 'current'},
      ],
    );

    expect(
      await reconciler(backend).reconcile(
        testSessionMemberKeyFrom(
          memberPrivateKey,
          organizationId: _organizationId,
        ),
      ),
      isTrue,
    );

    expect(backend.requests, isNot(contains('GET /api/vaults/$_vaultId')));
    expect(backend.uploads, isEmpty);
  });

  test('cancellation stops the pass before Vault keys are opened', () async {
    late AgentDiscoveryReconciler subject;
    final backend = _Backend(
      vault: vault,
      agents: agents,
      onDiscoveryList: () => subject.suspend(),
    );
    subject = reconciler(backend);

    expect(
      await subject.reconcile(
        testSessionMemberKeyFrom(
          memberPrivateKey,
          organizationId: _organizationId,
        ),
      ),
      isFalse,
    );

    expect(backend.requests, isNot(contains('GET /api/vaults/$_vaultId')));
    expect(backend.uploads, isEmpty);
  });

  test('without a session organization nothing is requested', () async {
    final backend = _Backend(vault: vault, agents: agents);

    expect(
      await reconciler(backend, organizationId: null).reconcile(
        testSessionMemberKeyFrom(
          memberPrivateKey,
          organizationId: _organizationId,
        ),
      ),
      isFalse,
    );
    expect(backend.requests, isEmpty);
  });
}

/// Real crypto with an optional hook right after Discovery material exists.
final class _Crypto extends VaultRotationCryptoService {
  _Crypto({this.afterMaterial})
    : super(envelopes: VaultProtocolEnvelopeService());

  final void Function()? afterMaterial;

  @override
  Future<Map<String, Object?>> createAgentDiscoveryMaterial({
    required AgentDiscoveryProvisioning agent,
    required String organizationId,
    required String vaultId,
    required int vdkVersion,
    required int agentMessageKeyVersion,
    required core.SecretKeyHandle vdk,
    required WrapperSuite agentMessageKeySuite,
    required core.SecretKeyHandle agentMessagePrivateKey,
    required VaultSigner signer,
    DateTime? now,
  }) async {
    final material = await super.createAgentDiscoveryMaterial(
      agent: agent,
      organizationId: organizationId,
      vaultId: vaultId,
      vdkVersion: vdkVersion,
      agentMessageKeyVersion: agentMessageKeyVersion,
      vdk: vdk,
      agentMessageKeySuite: agentMessageKeySuite,
      agentMessagePrivateKey: agentMessagePrivateKey,
      signer: signer,
      now: now,
    );
    afterMaterial?.call();
    return material;
  }
}
