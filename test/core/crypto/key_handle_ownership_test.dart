import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/account_private_key.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/key_wrapper/key_wrapper.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/auth/data/services/account_key_material_service.dart';
import 'package:mobile_palladin/features/unlock/data/services/identity_kdf_service.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_signing_key.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../support/vector_helpers.dart';

const _organizationId = '00112233-4455-4677-8899-aabbccddeeff';
const _vaultId = '11112222-3333-4444-8555-666677778888';
const _otherId = '22223333-4444-4555-8666-777788889999';

void main() {
  const suites = SignatureSuiteService();

  Map<String, dynamic> sealed(
    core.SecretKeyHandle vaultKey,
    EnvelopePurpose purpose,
    core.SecretKeyHandle key,
  ) => VaultCryptoService.sealUnderVaultKey(
    organizationId: _organizationId,
    vaultId: _vaultId,
    purpose: purpose,
    resourceRevision: 1,
    keyVersion: 1,
    memberKeyGeneration: 1,
    vaultKeyVersion: 1,
    vaultKey: vaultKey,
    key: key,
  ).cast<String, dynamic>();

  test('a Vault signer owns its key: dispose disposes it', () {
    final signer = VaultSigner.generate(suites: suites, keyVersion: 1);
    expect(signer.privateKey.isDisposed, isFalse);
    signer.dispose();
    expect(signer.privateKey.isDisposed, isTrue);
  });

  test('a signer that refuses an adopted key disposes it', () {
    final generated = VaultSigner.generate(suites: suites, keyVersion: 1);
    final foreign = testSigningKey(List.filled(64, 3));
    expect(
      () => VaultSigner.adopt(
        suites: suites,
        publication: generated.publication,
        privateKey: foreign,
      ),
      throwsA(
        isA<ClientSigningKeyException>().having(
          (error) => error.code,
          'code',
          ClientSigningKeyErrorCode.signerMismatch,
        ),
      ),
    );
    expect(foreign.isDisposed, isTrue);
    generated.dispose();
  });

  test('a failed open never disposes the borrowed Vault key', () async {
    final vaultKey = testVaultKey();
    final signer = VaultSigner.generate(suites: suites, keyVersion: 1);
    final vdk = testVaultDiscoveryKey();
    final message = core
        .generateAgentMessageKeyPair(suiteId: WrapperSuite.active.wireValue)
        .takePrivateKey();
    final dek = testEntryKey();
    addTearDown(() {
      for (final key in [vaultKey, vdk, message, dek]) {
        key.dispose();
      }
      signer.dispose();
    });
    final entryKey =
        (jsonDecode(
                  core.sealEntryKey(
                    vaultKey: vaultKey,
                    descriptorJson: jsonEncode({
                      'protocolVersion': 2,
                      'cryptoSuiteId': 'palladin-vault-xchacha-v1',
                      'purpose': EnvelopePurpose.entryDekByVk.id,
                      'scope': {
                        'organizationId': _organizationId,
                        'vaultId': _vaultId,
                        'entryId': _otherId,
                      },
                      'resourceRevision': '1',
                      'keyVersion': 1,
                      'memberKeyGeneration': 1,
                      'binding': {'wrappingVaultKeyVersion': 1},
                    }),
                    entryKey: dek,
                  ),
                )
                as Map)
            .cast<String, dynamic>();

    final failures = <Future<Object?> Function()>[
      () async => VaultSigner.open(
        suites: suites,
        publication: signer.publication,
        envelope: sealed(
          vaultKey,
          EnvelopePurpose.manifestPrivateByVk,
          signer.privateKey,
        ),
        vaultKey: vaultKey,
        organizationId: _organizationId,
        vaultId: _otherId,
      ),
      () async => VaultCryptoService.openVaultDiscoveryKey(
        envelope: sealed(vaultKey, EnvelopePurpose.vaultDiscoveryKeyByVk, vdk),
        vaultKey: vaultKey,
        organizationId: _organizationId,
        vaultId: _vaultId,
        vdkVersion: 2,
      ),
      () => VaultRotationCryptoService().openCanonicalAgentMessagePrivateKey(
        sealed(vaultKey, EnvelopePurpose.agentMessagePrivateByVk, message),
        vaultKey,
        organizationId: _otherId,
        vaultId: _vaultId,
        expectedKeyVersion: 1,
      ),
      () => const EntryV2CryptoService().openEntryDek(
        entryKey: entryKey,
        vaultKey: vaultKey,
        organizationId: _organizationId,
        vaultId: _vaultId,
        entryId: _vaultId,
      ),
    ];
    for (final open in failures) {
      await expectLater(open(), throwsA(anything));
      expect(vaultKey.isDisposed, isFalse);
    }
  });

  test('registration generates the Member key in the core and disposes nothing '
      'it hands to the session', () async {
    final material =
        await AccountKeyMaterialService(
          identityKdfService: IdentityKdfService(),
        ).build(
          password: 'correct horse battery staple',
          accountId: _otherId,
          recoveryMnemonic: List.filled(12, 'abandon'),
        );
    final memberKey = material.takeMemberPrivateKey();
    final masterKey = material.takeMasterKey();
    material.dispose();
    addTearDown(() {
      memberKey.dispose();
      masterKey.dispose();
    });

    expect(memberKey.isDisposed, isFalse);
    expect(masterKey.isDisposed, isFalse);
    expect(memberKey.kind, 'member-private-key');
    expect(material.memberPublicKey, memberPublicKeyFromPrivate(memberKey));
    final reopened = openAccountPrivateKey(
      material.encryptedPrivateKey,
      masterKey,
    )!;
    expect(reopened.matches(other: memberKey), isTrue);
    reopened.dispose();
  });
}
