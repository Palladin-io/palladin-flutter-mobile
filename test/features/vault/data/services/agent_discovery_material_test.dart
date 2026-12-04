import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_suite.dart';
import 'package:mobile_palladin/core/crypto/kem/xwing.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart';
import 'package:mobile_palladin/features/vault/data/models/agent_discovery_provisioning.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_rotation_models.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:sodium/sodium_sumo.dart' as sodium_ffi;
import 'package:sodium/sodium_sumo.dart' show SecureKey;

/// Legacy-suite vectors produced by the web client's
/// `createAgentDiscoveryMaterial` before X-Wing; the sealed box is random, so
/// parity is proven on the web's own sealed package.
final _vectors =
    jsonDecode(
          File(
            'test/fixtures/agent_discovery/web_material_vectors.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

const _organizationId = '0b6f0e2a-1c3d-4e5f-8a9b-0c1d2e3f4a5b';
const _vaultId = '1c7a1f3b-2d4e-4f60-9b0c-1d2e3f4a5b6c';
const _agentId = '2d8b2a4c-3e5f-4a71-8c1d-2e3f4a5b6c7d';

/// key-wrapper/v1 omits absent descriptor fields where the pre-X-Wing web
/// client wrote JSON null.
Object? _withoutNulls(Object? value) => switch (value) {
  Map() => {
    for (final entry in value.entries)
      if (entry.value != null) entry.key: _withoutNulls(entry.value),
  },
  List() => value.map(_withoutNulls).toList(),
  _ => value,
};

void main() {
  late sodium_ffi.SodiumSumo sodium;
  late VaultRotationCryptoService service;

  setUpAll(() async {
    sodium = await sodium_ffi.SodiumSumoInit.init();
    service = VaultRotationCryptoService(
      sodiumLoader: () async => sodium,
      envelopes: VaultProtocolEnvelopeService(sodiumLoader: () async => sodium),
      signatures: VaultProtocolSignatureService(
        sodiumLoader: () async => sodium,
      ),
    );
  });

  Uint8List decode(Map<String, dynamic> input, String key) =>
      Uint8List.fromList(base64.decode(input[key] as String));

  RotationAgentRecipient legacyAgent(Map<String, dynamic> input) {
    final agent = input['agent'] as Map<String, dynamic>;
    return RotationAgentRecipient(
      agentId: agent['agentId'] as String,
      publicKey: agent['x25519PublicKey'] as String,
      keySuite: WrapperSuite.x25519SealedBoxV1,
      ed25519PublicKey: agent['ed25519PublicKey'] as String,
      recipientKeyVersion: agent['recipientKeyVersion'] as int,
      manifestRevision: agent['manifestRevision'] as String?,
    );
  }

  for (final raw in _vectors['cases'] as List) {
    final vector = raw as Map<String, dynamic>;
    final input = vector['input'] as Map<String, dynamic>;
    final versions = input['versions'] as Map<String, dynamic>;
    final web = vector['material'] as Map<String, dynamic>;

    test('${vector['name']}: legacy suite matches web material', () async {
      final wrapped = VaultProtocolBytes.base64UrlDecode(
        ((web['envelope'] as Map)['wrappedVdk']
                as Map)['encodedSealedKeyPackage']
            as String,
      );
      final material = await service.buildAgentDiscoveryMaterial(
        agent: legacyAgent(input),
        organizationId: _organizationId,
        vaultId: _vaultId,
        vdkVersion: versions['vdkVersion'] as int,
        agentMessageKeyVersion: versions['agentMessageKeyVersion'] as int,
        manifestSigningKeyVersion: versions['manifestSigningKeyVersion'] as int,
        wrappedVdk: wrapped,
        agentMessageKeySuite: WrapperSuite.x25519SealedBoxV1,
        agentMessagePrivateKey: decode(input, 'agentMessagePrivateKey'),
        manifestSigningPrivateKey: decode(input, 'manifestSigningPrivateKey'),
        now: DateTime.parse(input['now'] as String),
      );

      // Ed25519 is deterministic: equal JSON includes an identical signature
      // over identical canonical manifest bytes.
      expect(jsonDecode(jsonEncode(material)), _withoutNulls(web));
    });
  }

  group('fresh material', () {
    final input =
        ((_vectors['cases'] as List).last as Map<String, dynamic>)['input']
            as Map<String, dynamic>;
    late Uint8List agentSeed;
    late Uint8List agentPublicKey;
    late Uint8List messageSeed;

    setUp(() {
      final xwing = XWing(sodium);
      agentSeed = xwing.generateSeed();
      agentPublicKey = xwing.publicKeyFromSeed(agentSeed);
      messageSeed = xwing.generateSeed();
    });

    AgentDiscoveryProvisioning agent({
      String suite = 'palladin-xwing-v1',
      Uint8List? publicKey,
    }) => AgentDiscoveryProvisioning.fromJson({
      ...(input['agent'] as Map<String, dynamic>),
      'publicKey': base64.encode(publicKey ?? agentPublicKey),
      'keySuiteId': suite,
      'status': 'pending',
    });

    Future<Map<String, Object?>> create({
      AgentDiscoveryProvisioning? recipient,
      WrapperSuite messageSuite = WrapperSuite.xwingV1,
      Uint8List? messageKey,
      Uint8List? vdk,
      Uint8List? signingKey,
    }) => service.createAgentDiscoveryMaterial(
      agent: recipient ?? agent(),
      organizationId: _organizationId,
      vaultId: _vaultId,
      vdkVersion: 7,
      agentMessageKeyVersion: 5,
      manifestSigningKeyVersion: 4,
      vdk: vdk ?? decode(input, 'vdk'),
      agentMessageKeySuite: messageSuite,
      agentMessagePrivateKey: messageKey ?? messageSeed,
      manifestSigningPrivateKey:
          signingKey ?? decode(input, 'manifestSigningPrivateKey'),
    );

    test(
      'seals to the Agent X-Wing key and names the message-key suite',
      () async {
        final material = await create();

        final envelope = material['envelope']! as Map<String, Object?>;
        final wrappedVdk = envelope['wrappedVdk']! as Map<String, Object?>;
        final descriptor = wrappedVdk['descriptor']! as Map<String, Object?>;
        expect(descriptor['wrapperSuiteId'], 'palladin-xwing-v1');
        expect(descriptor.containsKey('memberKeyGeneration'), isFalse);
        expect(descriptor.containsKey('parentDescriptorHash'), isFalse);
        expect(descriptor['scope'], {
          'organizationId': _organizationId,
          'vaultId': _vaultId,
          'agentId': _agentId,
        });
        final fingerprint = recipientFingerprint(
          WrapperSuite.xwingV1,
          RecipientKeyKind.agentEncryption.id,
          agentPublicKey,
        );
        final opened =
            await RecipientKeyWrapper(sodiumLoader: () async => sodium).open(
              wrapped: VaultProtocolBytes.base64UrlDecode(
                wrappedVdk['encodedSealedKeyPackage']! as String,
              ),
              context: WrapperContext(
                suiteId: WrapperSuite.xwingV1,
                purpose: WrapperPurpose.agentVdk,
                scope: EnvelopeScope(
                  organizationId: EnvelopeId.parse(_organizationId),
                  vaultId: EnvelopeId.parse(_vaultId),
                  agentId: EnvelopeId.parse(_agentId),
                ),
                resourceRevision: 7,
                wrappedKeyVersion: 7,
                recipientKeyVersion: 3,
                recipientFingerprint: fingerprint,
              ),
              recipientSecretKey: agentSeed,
            );
        expect(opened, decode(input, 'vdk'));

        final manifest = Map<String, Object?>.of(
          material['manifest']! as Map<String, Object?>,
        );
        expect(manifest['wrapperSuiteId'], 'palladin-xwing-v1');
        expect(manifest['vaultAgentMessageKeySuiteId'], 'palladin-xwing-v1');
        expect(
          manifest['agentX25519Fingerprint'],
          VaultProtocolBytes.base64UrlEncode(fingerprint),
        );
        expect(
          manifest['vaultAgentMessagePublicKey'],
          VaultProtocolBytes.base64UrlEncode(
            XWing(sodium).publicKeyFromSeed(messageSeed),
          ),
        );
        expect(manifest['manifestRevision'], '42');
        final signature = manifest.remove('signature')! as String;
        expect(
          await VaultProtocolSignatureService(
            sodiumLoader: () async => sodium,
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
      },
    );

    test('an Agent on the read-only suite awaits key migration', () async {
      await expectLater(
        create(
          recipient: agent(
            suite: 'palladin-x25519-sealed-box-v1',
            publicKey: Uint8List(32)..fillRange(0, 32, 7),
          ),
        ),
        throwsA(isA<KeyMigrationPendingException>()),
      );
    });

    test(
      'a Vault message key on the read-only suite awaits rotation',
      () async {
        await expectLater(
          create(
            messageSuite: WrapperSuite.x25519SealedBoxV1,
            messageKey: decode(input, 'agentMessagePrivateKey'),
          ),
          throwsA(isA<KeyMigrationPendingException>()),
        );
      },
    );

    test('an Agent key that does not fit its suite is rejected', () async {
      await expectLater(
        create(recipient: agent(publicKey: Uint8List(32))),
        throwsFormatException,
      );
    });

    test(
      'rejects a 64-byte signing key that does not match its seed',
      () async {
        expect(_vectors['webRejectsSeedMismatch'], isTrue);
        final signing = decode(input, 'manifestSigningPrivateKey');
        expect(signing, hasLength(64));
        signing[40] ^= 1;
        await expectLater(create(signingKey: signing), throwsFormatException);
      },
    );

    test('rejects key material of the wrong length', () async {
      await expectLater(create(vdk: Uint8List(31)), throwsFormatException);
      await expectLater(
        create(messageKey: Uint8List(31)),
        throwsFormatException,
      );
    });
  });

  group('canonical manifest signing key opener', () {
    Map<String, dynamic> envelope() => {
      'descriptor': {
        'protocolVersion': 2,
        'cryptoSuiteId': 'palladin-vault-xchacha-v1',
        'purpose': 'vaultManifestSigningPrivateKey',
        'scope': {
          'organizationId': _organizationId,
          'vaultId': _vaultId,
          'entryId': null,
          'grantOrRequestId': null,
          'agentId': null,
          'memberId': null,
        },
        'resourceRevision': '1',
        'keyVersion': 4,
        'memberKeyGeneration': 1,
        'binding': {'wrappingVaultKeyVersion': 1},
      },
      'encodedSuitePayload': VaultProtocolBytes.base64UrlEncode(Uint8List(40)),
    };

    Future<Uint8List> open(_FixedSuite suite) =>
        VaultRotationCryptoService(
          sodiumLoader: () async => sodium,
          cryptoSuites: CryptoSuiteRegistry(suites: [suite]),
        ).openCanonicalManifestSigningPrivateKey(
          envelope(),
          Uint8List(32),
          expectedKeyVersion: 4,
        );

    Uint8List expandedKey() {
      final pair = sodium.crypto.sign.seedKeyPair(
        SecureKey.fromList(sodium, Uint8List(32)..fillRange(0, 32, 0x33)),
      );
      try {
        return pair.secretKey.extractBytes();
      } finally {
        pair.secretKey.dispose();
      }
    }

    test('opens a matching 64-byte key to its seed and wipes it', () async {
      final suite = _FixedSuite(expandedKey());
      final opened = await open(suite);
      expect(opened, Uint8List(32)..fillRange(0, 32, 0x33));
      expect(suite.lastResult!.every((byte) => byte == 0), isTrue);
    });

    test(
      'rejects a tampered 64-byte key for every consumer and wipes it',
      () async {
        final tampered = expandedKey()..[40] ^= 1;
        final suite = _FixedSuite(tampered);
        await expectLater(open(suite), throwsFormatException);
        expect(suite.lastResult, isNotNull);
        expect(suite.lastResult!.every((byte) => byte == 0), isTrue);
      },
    );
  });
}

/// Opens every envelope to a fixed plaintext and keeps the returned buffer so
/// a test can observe that a rejected key is wiped.
final class _FixedSuite implements ClientEnvelopeSuite {
  _FixedSuite(this.result);

  final Uint8List result;
  Uint8List? lastResult;

  @override
  CryptoSuiteId get id => CryptoSuiteId.palladinVaultXChaChaV1;

  @override
  Future<Uint8List> open({
    required EnvelopeDescriptor descriptor,
    required Uint8List rootKey,
    required EncodedSuitePayload payload,
  }) async => lastResult = Uint8List.fromList(result);

  @override
  Future<EncodedSuitePayload> seal({
    required EnvelopeDescriptor descriptor,
    required Uint8List rootKey,
    required Uint8List plaintext,
    Uint8List? nonce,
  }) => throw UnimplementedError();
}
