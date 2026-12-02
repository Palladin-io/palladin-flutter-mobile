import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/sodium_provider.dart';
import 'package:mobile_palladin/core/crypto/x25519_key_wrapper.dart';
import 'package:mobile_palladin/features/vault/data/datasources/agent_discovery_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_discovery_reconciler.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:sodium/sodium_sumo.dart' as sodium_ffi;

const _organizationId = '0b6f0e2a-1c3d-4e5f-8a9b-0c1d2e3f4a5b';
const _memberId = '3e9c3b5d-4f60-4b82-9d2e-3f4a5b6c7d8e';
const _vaultId = '1c7a1f3b-2d4e-4f60-9b0c-1d2e3f4a5b6c';
const _pendingAgentId = '2d8b2a4c-3e5f-4a71-8c1d-2e3f4a5b6c7d';
const _currentAgentId = '4fa0c6e7-5a71-4c93-8e3f-4a5b6c7d8e9f';

/// In-memory backend for one Vault: records every request and the uploaded
/// Discovery material.
class _Backend {
  _Backend({required this.vault, required this.agents, this.onDiscoveryList});

  final Map<String, dynamic> vault;
  final List<Map<String, Object?>> agents;
  final void Function()? onDiscoveryList;
  final requests = <String>[];
  final uploads = <Map<String, dynamic>>[];

  late final Dio dio = Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add('${options.method} ${options.path}');
          Object? data;
          if (options.method == 'GET' && options.path == '/api/vaults') {
            data = {
              'vaults': [_summary(vault)],
              'total': 1,
            };
          } else if (options.path == '/api/vaults/$_vaultId/discovery/agents') {
            onDiscoveryList?.call();
            data = {'items': agents, 'nextAfterId': null};
          } else if (options.path == '/api/vaults/$_vaultId') {
            data = vault;
          } else if (options.method == 'PUT') {
            uploads.add(Map<String, dynamic>.from(options.data as Map));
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
  sodium_ffi.SodiumSumo? sodium;

  setUpAll(() async {
    try {
      sodium = await sodium_ffi.SodiumSumoInit.init(
        () => DynamicLibrary.open(
          Platform.environment['PALLADIN_LIBSODIUM_PATH'] ?? 'libsodium.so',
        ),
      );
      SodiumProvider.debugOverride = sodium;
    } catch (_) {
      sodium = null;
    }
  });
  tearDownAll(() => SodiumProvider.debugOverride = null);

  bool skipped() {
    if (sodium != null) return false;
    markTestSkipped('libsodium is unavailable on this test host');
    return true;
  }

  late Uint8List memberPrivateKey;
  late CreatedVaultBundle bundle;
  late Map<String, dynamic> vault;
  late Uint8List agentPrivateKey;
  late List<Map<String, Object?>> agents;

  setUp(() async {
    final loaded = sodium;
    if (loaded == null) return;
    final member = loaded.crypto.box.keyPair();
    memberPrivateKey = member.secretKey.extractBytes();
    bundle = await VaultCryptoService(sodiumLoader: () async => loaded)
        .createVaultBundle(
          organizationId: _organizationId,
          memberId: _memberId,
          memberKeyVersion: 1,
          vaultId: _vaultId,
          memberPrivateKey: memberPrivateKey,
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
      'memberVaultMetadata': request['memberVaultMetadata'],
      'memberVaultKey': creatorKey,
      'currentKeyEpoch': request['currentKeyEpoch'],
      'discoveryKey': request['discoveryKey'],
      'vaultPrivateKeys': request['vaultPrivateKeys'],
    };
    final agentBox = loaded.crypto.box.keyPair();
    final agentSign = loaded.crypto.sign.keyPair();
    agentPrivateKey = agentBox.secretKey.extractBytes();
    Map<String, Object?> agent(String id, String status) => {
      'agentId': id,
      'agentName': 'Fictional Agent',
      'recipientKeyVersion': 1,
      'status': status,
      'x25519PublicKey': base64.encode(agentBox.publicKey),
      'ed25519PublicKey': base64.encode(agentSign.publicKey),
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
  }) {
    final loaded = sodium!;
    return AgentDiscoveryReconciler(
      vaults: VaultRemoteDatasource(backend.dio),
      discovery: AgentDiscoveryRemoteDatasource(backend.dio),
      vaultCrypto: VaultCryptoService(sodiumLoader: () async => loaded),
      crypto: VaultRotationCryptoService(
        sodiumLoader: () async => loaded,
        envelopes: VaultProtocolEnvelopeService(
          sodiumLoader: () async => loaded,
        ),
        signatures: VaultProtocolSignatureService(
          sodiumLoader: () async => loaded,
        ),
      ),
      organizationId: () async => organizationId,
    );
  }

  test('provisions only pending Agents with material they can open', () async {
    if (skipped()) return;
    final backend = _Backend(vault: vault, agents: agents);

    expect(await reconciler(backend).reconcile(memberPrivateKey), isTrue);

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
    final vdk =
        await X25519SealedBoxKeyWrapper(sodiumLoader: () async => sodium!).open(
          wrapped: VaultProtocolBytes.base64UrlDecode(
            wrapped['encodedSealedKeyPackage']! as String,
          ),
          context: WrapperContext(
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
          recipientSecretKey: agentPrivateKey,
        );
    expect(vdk, bundle.vaultDiscoveryKey);

    final manifest = Map<String, Object?>.of(
      upload['manifest'] as Map<String, Object?>,
    );
    final signature = manifest.remove('signature')! as String;
    final request = bundle.request.toJson();
    final signingKey = request['vaultManifestSigningPublicKey']! as Map;
    expect(manifest['vaultSigningPublicKey'], signingKey['encodedPublicKey']);
    expect(
      await VaultProtocolSignatureService(
        sodiumLoader: () async => sodium!,
      ).verify(
        domainPrefix: 'PLDNV2SIG:VAULT-MANIFEST:',
        unsignedObject: manifest,
        signature: signature,
        publicKey: VaultProtocolBytes.base64UrlDecode(
          manifest['vaultSigningPublicKey']! as String,
        ),
      ),
      isTrue,
    );
  });

  test('a Vault from another organization is never provisioned', () async {
    if (skipped()) return;
    final backend = _Backend(vault: vault, agents: agents);

    final result = await reconciler(
      backend,
      organizationId: '5ab1d7f8-6b82-4da4-9f4a-5b6c7d8e9fa0',
    ).reconcile(memberPrivateKey);

    expect(result, isFalse);
    expect(backend.uploads, isEmpty);
  });

  test('Vault keys stay closed when every Agent is current', () async {
    if (skipped()) return;
    final backend = _Backend(
      vault: vault,
      agents: [
        for (final agent in agents) {...agent, 'status': 'current'},
      ],
    );

    expect(await reconciler(backend).reconcile(memberPrivateKey), isTrue);

    expect(backend.requests, isNot(contains('GET /api/vaults/$_vaultId')));
    expect(backend.uploads, isEmpty);
  });

  test('cancellation stops the pass before Vault keys are opened', () async {
    if (skipped()) return;
    late AgentDiscoveryReconciler subject;
    final backend = _Backend(
      vault: vault,
      agents: agents,
      onDiscoveryList: () => subject.cancel(),
    );
    subject = reconciler(backend);

    expect(await subject.reconcile(memberPrivateKey), isFalse);

    expect(backend.requests, isNot(contains('GET /api/vaults/$_vaultId')));
    expect(backend.uploads, isEmpty);
  });

  test('without a session organization nothing is requested', () async {
    if (skipped()) return;
    final backend = _Backend(vault: vault, agents: agents);

    expect(
      await reconciler(
        backend,
        organizationId: null,
      ).reconcile(memberPrivateKey),
      isFalse,
    );
    expect(backend.requests, isEmpty);
  });
}
