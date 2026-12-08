import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'vault_protocol_aad.dart';
import 'vault_protocol_bytes.dart';

/// Expected authenticated context for decrypting a Vault envelope.
final class VaultEnvelopeExpectations {
  const VaultEnvelopeExpectations({
    required this.aadContext,
    required this.minimumMemberKeyGeneration,
  });

  final Map<String, Object?> aadContext;
  final int minimumMemberKeyGeneration;
}

/// Dedicated Vault protocol 2 AEAD and sealed-package service.
abstract interface class VaultEnvelopeCryptography {
  Future<Uint8List> randomKey();

  Future<Uint8List> decrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> envelope,
    required Uint8List key,
    required VaultEnvelopeExpectations expected,
  });

  Future<Map<String, String>> encrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> context,
    required Uint8List plaintext,
    required Uint8List key,
  });
}

/// Rust-core implementation of [VaultEnvelopeCryptography].
final class VaultProtocolEnvelopeService implements VaultEnvelopeCryptography {
  const VaultProtocolEnvelopeService();

  static const int _maximumSealedPlaintextBytes = 4096;
  static const Map<VaultAadProfile, int> _maximumCiphertextBytes = {
    VaultAadProfile.memberVaultMetadata: 16384,
    VaultAadProfile.memberIndex: 32768,
    VaultAadProfile.memberSecret: 262144,
    VaultAadProfile.agentDiscovery: 16384,
    VaultAadProfile.entryKeyWrapper: 48,
    VaultAadProfile.vaultPrivateKey: 4096,
    VaultAadProfile.vaultDiscoveryKey: 256,
    VaultAadProfile.encryptedReason: 4096,
    VaultAadProfile.grantPayload: 262144,
  };

  /// Returns the authenticated ciphertext ceiling for one projection.
  static int maximumCiphertextBytes(VaultAadProfile profile) =>
      _maximumCiphertextBytes[profile]!;

  @override
  Future<Uint8List> randomKey() async {
    return core.randomBytes(length: 32);
  }

  @override
  Future<Uint8List> decrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> envelope,
    required Uint8List key,
    required VaultEnvelopeExpectations expected,
  }) async {
    if (key.length != 32) {
      throw const FormatException('Vault envelope key must be 32 bytes');
    }
    assertVaultEnvelopeBindings(profile, envelope);
    assertVaultEnvelopeBindings(profile, expected.aadContext);
    final aad = encodeVaultAad(profile, envelope);
    final expectedAad = encodeVaultAad(profile, expected.aadContext);
    if (!VaultProtocolBytes.constantTimeEquals(aad, expectedAad)) {
      throw const FormatException(
        'Vault envelope authenticated context mismatch',
      );
    }
    final header = (envelope['header'] as Map).cast<String, Object?>();
    final generation = header['memberKeyGeneration'];
    if (generation is! int ||
        generation < expected.minimumMemberKeyGeneration) {
      throw const FormatException('stale key generation');
    }
    final nonceValue = header['nonce'];
    if (nonceValue is! String) throw const FormatException('missing nonce');
    final nonce = VaultProtocolBytes.base64UrlDecode(nonceValue);
    if (nonce.length != 24) {
      throw const FormatException('Vault envelope nonce must be 24 bytes');
    }
    final encodedCiphertext =
        envelope['ciphertext'] ?? envelope['wrappedEntryDekByVk'];
    if (encodedCiphertext is! String) {
      throw const FormatException('missing Vault ciphertext');
    }
    final ciphertext = VaultProtocolBytes.base64UrlDecode(
      encodedCiphertext,
      maximumBytes: _maximumCiphertextBytes[profile],
    );
    try {
      return core.xchachaOpen(
        ciphertext: ciphertext,
        aad: aad,
        nonce: nonce,
        key: key,
      );
    } on core.PalladinCryptoException {
      throw const FormatException('Vault envelope authentication failed');
    } finally {
      nonce.fillRange(0, nonce.length, 0);
      ciphertext.fillRange(0, ciphertext.length, 0);
      aad.fillRange(0, aad.length, 0);
      expectedAad.fillRange(0, expectedAad.length, 0);
    }
  }

  @override
  Future<Map<String, String>> encrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> context,
    required Uint8List plaintext,
    required Uint8List key,
  }) async {
    if (key.length != 32) {
      throw const FormatException('Vault envelope key must be 32 bytes');
    }
    if (plaintext.length + 16 > _maximumCiphertextBytes[profile]!) {
      throw const FormatException('Vault plaintext exceeds envelope limit');
    }
    assertVaultEnvelopeBindings(profile, context);
    final aad = encodeVaultAad(profile, context);
    final message = Uint8List.fromList(plaintext);
    final nonce = core.randomBytes(length: 24);
    try {
      final ciphertext = core.xchachaSeal(
        plaintext: message,
        aad: aad,
        nonce: nonce,
        key: key,
      );
      return {
        'nonce': VaultProtocolBytes.base64UrlEncode(nonce),
        'ciphertext': VaultProtocolBytes.base64UrlEncode(ciphertext),
      };
    } finally {
      message.fillRange(0, message.length, 0);
      nonce.fillRange(0, nonce.length, 0);
      aad.fillRange(0, aad.length, 0);
    }
  }

  Future<Uint8List> openPackage({
    required Uint8List ciphertext,
    required Uint8List recipientPublicKey,
    required Uint8List recipientPrivateKey,
  }) async {
    if (recipientPublicKey.length != 32 || recipientPrivateKey.length != 32) {
      throw const FormatException('invalid recipient key length');
    }
    final overhead = 48;
    if (ciphertext.length <= overhead ||
        ciphertext.length > _maximumSealedPlaintextBytes + overhead) {
      throw const FormatException('sealed Vault package exceeds limits');
    }
    try {
      return core.boxSealOpen(
        sealed: ciphertext,
        publicKey: recipientPublicKey,
        privateKey: recipientPrivateKey,
      );
    } on core.PalladinCryptoException {
      throw const FormatException('sealed Vault package authentication failed');
    } finally {}
  }
}
