import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_aad.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';

/// Pre-switch Dart envelope logic, kept only as the differential gate's
/// reference (CVT-690); removed in the commit after the switch.
final class ReferenceVaultEnvelopeService implements VaultEnvelopeCryptography {
  const ReferenceVaultEnvelopeService();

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
}
