import 'dart:convert';
import 'dart:typed_data';

import '../../support/vector_helpers.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/kem/xwing.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_rotation_models.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';

const syntheticFixture =
    "{\"wrapper\":{\"wrappedVaultKey\":{\"descriptor\":{\"protocolVersion\":2,\"wrapperSuiteId\":\"palladin-x25519-sealed-box-v1\",\"purpose\":1,\"scope\":{\"organizationId\":\"11111111-1111-4111-8111-111111111111\",\"vaultId\":\"22222222-2222-4222-8222-222222222222\",\"entryId\":null,\"grantOrRequestId\":null,\"agentId\":null,\"memberId\":\"44444444-4444-4444-8444-444444444444\"},\"resourceRevision\":\"1\",\"wrappedKeyVersion\":1,\"memberKeyGeneration\":1,\"recipientKeyKind\":5,\"recipientKeyVersion\":1,\"recipientFingerprint\":\"Z3MJ4jWmD4vFuBjrs_suCxyK4GCjlD7AIgSXONZAXTk\",\"parentDescriptorHash\":null},\"encodedSealedKeyPackage\":\"4Dw-KoqKXz-82OKom351kBA7ftquPiEQHt_hNKcySX8IsSUFz8tQj0HTDQITpMWedocrSjEwQKrUlsjLVsIN2CMxKu1Q_TUMQI8NQLpLIp7wE97NM2WgEze2bPAxhcx5p69DkH5bJw_ihvZyUk23ok2nboiRzzQ4\"}},\"privateKey\":\"oL172AxqcoQsrGfoYj7kRvS0gWa0FP1qtz27kjGdSKw=\",\"entryKey\":{\"descriptor\":{\"protocolVersion\":2,\"cryptoSuiteId\":\"palladin-vault-xchacha-v1\",\"purpose\":8,\"scope\":{\"organizationId\":\"11111111-1111-4111-8111-111111111111\",\"vaultId\":\"22222222-2222-4222-8222-222222222222\",\"entryId\":\"33333333-3333-4333-8333-333333333333\",\"grantOrRequestId\":null,\"agentId\":null,\"memberId\":null},\"resourceRevision\":\"1\",\"keyVersion\":1,\"memberKeyGeneration\":1,\"binding\":{\"wrappingVaultKeyVersion\":1}},\"encodedSuitePayload\":\"9ZmslAGsC3gx0S_8umYIzGKO3qXSFBAjkbcQWP2_SGIFvRXG8Bptp4jSQUxMGez67XUtWd-957N_zcAZwbsG_RJAnlIzTU0b\"},\"memberIndex\":{\"descriptor\":{\"protocolVersion\":2,\"cryptoSuiteId\":\"palladin-vault-xchacha-v1\",\"purpose\":5,\"scope\":{\"organizationId\":\"11111111-1111-4111-8111-111111111111\",\"vaultId\":\"22222222-2222-4222-8222-222222222222\",\"entryId\":\"33333333-3333-4333-8333-333333333333\",\"grantOrRequestId\":null,\"agentId\":null,\"memberId\":null},\"resourceRevision\":\"1\",\"keyVersion\":1,\"memberKeyGeneration\":1,\"binding\":{}},\"encodedSuitePayload\":\"tfWcqFkOlRh9WkPun_gR1vRfx2B3X-ouV94-azk6_G47oHOrI-k-lUZO7BVh3_C0u1MNYNlwYaDrol_uNDb3nK3G_5aqnKwfTm6qi75Jg-cQsVUQsIZMrf2hg2bs-EHjZShCRRy-aOLfFsRasvdbrQad7m57h6jHHqRIMR9Q6JxCh7HqrqHyGLNyOrEJo4DDo67TS9r8osA9lZ-BzSzOT7IreASzq-X93TUBhuYxboDcfxkuJR8Mg4O0a2F5A4UGH1aID7ISZoiTU9hLj9RsqzTx7bQAV140OZ54JKF_dQJxHsZf9KldlngleIzOkqfc0Uk\"},\"memberSecret\":{\"descriptor\":{\"protocolVersion\":2,\"cryptoSuiteId\":\"palladin-vault-xchacha-v1\",\"purpose\":6,\"scope\":{\"organizationId\":\"11111111-1111-4111-8111-111111111111\",\"vaultId\":\"22222222-2222-4222-8222-222222222222\",\"entryId\":\"33333333-3333-4333-8333-333333333333\",\"grantOrRequestId\":null,\"agentId\":null,\"memberId\":null},\"resourceRevision\":\"1\",\"keyVersion\":1,\"memberKeyGeneration\":1,\"binding\":{\"operation\":1}},\"encodedSuitePayload\":\"GafZGk-03jnUQyjsQU1TbYpWtCc79Ar9SfowknadYTiGA5LQGt3P7eOVL3m9W8fuvgIwemV9fz4lp8QI4_mFDxW_BDY_IqadchTFqgK6q0HRbPqEDqM-RQlU41tV6Z0uTcXdidFmH3B8utqEgxhobyZe5mOoyVuujL4CjjP-x3Ns_MKqnIBo7XdOfw9ojAsomdhXFqCmf_0r7FgY5LlyRrjAd2v5sTDwdwbWIQxchh1-aYaZspwQ2NHPcLwNVAqj-97B6cCzTgvJJc7t8zA2lau4tQPk_bHF2T8tXErda9t_bdiPdb2Y0b0TM8kMzv_NvhuM3jqH2c2GWKbH2SP2msYQIVQ2djJ5cOwR_JVm9yDvriM79A-AB5x24PzowwdKd8NnR5NbhTCvfuKrOFahcxORq0IaqK5IoMqE_pcQZFbvB0ZQSLQUHnw93L4dj4lwSUunKBnhotzdJOZMebZnDtD7gGJrk-RxB5kvuu31uPq0gOTE-B2puaTXIU__mBLchaa8BB6IP8_39wec8798ZNxuSmbhXocAo61oOlrKI1hVx8AxSn18WfK6_ScvZV_UrSZVEDNRwsJcf708bTyPbXC6EHXPhgO6L-WXyGEeT3TqUA9Pv23ML3IDRTOwQhP0VosUc_Vapy4vKabhctA8arGNWqTIsMXDyVQGyOTh78XBW6yuSj_PwPL9YqdJZ0SUBM5ykVq4wl007VMPWPsFSQdxVxqGHpDUA47iY05UFHr-mnUVuBwCONaOcKYRBOkqy1DsqvEefpZGiT2Ath4nhDBaOxrd1e0ycBu4XinFLnGiqMC1xP_dHcOwI3NejFyCgo-RRYcfXjUK3KtRH4k_43ZBL7wpSCTsrNgF-1qReyqa04OX5WEBkG1tLtn6Ks117c36\"}}";

/// [syntheticFixture] re-wrapped to a fresh X-Wing member key, because member
/// Vault-key envelopes are opened only with the active member suite.
Future<Map<String, dynamic>> xwingSyntheticFixture() async {
  final fixture = jsonDecode(syntheticFixture) as Map<String, dynamic>;
  final legacyPrivateKey = base64Decode(fixture['privateKey'] as String);
  const xwing = XWing();
  final seed = xwing.generateSeed();
  final publicKey = xwing.publicKeyFromSeed(seed);
  core.SecretKeyHandle? vaultKey;
  try {
    vaultKey = await _openLegacyFixtureVaultKey(
      fixture['wrapper'] as Map<String, dynamic>,
      legacyPrivateKey,
    );
    fixture['wrapper'] = await VaultRotationCryptoService().sealMemberVaultKey(
      recipient: RotationMemberRecipient(
        memberId: '44444444-4444-4444-8444-444444444444',
        recipientKeyVersion: 1,
        recipientKeyFingerprint: VaultProtocolBytes.base64UrlEncode(
          recipientFingerprint(
            WrapperSuite.memberKeySuite,
            RecipientKeyKind.memberEncryption.id,
            publicKey,
          ),
        ),
        publicKey: VaultProtocolBytes.base64UrlEncode(publicKey),
        keySuite: WrapperSuite.memberKeySuite,
      ),
      organizationId: '11111111-1111-4111-8111-111111111111',
      vaultId: '22222222-2222-4222-8222-222222222222',
      vkVersion: 1,
      memberKeyGeneration: 1,
      vaultKey: vaultKey,
    );
    fixture['privateKey'] = base64Encode(seed);
    return fixture;
  } finally {
    legacyPrivateKey.fillRange(0, legacyPrivateKey.length, 0);
    seed.fillRange(0, seed.length, 0);
    vaultKey?.dispose();
  }
}

/// The frozen fixture predates X-Wing; only the crypto library still opens
/// its read-only X25519 wrapper, to re-wrap the Vault key for the test.
Future<core.SecretKeyHandle> _openLegacyFixtureVaultKey(
  Map<String, dynamic> wrapper,
  Uint8List privateKey,
) {
  final wrapped = wrapper['wrappedVaultKey'] as Map<String, dynamic>;
  final descriptor = wrapped['descriptor'] as Map<String, dynamic>;
  final scope = descriptor['scope'] as Map<String, dynamic>;
  return RecipientKeyWrapper().open(
    kind: 'vault-key',
    wrapped: VaultProtocolBytes.base64UrlDecode(
      wrapped['encodedSealedKeyPackage'] as String,
    ),
    context: WrapperContext(
      protocolVersion: descriptor['protocolVersion'] as int,
      suiteId: WrapperSuite.x25519SealedBoxV1,
      purpose: WrapperPurpose.memberVaultKey,
      scope: EnvelopeScope(
        organizationId: EnvelopeId.parse(scope['organizationId'] as String),
        vaultId: EnvelopeId.parse(scope['vaultId'] as String),
        memberId: EnvelopeId.parse(scope['memberId'] as String),
      ),
      resourceRevision: int.parse(descriptor['resourceRevision'] as String),
      wrappedKeyVersion: descriptor['wrappedKeyVersion'] as int,
      memberKeyGeneration: descriptor['memberKeyGeneration'] as int,
      recipientKeyKind: descriptor['recipientKeyKind'] as int,
      recipientKeyVersion: descriptor['recipientKeyVersion'] as int,
      recipientFingerprint: VaultProtocolBytes.base64UrlDecode(
        descriptor['recipientFingerprint'] as String,
      ),
    ),
    recipientSecretKey: testMemberPrivateKeyFrom(privateKey),
  );
}
