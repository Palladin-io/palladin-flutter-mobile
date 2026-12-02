import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/x25519_key_wrapper.dart';
import 'package:mobile_palladin/features/vault/data/models/agent_discovery_provisioning.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:sodium/sodium_sumo.dart' as sodium_ffi;

/// Vectors produced by the web client's `createAgentDiscoveryMaterial`; the
/// sealed box is random, so parity is proven on the web's own sealed package.
final _vectors =
    jsonDecode(
          File(
            'test/fixtures/agent_discovery/web_material_vectors.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

void main() {
  late sodium_ffi.SodiumSumo? sodium;
  late VaultRotationCryptoService service;

  setUpAll(() async {
    final library = Platform.environment['PALLADIN_LIBSODIUM_PATH'];
    try {
      sodium = await sodium_ffi.SodiumSumoInit.init(
        () => DynamicLibrary.open(library ?? 'libsodium.so'),
      );
    } catch (_) {
      sodium = null;
    }
    final loaded = sodium;
    if (loaded == null) return;
    service = VaultRotationCryptoService(
      sodiumLoader: () async => loaded,
      envelopes: VaultProtocolEnvelopeService(sodiumLoader: () async => loaded),
      signatures: VaultProtocolSignatureService(
        sodiumLoader: () async => loaded,
      ),
    );
  });

  bool skipped() {
    if (sodium != null) return false;
    markTestSkipped('libsodium is unavailable on this test host');
    return true;
  }

  for (final raw in _vectors['cases'] as List) {
    final vector = raw as Map<String, dynamic>;
    final input = vector['input'] as Map<String, dynamic>;
    final versions = input['versions'] as Map<String, dynamic>;
    final scope = input['scope'] as Map<String, dynamic>;
    final web = vector['material'] as Map<String, dynamic>;
    final agent = AgentDiscoveryProvisioning.fromJson({
      ...(input['agent'] as Map<String, dynamic>),
      'status': 'pending',
    });
    Uint8List bytes(String key) =>
        Uint8List.fromList(base64.decode(input[key] as String));

    test('${vector['name']}: matches web material byte for byte', () async {
      if (skipped()) return;
      final wrapped = VaultProtocolBytes.base64UrlDecode(
        ((web['envelope'] as Map)['wrappedVdk']
                as Map)['encodedSealedKeyPackage']
            as String,
      );
      final material = await service.buildAgentDiscoveryMaterial(
        agent: agent,
        organizationId: scope['organizationId'] as String,
        vaultId: scope['vaultId'] as String,
        vdkVersion: versions['vdkVersion'] as int,
        agentMessageKeyVersion: versions['agentMessageKeyVersion'] as int,
        manifestSigningKeyVersion: versions['manifestSigningKeyVersion'] as int,
        wrappedVdk: wrapped,
        agentMessagePrivateKey: bytes('agentMessagePrivateKey'),
        manifestSigningPrivateKey: bytes('manifestSigningPrivateKey'),
        now: DateTime.parse(input['now'] as String),
      );

      // Ed25519 is deterministic: equal JSON includes an identical signature
      // over identical canonical manifest bytes.
      expect(jsonDecode(jsonEncode(material)), web);
    });

    test('${vector['name']}: fresh material opens and verifies', () async {
      if (skipped()) return;
      final material = await service.createAgentDiscoveryMaterial(
        agent: agent,
        organizationId: scope['organizationId'] as String,
        vaultId: scope['vaultId'] as String,
        vdkVersion: versions['vdkVersion'] as int,
        agentMessageKeyVersion: versions['agentMessageKeyVersion'] as int,
        manifestSigningKeyVersion: versions['manifestSigningKeyVersion'] as int,
        vdk: bytes('vdk'),
        agentMessagePrivateKey: bytes('agentMessagePrivateKey'),
        manifestSigningPrivateKey: bytes('manifestSigningPrivateKey'),
        now: DateTime.parse(input['now'] as String),
      );
      final envelope = material['envelope']! as Map<String, Object?>;
      final wrappedVdk = envelope['wrappedVdk']! as Map<String, Object?>;
      final descriptor = wrappedVdk['descriptor']! as Map<String, Object?>;
      final webEnvelope = web['envelope'] as Map<String, dynamic>;
      expect(
        descriptor,
        (webEnvelope['wrappedVdk'] as Map<String, dynamic>)['descriptor'],
      );

      final opened =
          await X25519SealedBoxKeyWrapper(
            sodiumLoader: () async => sodium!,
          ).open(
            wrapped: VaultProtocolBytes.base64UrlDecode(
              wrappedVdk['encodedSealedKeyPackage']! as String,
            ),
            context: WrapperContext(
              purpose: WrapperPurpose.agentVdk,
              scope: EnvelopeScope(
                organizationId: EnvelopeId.parse(
                  scope['organizationId'] as String,
                ),
                vaultId: EnvelopeId.parse(scope['vaultId'] as String),
                agentId: EnvelopeId.parse(agent.agentId),
              ),
              resourceRevision: versions['vdkVersion'] as int,
              wrappedKeyVersion: versions['vdkVersion'] as int,
              recipientKeyVersion: agent.recipientKeyVersion,
              recipientFingerprint: VaultProtocolBytes.base64UrlDecode(
                descriptor['recipientFingerprint']! as String,
              ),
            ),
            recipientSecretKey: Uint8List.fromList(
              base64.decode(vector['agentX25519PrivateKey'] as String),
            ),
          );
      expect(opened, bytes('vdk'));

      final manifest = Map<String, Object?>.of(
        material['manifest']! as Map<String, Object?>,
      );
      final signature = manifest.remove('signature')! as String;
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
      expect(
        manifest['manifestRevision'],
        (web['manifest'] as Map)['manifestRevision'],
      );
    });
  }

  test('rejects a 64-byte signing key that does not match its seed', () async {
    if (skipped()) return;
    expect(_vectors['webRejectsSeedMismatch'], isTrue);
    final vector = (_vectors['cases'] as List).last as Map<String, dynamic>;
    final input = vector['input'] as Map<String, dynamic>;
    final signing = Uint8List.fromList(
      base64.decode(input['manifestSigningPrivateKey'] as String),
    );
    expect(signing, hasLength(64));
    signing[40] ^= 1;
    await expectLater(
      service.createAgentDiscoveryMaterial(
        agent: AgentDiscoveryProvisioning.fromJson({
          ...(input['agent'] as Map<String, dynamic>),
          'status': 'pending',
        }),
        organizationId: (input['scope'] as Map)['organizationId'] as String,
        vaultId: (input['scope'] as Map)['vaultId'] as String,
        vdkVersion: 7,
        agentMessageKeyVersion: 5,
        manifestSigningKeyVersion: 4,
        vdk: Uint8List.fromList(base64.decode(input['vdk'] as String)),
        agentMessagePrivateKey: Uint8List.fromList(
          base64.decode(input['agentMessagePrivateKey'] as String),
        ),
        manifestSigningPrivateKey: signing,
      ),
      throwsFormatException,
    );
  });

  test('rejects key material of the wrong length', () async {
    if (skipped()) return;
    final vector = (_vectors['cases'] as List).first as Map<String, dynamic>;
    final input = vector['input'] as Map<String, dynamic>;
    await expectLater(
      service.createAgentDiscoveryMaterial(
        agent: AgentDiscoveryProvisioning.fromJson({
          ...(input['agent'] as Map<String, dynamic>),
          'status': 'pending',
        }),
        organizationId: (input['scope'] as Map)['organizationId'] as String,
        vaultId: (input['scope'] as Map)['vaultId'] as String,
        vdkVersion: 7,
        agentMessageKeyVersion: 5,
        manifestSigningKeyVersion: 4,
        vdk: Uint8List(31),
        agentMessagePrivateKey: Uint8List(32),
        manifestSigningPrivateKey: Uint8List(32),
      ),
      throwsFormatException,
    );
  });
}
