import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'vault_protocol_aad.dart';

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
    final handle = _keyHandle(key);
    try {
      return core.decryptVaultEnvelope(
        profile: profile.wireName,
        envelopeJson: jsonEncode(envelope),
        key: handle,
        expectedContextJson: jsonEncode(expected.aadContext),
        minimumGenerationJson: jsonEncode(expected.minimumMemberKeyGeneration),
      );
    } on core.PalladinCryptoException catch (error) {
      throw FormatException(error.message);
    } finally {
      handle.dispose();
    }
  }

  @override
  Future<Map<String, String>> encrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> context,
    required Uint8List plaintext,
    required Uint8List key,
  }) async {
    final handle = _keyHandle(key);
    try {
      final sealed = core.encryptVaultEnvelope(
        profile: profile.wireName,
        contextJson: jsonEncode(context),
        plaintext: plaintext,
        key: handle,
      );
      return {'nonce': sealed.nonce, 'ciphertext': sealed.ciphertext};
    } on core.PalladinCryptoException catch (error) {
      throw FormatException(error.message);
    } finally {
      handle.dispose();
    }
  }

  // Transitional (decision 34): Vault keys become handles in the next step.
  static core.SecretKeyHandle _keyHandle(Uint8List key) {
    if (key.length != 32) {
      throw const FormatException('Vault envelope key must be 32 bytes');
    }
    return core.SecretKeyHandle.importBytes(
      kindName: 'vault-key',
      bytes: Uint8List.fromList(key),
    );
  }
}
