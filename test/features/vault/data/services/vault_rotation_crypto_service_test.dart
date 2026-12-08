import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_suite.dart';
import 'package:mobile_palladin/core/crypto/kem/xwing.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_aad.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_signing_key.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_rotation_models.dart';
import 'package:sodium/sodium_sumo.dart' as sodium_ffi;

void main() {
  test('opens the canonical Agent-message private-key contract', () async {
    final suite = _RecordingSuite(Uint8List(32));
    final service = VaultRotationCryptoService(
      cryptoSuites: CryptoSuiteRegistry(suites: [suite]),
    );
    final opened = await service.openCanonicalAgentMessagePrivateKey(
      {
        'descriptor': {
          'protocolVersion': 2,
          'cryptoSuiteId': 'palladin-vault-xchacha-v1',
          'purpose': 'vaultAgentMessagePrivateKey',
          'scope': {
            'organizationId': '11111111-1111-4111-8111-111111111111',
            'vaultId': '22222222-2222-4222-8222-222222222222',
            'entryId': null,
            'grantOrRequestId': null,
            'agentId': null,
            'memberId': null,
          },
          'resourceRevision': '1',
          'keyVersion': 3,
          'memberKeyGeneration': 4,
          'binding': {'wrappingVaultKeyVersion': 2},
        },
        'encodedSuitePayload': VaultProtocolBytes.base64UrlEncode(
          Uint8List(40),
        ),
      },
      Uint8List(32),
      expectedKeyVersion: 3,
    );

    expect(opened, hasLength(32));
    expect(suite.descriptor?.purpose, EnvelopePurpose.agentMessagePrivateByVk);
    expect(suite.descriptor?.keyVersion, 3);
    expect(
      (suite.descriptor?.purposeData as WrappingPurposeData)
          .wrappingVaultKeyVersion,
      2,
    );
  });

  test('selects canonical Vault private key from its descriptor', () {
    final message = <String, dynamic>{
      'descriptor': {'purpose': 'vaultAgentMessagePrivateKey', 'keyVersion': 3},
      'encodedSuitePayload': 'opaque',
    };
    final signing = <String, dynamic>{
      'descriptor': {
        'purpose': 'vaultManifestSigningPrivateKey',
        'keyVersion': 3,
      },
      'encodedSuitePayload': 'opaque',
    };

    expect(
      VaultRotationCryptoService.requirePrivateKeyEnvelope(
        envelopes: [message, signing],
        purpose: 'vaultAgentMessagePrivateKey',
        keyVersion: 3,
      ),
      message,
    );
  });

  test('rejects legacy flattened or ambiguous Vault private keys', () {
    expect(
      () => VaultRotationCryptoService.requirePrivateKeyEnvelope(
        envelopes: const [
          {'privateKeyKind': 1, 'privateKeyVersion': 1},
        ],
        purpose: 'vaultAgentMessagePrivateKey',
        keyVersion: 1,
      ),
      throwsFormatException,
    );
    final canonical = {
      'descriptor': {'purpose': 'vaultAgentMessagePrivateKey', 'keyVersion': 1},
    };
    expect(
      () => VaultRotationCryptoService.requirePrivateKeyEnvelope(
        envelopes: [canonical, canonical],
        purpose: 'vaultAgentMessagePrivateKey',
        keyVersion: 1,
      ),
      throwsFormatException,
    );
  });

  test('accepts only the canonical nested Member Vault key contract', () async {
    final service = VaultRotationCryptoService(
      sodiumLoader: () async => throw StateError('sodium-reached'),
    );
    final envelope = <String, dynamic>{
      'wrappedVaultKey': {
        'descriptor': {
          'protocolVersion': 2,
          'purpose': 'memberVaultKey',
          'scope': {
            'organizationId': '11111111-1111-4111-8111-111111111111',
            'vaultId': '22222222-2222-4222-8222-222222222222',
            'memberId': '44444444-4444-4444-8444-444444444444',
          },
          'resourceRevision': '1',
          'wrappedKeyVersion': 4,
          'memberKeyGeneration': 5,
          'recipientKeyKind': 'memberEncryption',
          'recipientKeyVersion': 2,
          'recipientFingerprint': VaultProtocolBytes.base64UrlEncode(
            Uint8List.fromList(List<int>.generate(32, (index) => index + 1)),
          ),
          'wrapperSuiteId': 'palladin-xwing-v1',
        },
        'encodedSealedKeyPackage': VaultProtocolBytes.base64UrlEncode(
          Uint8List(1168),
        ),
      },
    };

    await expectLater(
      service.openMemberVaultKey(envelope, Uint8List(32)),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      service.openMemberVaultKey({
        'sealedVaultKeyPackage': 'legacy',
      }, Uint8List(32)),
      throwsA(isA<EnvelopeException>()),
    );
  });

  test(
    'rejects incomplete Member Vault key descriptors without null crashes',
    () async {
      final service = VaultRotationCryptoService(
        sodiumLoader: () async =>
            throw StateError('sodium must not be reached'),
      );
      final incomplete = <String, dynamic>{
        'wrappedVaultKey': {
          'descriptor': {
            'protocolVersion': 2,
            'purpose': 'memberVaultKey',
            'scope': {
              'organizationId': '11111111-1111-4111-8111-111111111111',
              'vaultId': '22222222-2222-4222-8222-222222222222',
              'memberId': null,
            },
            'resourceRevision': '1',
            'wrappedKeyVersion': 1,
            'memberKeyGeneration': 1,
            'recipientKeyKind': 'memberEncryption',
            'recipientKeyVersion': 1,
            'recipientFingerprint': null,
            'wrapperSuiteId': 'palladin-xwing-v1',
          },
          'encodedSealedKeyPackage': null,
        },
      };

      await expectLater(
        service.openMemberVaultKey(incomplete, Uint8List(32)),
        throwsA(isA<EnvelopeException>()),
      );
    },
  );

  test('rejects Member Vault key outside the fetched Vault epoch', () async {
    final service = VaultRotationCryptoService(
      sodiumLoader: () async => throw StateError('sodium must not be reached'),
    );
    final envelope = <String, dynamic>{
      'wrappedVaultKey': {
        'descriptor': {
          'protocolVersion': 2,
          'purpose': 'memberVaultKey',
          'scope': {
            'organizationId': '11111111-1111-4111-8111-111111111111',
            'vaultId': '22222222-2222-4222-8222-222222222222',
            'memberId': '44444444-4444-4444-8444-444444444444',
          },
          'resourceRevision': '1',
          'wrappedKeyVersion': 4,
          'memberKeyGeneration': 5,
          'recipientKeyKind': 'memberEncryption',
          'recipientKeyVersion': 2,
          'recipientFingerprint': VaultProtocolBytes.base64UrlEncode(
            Uint8List(32),
          ),
          'wrapperSuiteId': 'palladin-xwing-v1',
        },
        'encodedSealedKeyPackage': VaultProtocolBytes.base64UrlEncode(
          Uint8List(1168),
        ),
      },
    };

    await expectLater(
      service.openMemberVaultKey(
        envelope,
        Uint8List(32),
        expectedOrganizationId: '11111111-1111-4111-8111-111111111111',
        expectedVaultId: '22222222-2222-4222-8222-222222222222',
        expectedVaultKeyVersion: 3,
        expectedMemberKeyGeneration: 5,
      ),
      throwsA(isA<EnvelopeException>()),
    );
  });

  test('opens the canonical pending Member Vault key package', () async {
    final sodium = await sodium_ffi.SodiumSumoInit.init();
    final service = VaultRotationCryptoService(
      sodiumLoader: () async => sodium,
      envelopes: VaultProtocolEnvelopeService(sodiumLoader: () async => sodium),
    );
    final xwing = XWing(sodium);
    final privateKey = xwing.generateSeed();
    final publicKey = xwing.publicKeyFromSeed(privateKey);
    final expectedKey = Uint8List.fromList(
      List<int>.generate(32, (index) => index + 1),
    );
    final fingerprint = recipientFingerprint(
      WrapperSuite.memberKeySuite,
      RecipientKeyKind.memberEncryption.id,
      publicKey,
    );
    final context = WrapperContext(
      suiteId: WrapperSuite.memberKeySuite,
      purpose: WrapperPurpose.memberVaultKey,
      scope: EnvelopeScope(
        organizationId: EnvelopeId.parse(
          '11111111-1111-4111-8111-111111111111',
        ),
        vaultId: EnvelopeId.parse('22222222-2222-4222-8222-222222222222'),
        memberId: EnvelopeId.parse('44444444-4444-4444-8444-444444444444'),
      ),
      resourceRevision: 1,
      wrappedKeyVersion: 4,
      memberKeyGeneration: 5,
      recipientKeyKind: RecipientKeyKind.memberEncryption.id,
      recipientKeyVersion: 2,
      recipientFingerprint: fingerprint,
    );
    final sealed = await RecipientKeyWrapper(sodiumLoader: () async => sodium)
        .seal(
          key: expectedKey,
          context: context,
          recipient: RecipientPublicKey(
            suite: WrapperSuite.memberKeySuite,
            keyKind: RecipientKeyKind.memberEncryption,
            keyVersion: 2,
            publicKey: publicKey,
          ),
        );
    final envelope = <String, dynamic>{
      'wrappedVaultKey': {
        'descriptor': {
          'protocolVersion': 2,
          'wrapperSuiteId': 'palladin-xwing-v1',
          'purpose': 'memberVaultKey',
          'scope': {
            'organizationId': '11111111-1111-4111-8111-111111111111',
            'vaultId': '22222222-2222-4222-8222-222222222222',
            'memberId': '44444444-4444-4444-8444-444444444444',
          },
          'resourceRevision': '1',
          'wrappedKeyVersion': 4,
          'memberKeyGeneration': 5,
          'recipientKeyKind': 'memberEncryption',
          'recipientKeyVersion': 2,
          'recipientFingerprint': VaultProtocolBytes.base64UrlEncode(
            fingerprint,
          ),
        },
        'encodedSealedKeyPackage': VaultProtocolBytes.base64UrlEncode(sealed),
      },
    };

    final key = await service.openMemberVaultKey(envelope, privateKey);

    expect(key, expectedKey);
    key.fillRange(0, key.length, 0);
    expectedKey.fillRange(0, expectedKey.length, 0);
    privateKey.fillRange(0, privateKey.length, 0);
    fingerprint.fillRange(0, fingerprint.length, 0);
    sealed.fillRange(0, sealed.length, 0);
  });

  test('seals the whole Vault key once for an active FULL grant', () async {
    final sodium = await sodium_ffi.SodiumSumoInit.init();
    const organizationId = '11111111-1111-4111-8111-111111111111';
    const vaultId = '22222222-2222-4222-8222-222222222222';
    const grantId = '33333333-3333-4333-8333-333333333333';
    const agentId = '44444444-4444-4444-8444-444444444444';
    final xwing = XWing(sodium);
    final privateKey = xwing.generateSeed();
    final publicKey = xwing.publicKeyFromSeed(privateKey);
    final fingerprint = recipientFingerprint(
      WrapperSuite.xwingV1,
      RecipientKeyKind.agentEncryption.id,
      publicKey,
    );
    final vaultKey = Uint8List.fromList(
      List<int>.generate(32, (index) => index + 1),
    );
    final signer = VaultSigner.generate(
      suites: SignatureSuiteService(sodium),
      keyVersion: 4,
    );
    final service = VaultRotationCryptoService(
      sodiumLoader: () async => sodium,
    );
    final contract = await service.sealAgentVaultKey(
      recipient: RotationFullGrantRecipient(
        grantId: grantId,
        agentId: agentId,
        agentAccessEpoch: 7,
        recipientKeyVersion: 2,
        recipientKeyFingerprint: VaultProtocolBytes.base64UrlEncode(
          fingerprint,
        ),
        publicKey: VaultProtocolBytes.base64UrlEncode(publicKey),
        keySuite: WrapperSuite.xwingV1,
      ),
      organizationId: organizationId,
      vaultId: vaultId,
      vaultKeyVersion: 3,
      vaultKey: vaultKey,
      signer: signer,
    );
    final wrapped = Map<String, Object?>.from(
      contract['wrappedVaultKey']! as Map,
    );
    final descriptor = Map<String, Object?>.from(wrapped['descriptor']! as Map);

    expect(descriptor['purpose'], WrapperPurpose.agentVaultKey.id);
    expect(descriptor['wrapperSuiteId'], 'palladin-xwing-v1');
    expect(descriptor['resourceRevision'], '7');
    expect(descriptor['wrappedKeyVersion'], 3);
    expect(descriptor['memberKeyGeneration'], isNull);
    expect(contract['vaultSigningKeyVersion'], 4);
    expect(contract['signatureSuiteId'], SignatureSuiteIds.ed25519MlDsa65);
    verifyVaultProducerSignature(
      suites: SignatureSuiteService(sodium),
      pinned: signer.publication,
      context: VaultSignatureContexts.agentWrappedVaultKey,
      object: contract,
    );
    final opened = await RecipientKeyWrapper(sodiumLoader: () async => sodium)
        .open(
          wrapped: VaultProtocolBytes.base64UrlDecode(
            wrapped['encodedSealedKeyPackage']! as String,
          ),
          context: WrapperContext(
            suiteId: WrapperSuite.xwingV1,
            purpose: WrapperPurpose.agentVaultKey,
            scope: EnvelopeScope(
              organizationId: EnvelopeId.parse(organizationId),
              vaultId: EnvelopeId.parse(vaultId),
              grantOrRequestId: EnvelopeId.parse(grantId),
              agentId: EnvelopeId.parse(agentId),
            ),
            resourceRevision: 7,
            wrappedKeyVersion: 3,
            recipientKeyVersion: 2,
            recipientFingerprint: fingerprint,
          ),
          recipientSecretKey: privateKey,
        );
    expect(opened, vaultKey);

    opened.fillRange(0, opened.length, 0);
    privateKey.fillRange(0, privateKey.length, 0);
    fingerprint.fillRange(0, fingerprint.length, 0);
    vaultKey.fillRange(0, vaultKey.length, 0);
    signer.dispose();
  });

  group('recipient suite from the authenticated key directory', () {
    const organizationId = '11111111-1111-4111-8111-111111111111';
    const vaultId = '22222222-2222-4222-8222-222222222222';
    const memberId = '44444444-4444-4444-8444-444444444444';

    test('seals the target VK to an X-Wing member in the key-wrapper '
        'contract and the member opens it', () async {
      final sodium = await sodium_ffi.SodiumSumoInit.init();
      final xwing = XWing(sodium);
      final seed = xwing.generateSeed();
      final publicKey = xwing.publicKeyFromSeed(seed);
      final vaultKey = sodium.randombytes.buf(32);
      final service = VaultRotationCryptoService(
        sodiumLoader: () async => sodium,
      );
      final envelope = await service.sealMemberVaultKey(
        recipient: RotationMemberRecipient(
          memberId: memberId,
          recipientKeyVersion: 2,
          recipientKeyFingerprint: VaultProtocolBytes.base64UrlEncode(
            recipientFingerprint(
              WrapperSuite.xwingV1,
              RecipientKeyKind.memberEncryption.id,
              publicKey,
            ),
          ),
          publicKey: VaultProtocolBytes.base64UrlEncode(publicKey),
          keySuite: WrapperSuite.xwingV1,
        ),
        organizationId: organizationId,
        vaultId: vaultId,
        vkVersion: 6,
        memberKeyGeneration: 3,
        vaultKey: vaultKey,
      );
      final descriptor =
          (envelope['wrappedVaultKey'] as Map)['descriptor'] as Map;
      expect(descriptor['wrapperSuiteId'], 'palladin-xwing-v1');
      expect(descriptor['resourceRevision'], '6');
      expect(descriptor['wrappedKeyVersion'], 6);
      expect(
        await service.openMemberVaultKey(
          envelope,
          seed,
          expectedOrganizationId: organizationId,
          expectedVaultId: vaultId,
          expectedVaultKeyVersion: 6,
          expectedMemberKeyGeneration: 3,
        ),
        vaultKey,
      );
    });

    test(
      'a legacy member blocks the VK rotation (key-migration-pending)',
      () async {
        final sodium = await sodium_ffi.SodiumSumoInit.init();
        final pair = sodium.crypto.box.keyPair();
        addTearDown(pair.dispose);
        await expectLater(
          VaultRotationCryptoService(
            sodiumLoader: () async => sodium,
          ).sealMemberVaultKey(
            recipient: RotationMemberRecipient(
              memberId: memberId,
              recipientKeyVersion: 1,
              recipientKeyFingerprint: VaultProtocolBytes.base64UrlEncode(
                recipientFingerprint(
                  WrapperSuite.x25519SealedBoxV1,
                  RecipientKeyKind.memberEncryption.id,
                  pair.publicKey,
                ),
              ),
              publicKey: VaultProtocolBytes.base64UrlEncode(pair.publicKey),
              keySuite: WrapperSuite.x25519SealedBoxV1,
            ),
            organizationId: organizationId,
            vaultId: vaultId,
            vkVersion: 2,
            memberKeyGeneration: 1,
            vaultKey: Uint8List(32),
          ),
          throwsA(isA<KeyMigrationPendingException>()),
        );
      },
    );

    test(
      'a directory fingerprint that does not bind the suite is rejected',
      () async {
        final sodium = await sodium_ffi.SodiumSumoInit.init();
        final xwing = XWing(sodium);
        final publicKey = xwing.publicKeyFromSeed(xwing.generateSeed());
        await expectLater(
          VaultRotationCryptoService(
            sodiumLoader: () async => sodium,
          ).sealMemberVaultKey(
            recipient: RotationMemberRecipient(
              memberId: memberId,
              recipientKeyVersion: 1,
              // A fingerprint that omits the suite id from its preimage.
              recipientKeyFingerprint: VaultProtocolBytes.base64UrlEncode(
                Uint8List.fromList(
                  sha256.convert([
                    ...ascii.encode('PLDNV2FP'),
                    0,
                    2,
                    0,
                    5,
                    ...publicKey,
                  ]).bytes,
                ),
              ),
              publicKey: VaultProtocolBytes.base64UrlEncode(publicKey),
              keySuite: WrapperSuite.xwingV1,
            ),
            organizationId: organizationId,
            vaultId: vaultId,
            vkVersion: 2,
            memberKeyGeneration: 1,
            vaultKey: Uint8List(32),
          ),
          throwsFormatException,
        );
      },
    );

    test('discovery material seals the VDK to the Agent suite and signs the '
        'Vault Agent message key suite', () async {
      final sodium = await sodium_ffi.SodiumSumoInit.init();
      final xwing = XWing(sodium);
      final agentSeed = xwing.generateSeed();
      final agentPublicKey = xwing.publicKeyFromSeed(agentSeed);
      final agentSigning = sodium.crypto.sign.keyPair();
      addTearDown(agentSigning.dispose);
      final service = VaultRotationCryptoService(
        sodiumLoader: () async => sodium,
      );
      final vdk = sodium.randombytes.buf(32);
      final messageSeed = xwing.generateSeed();
      final suites = SignatureSuiteService(sodium);
      final signer = VaultSigner.generate(suites: suites, keyVersion: 1);
      addTearDown(signer.dispose);
      const agentId = '55555555-5555-4555-8555-555555555555';
      final agentSigningKey = SigningKeyPublication(
        signatureSuiteId: SignatureSuiteIds.ed25519,
        keyKind: SigningKeyKinds.agentSigning,
        keyVersion: 1,
        publicKey: VaultProtocolBytes.base64UrlEncode(agentSigning.publicKey),
      );
      final agent = RotationAgentRecipient(
        agentId: agentId,
        publicKey: base64.encode(agentPublicKey),
        keySuite: WrapperSuite.xwingV1,
        ed25519PublicKey: base64.encode(agentSigning.publicKey),
        agentSigningKey: agentSigningKey,
        recipientKeyVersion: 3,
      );
      const epoch = VaultKeyEpochModel(
        vaultKeyVersion: 1,
        vdkVersion: 2,
        agentMessageKeyVersion: 3,
        manifestSigningKeyVersion: 1,
      );
      final material = await service.createAgentMaterial(
        agent: agent,
        organizationId: organizationId,
        vaultId: vaultId,
        epoch: epoch,
        vdk: vdk,
        messagePrivateKey: messageSeed,
        signer: signer,
      );
      final manifest = Map<String, Object?>.from(material['manifest'] as Map);
      expect(manifest['wrapperSuiteId'], 'palladin-xwing-v1');
      expect(manifest['vaultAgentMessageKeySuiteId'], 'palladin-xwing-v1');
      expect(
        manifest['vaultAgentMessagePublicKey'],
        VaultProtocolBytes.base64UrlEncode(
          xwing.publicKeyFromSeed(messageSeed),
        ),
      );
      expect(manifest['signatureSuiteId'], SignatureSuiteIds.ed25519MlDsa65);
      expect(manifest.containsKey('agentEd25519Fingerprint'), isFalse);
      expect(manifest['agentSigningKeyVersion'], 1);
      suites.verify(
        pinned: PinnedSigningKey(
          signatureSuiteId: signer.signatureSuiteId,
          keyKind: SigningKeyKinds.vaultSigning,
          keyVersion: 1,
          fingerprint: signer.fingerprint,
        ),
        publication: signer.publication,
        envelope: SignatureEnvelope(
          signatureSuiteId: signer.signatureSuiteId,
          signature: manifest['signature']! as String,
        ),
        context: VaultSignatureContexts.manifest,
        message: vaultSignatureInput(
          VaultSignatureContexts.manifest,
          Map.of(manifest)..remove('signature'),
        ),
      );
      final wrapped = Map<String, dynamic>.from(
        (material['envelope'] as Map)['wrappedVdk'] as Map,
      );
      final descriptor = Map<String, dynamic>.from(
        wrapped['descriptor'] as Map,
      );
      expect(descriptor['wrapperSuiteId'], 'palladin-xwing-v1');
      final opened = await RecipientKeyWrapper(sodiumLoader: () async => sodium)
          .open(
            wrapped: VaultProtocolBytes.base64UrlDecode(
              wrapped['encodedSealedKeyPackage'] as String,
            ),
            context: WrapperContext(
              suiteId: WrapperSuite.xwingV1,
              purpose: WrapperPurpose.agentVdk,
              scope: EnvelopeScope(
                organizationId: EnvelopeId.parse(organizationId),
                vaultId: EnvelopeId.parse(vaultId),
                agentId: EnvelopeId.parse(agentId),
              ),
              resourceRevision: 2,
              wrappedKeyVersion: 2,
              recipientKeyVersion: 3,
              recipientFingerprint: recipientFingerprint(
                WrapperSuite.xwingV1,
                RecipientKeyKind.agentEncryption.id,
                agentPublicKey,
              ),
            ),
            recipientSecretKey: agentSeed,
          );
      expect(opened, vdk);

      await expectLater(
        service.createAgentMaterial(
          agent: RotationAgentRecipient(
            agentId: agentId,
            publicKey: base64.encode(Uint8List(32)),
            keySuite: WrapperSuite.x25519SealedBoxV1,
            ed25519PublicKey: base64.encode(agentSigning.publicKey),
            recipientKeyVersion: 1,
          ),
          organizationId: organizationId,
          vaultId: vaultId,
          epoch: epoch,
          vdk: vdk,
          messagePrivateKey: messageSeed,
          signer: signer,
        ),
        throwsA(isA<KeyMigrationPendingException>()),
      );
    });
  });

  test('rewraps a canonical Entry DEK into the target generation', () async {
    final sodium = await sodium_ffi.SodiumSumoInit.init();
    final envelopeService = VaultProtocolEnvelopeService(
      sodiumLoader: () async => sodium,
    );
    final service = VaultRotationCryptoService(
      sodiumLoader: () async => sodium,
      envelopes: envelopeService,
    );
    final root =
        jsonDecode(
              File(
                'test/fixtures/vault_protocol_2/vectors/envelopes.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final vector = (root['aeadVectors'] as List)
        .cast<Map<String, dynamic>>()
        .singleWhere((item) => item['id'] == 'vault-entry-key');
    final source = Map<String, dynamic>.from(vector['envelope'] as Map);
    final targetKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));

    final rewrapped = await service.rewrapEntryKey(
      source,
      VaultProtocolBytes.hex(vector['decryptionKeyHex']! as String),
      targetKey,
      5,
      4,
    );
    final opened = await envelopeService.decrypt(
      profile: VaultAadProfile.entryKeyWrapper,
      envelope: rewrapped,
      key: targetKey,
      expected: VaultEnvelopeExpectations(
        aadContext: rewrapped,
        minimumMemberKeyGeneration: 5,
      ),
    );

    expect(VaultProtocolBytes.hexEncode(opened), vector['plaintextHex']);
    opened.fillRange(0, opened.length, 0);
    targetKey.fillRange(0, targetKey.length, 0);
  });
}

final class _RecordingSuite implements ClientEnvelopeSuite {
  _RecordingSuite(this.result);

  final Uint8List result;
  EnvelopeDescriptor? descriptor;

  @override
  CryptoSuiteId get id => CryptoSuiteId.palladinVaultXChaChaV1;

  @override
  Future<Uint8List> open({
    required EnvelopeDescriptor descriptor,
    required Uint8List rootKey,
    required EncodedSuitePayload payload,
  }) async {
    this.descriptor = descriptor;
    return Uint8List.fromList(result);
  }

  @override
  Future<EncodedSuitePayload> seal({
    required EnvelopeDescriptor descriptor,
    required Uint8List rootKey,
    required Uint8List plaintext,
    Uint8List? nonce,
  }) => throw UnimplementedError();
}
