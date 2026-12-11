import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../../../support/vector_helpers.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import '../../../../support/xwing.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_aad.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_signing_key.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_rotation_models.dart';
import 'package:palladin_crypto/test_vectors.dart' as vectors;

void main() {
  test('opens the canonical Agent-message private-key contract against the '
      'authenticated Vault coordinates', () async {
    const organizationId = '11111111-1111-4111-8111-111111111111';
    const vaultId = '22222222-2222-4222-8222-222222222222';
    final service = VaultRotationCryptoService();
    final vaultKey = testVaultKey();
    final messageKey = core
        .generateAgentMessageKeyPair(suiteId: WrapperSuite.xwingV1.wireValue)
        .takePrivateKey();
    addTearDown(() {
      vaultKey.dispose();
      messageKey.dispose();
    });
    final envelope = VaultCryptoService.sealUnderVaultKey(
      organizationId: organizationId,
      vaultId: vaultId,
      purpose: EnvelopePurpose.agentMessagePrivateByVk,
      resourceRevision: 1,
      keyVersion: 3,
      memberKeyGeneration: 4,
      vaultKeyVersion: 2,
      vaultKey: vaultKey,
      key: messageKey,
    ).cast<String, dynamic>();
    (envelope['descriptor'] as Map)['purpose'] = 'vaultAgentMessagePrivateKey';
    Future<core.SecretKeyHandle> open({
      String organization = organizationId,
      String vault = vaultId,
      int keyVersion = 3,
    }) => service.openCanonicalAgentMessagePrivateKey(
      envelope,
      vaultKey,
      organizationId: organization,
      vaultId: vault,
      expectedKeyVersion: keyVersion,
    );

    final opened = await open();
    expect(opened.kind, 'vault-agent-message-private-key');
    expect(opened.matches(other: messageKey), isTrue);
    opened.dispose();
    for (final wrong in [
      () => open(keyVersion: 2),
      () => open(vault: '33333333-3333-4333-8333-333333333333'),
      () => open(organization: '44444444-4444-4444-8444-444444444444'),
    ]) {
      await expectLater(wrong(), throwsA(isA<EnvelopeException>()));
    }
    expect(vaultKey.isDisposed, isFalse);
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
    final service = VaultRotationCryptoService();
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
      service.openMemberVaultKey(
        envelope,
        testMemberPrivateKeyFrom(Uint8List(32)),
        memberKeyVersion: 2,
        expectedOrganizationId: '11111111-1111-4111-8111-111111111111',
        expectedVaultId: '22222222-2222-4222-8222-222222222222',
      ),
      throwsA(
        isA<EnvelopeException>().having(
          (error) => error.kind,
          'kind',
          EnvelopeErrorKind.authenticationFailed,
        ),
      ),
    );
    await expectLater(
      service.openMemberVaultKey(
        {'sealedVaultKeyPackage': 'legacy'},
        testMemberPrivateKeyFrom(Uint8List(32)),
        memberKeyVersion: 2,
        expectedOrganizationId: '11111111-1111-4111-8111-111111111111',
        expectedVaultId: '22222222-2222-4222-8222-222222222222',
      ),
      throwsA(isA<EnvelopeException>()),
    );
  });

  test(
    'rejects incomplete Member Vault key descriptors without null crashes',
    () async {
      final service = VaultRotationCryptoService();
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
        service.openMemberVaultKey(
          incomplete,
          testMemberPrivateKeyFrom(Uint8List(32)),
          memberKeyVersion: 1,
          expectedOrganizationId: '11111111-1111-4111-8111-111111111111',
          expectedVaultId: '22222222-2222-4222-8222-222222222222',
        ),
        throwsA(isA<EnvelopeException>()),
      );
    },
  );

  test('rejects Member Vault key outside the fetched Vault epoch', () async {
    final service = VaultRotationCryptoService();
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
        testMemberPrivateKeyFrom(Uint8List(32)),
        memberKeyVersion: 2,
        expectedOrganizationId: '11111111-1111-4111-8111-111111111111',
        expectedVaultId: '22222222-2222-4222-8222-222222222222',
        expectedVaultKeyVersion: 3,
        expectedMemberKeyGeneration: 5,
      ),
      throwsA(isA<EnvelopeException>()),
    );
  });

  test('opens the canonical pending Member Vault key package only for the '
      'authenticated Member key version, organization and Vault', () async {
    final service = VaultRotationCryptoService(
      envelopes: VaultProtocolEnvelopeService(),
    );
    final xwing = const XWing();
    final privateKey = xwing.generateSeed();
    final publicKey = xwing.publicKeyFromSeed(privateKey);
    final expectedKey = testKeyFrom(
      'vault-key',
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
    final sealed = await RecipientKeyWrapper().seal(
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

    final memberPrivateKey = testMemberPrivateKeyFrom(privateKey);
    final key = await service.openMemberVaultKey(
      envelope,
      memberPrivateKey,
      memberKeyVersion: 2,
      expectedOrganizationId: '11111111-1111-4111-8111-111111111111',
      expectedVaultId: '22222222-2222-4222-8222-222222222222',
    );

    expect(key.matches(other: expectedKey), isTrue);
    for (final (keyVersion, organizationId, vaultId) in [
      (
        3,
        '11111111-1111-4111-8111-111111111111',
        '22222222-2222-4222-8222-222222222222',
      ),
      (
        2,
        '33333333-3333-4333-8333-333333333333',
        '22222222-2222-4222-8222-222222222222',
      ),
      (
        2,
        '11111111-1111-4111-8111-111111111111',
        '55555555-5555-4555-8555-555555555555',
      ),
    ]) {
      await expectLater(
        service.openMemberVaultKey(
          envelope,
          memberPrivateKey,
          memberKeyVersion: keyVersion,
          expectedOrganizationId: organizationId,
          expectedVaultId: vaultId,
        ),
        throwsA(
          isA<EnvelopeException>().having(
            (error) => error.kind,
            'kind',
            EnvelopeErrorKind.invalidDescriptor,
          ),
        ),
      );
    }
    key.dispose();
    expectedKey.dispose();
    privateKey.fillRange(0, privateKey.length, 0);
    fingerprint.fillRange(0, fingerprint.length, 0);
    sealed.fillRange(0, sealed.length, 0);
  });

  test('seals the whole Vault key once for an active FULL grant', () async {
    const organizationId = '11111111-1111-4111-8111-111111111111';
    const vaultId = '22222222-2222-4222-8222-222222222222';
    const grantId = '33333333-3333-4333-8333-333333333333';
    const agentId = '44444444-4444-4444-8444-444444444444';
    final xwing = const XWing();
    final privateKey = xwing.generateSeed();
    final publicKey = xwing.publicKeyFromSeed(privateKey);
    final fingerprint = recipientFingerprint(
      WrapperSuite.xwingV1,
      RecipientKeyKind.agentEncryption.id,
      publicKey,
    );
    final vaultKey = testKeyFrom(
      'vault-key',
      List<int>.generate(32, (index) => index + 1),
    );
    final signer = VaultSigner.generate(
      suites: SignatureSuiteService(),
      keyVersion: 4,
    );
    final service = VaultRotationCryptoService();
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
      suites: SignatureSuiteService(),
      pinned: signer.publication,
      context: VaultSignatureContexts.agentWrappedVaultKey,
      object: contract,
    );
    final opened = await RecipientKeyWrapper().open(
      kind: 'vault-key',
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
      recipientSecretKey: testMemberPrivateKeyFrom(privateKey),
    );
    expect(opened.matches(other: vaultKey), isTrue);

    opened.dispose();
    privateKey.fillRange(0, privateKey.length, 0);
    fingerprint.fillRange(0, fingerprint.length, 0);
    vaultKey.dispose();
    signer.dispose();
  });

  group('recipient suite from the authenticated key directory', () {
    const organizationId = '11111111-1111-4111-8111-111111111111';
    const vaultId = '22222222-2222-4222-8222-222222222222';
    const memberId = '44444444-4444-4444-8444-444444444444';

    test('seals the target VK to an X-Wing member in the key-wrapper '
        'contract and the member opens it', () async {
      final xwing = const XWing();
      final seed = xwing.generateSeed();
      final publicKey = xwing.publicKeyFromSeed(seed);
      final vaultKey = core.SecretKeyHandle.generate(kindName: 'vault-key');
      addTearDown(vaultKey.dispose);
      final service = VaultRotationCryptoService();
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
      final opened = await service.openMemberVaultKey(
        envelope,
        testMemberPrivateKeyFrom(seed),
        memberKeyVersion: 2,
        expectedOrganizationId: organizationId,
        expectedVaultId: vaultId,
        expectedVaultKeyVersion: 6,
        expectedMemberKeyGeneration: 3,
      );
      expect(opened.matches(other: vaultKey), isTrue);
      opened.dispose();
    });

    test(
      'a legacy member blocks the VK rotation (key-migration-pending)',
      () async {
        final pair = vectors.boxKeypair();
        await expectLater(
          VaultRotationCryptoService().sealMemberVaultKey(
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
            vaultKey: testVaultKey(),
          ),
          throwsA(isA<KeyMigrationPendingException>()),
        );
      },
    );

    test(
      'a directory fingerprint that does not bind the suite is rejected',
      () async {
        final xwing = const XWing();
        final publicKey = xwing.publicKeyFromSeed(xwing.generateSeed());
        await expectLater(
          VaultRotationCryptoService().sealMemberVaultKey(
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
            vaultKey: testVaultKey(),
          ),
          throwsFormatException,
        );
      },
    );

    test('discovery material seals the VDK to the Agent suite and signs the '
        'Vault Agent message key suite', () async {
      final xwing = const XWing();
      final agentSeed = xwing.generateSeed();
      final agentPublicKey = xwing.publicKeyFromSeed(agentSeed);
      final agentSigning = vectors.ed25519SeedKeypair(
        seed: core.randomBytes(length: 32),
      );
      final service = VaultRotationCryptoService();
      final vdk = core.SecretKeyHandle.generate(
        kindName: 'vault-discovery-key',
      );
      addTearDown(vdk.dispose);
      final messageKey = core
          .generateAgentMessageKeyPair(suiteId: WrapperSuite.xwingV1.wireValue)
          .takePrivateKey();
      addTearDown(messageKey.dispose);
      final messageSeed = vectors.exportKeyBytes(key: messageKey);
      final suites = SignatureSuiteService();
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
        messagePrivateKey: messageKey,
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
      final opened = await RecipientKeyWrapper().open(
        kind: 'vault-discovery-key',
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
        recipientSecretKey: testMemberPrivateKeyFrom(agentSeed),
      );
      expect(opened.matches(other: vdk), isTrue);
      opened.dispose();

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
          messagePrivateKey: messageKey,
          signer: signer,
        ),
        throwsA(isA<KeyMigrationPendingException>()),
      );
    });
  });

  test('rewraps a canonical Entry DEK into the target generation', () async {
    final envelopeService = VaultProtocolEnvelopeService();
    final service = VaultRotationCryptoService(envelopes: envelopeService);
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
    final targetKey = testKeyFrom(
      'vault-key',
      List<int>.generate(32, (i) => i + 1),
    );
    final currentKey = testKeyFrom(
      'vault-key',
      VaultProtocolBytes.hex(vector['decryptionKeyHex']! as String),
    );

    final rewrapped = await service.rewrapEntryKey(
      source,
      currentKey,
      targetKey,
      5,
      4,
    );
    final opened = await envelopeService.decryptKey(
      profile: VaultAadProfile.entryKeyWrapper,
      envelope: rewrapped,
      key: targetKey,
      expected: VaultEnvelopeExpectations(
        aadContext: rewrapped,
        minimumMemberKeyGeneration: 5,
      ),
      kind: 'entry-key',
    );

    expect(
      VaultProtocolBytes.hexEncode(vectors.exportKeyBytes(key: opened)),
      vector['plaintextHex'],
    );
    opened.dispose();
    targetKey.dispose();
    currentKey.dispose();
  });
}
