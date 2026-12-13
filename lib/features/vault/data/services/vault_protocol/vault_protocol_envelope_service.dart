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
  /// A fresh key of [kind] (`vault-key`, `vault-discovery-key`, `entry-key`);
  /// the caller owns it.
  Future<core.SecretKeyHandle> randomKey(String kind);

  Future<Uint8List> decrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> envelope,
    required core.SecretKeyHandle key,
    required VaultEnvelopeExpectations expected,
  });

  Future<Map<String, String>> encrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> context,
    required Uint8List plaintext,
    required core.SecretKeyHandle key,
  });

  /// [decrypt] of an envelope carrying a key, into a handle of [kind] owned
  /// by the caller; the key bytes never reach Dart.
  Future<core.SecretKeyHandle> decryptKey({
    required VaultAadProfile profile,
    required Map<String, Object?> envelope,
    required core.SecretKeyHandle key,
    required VaultEnvelopeExpectations expected,
    required String kind,
  });

  /// [encrypt] of [wrapped] (a DEK or VDK) under [key].
  Future<Map<String, String>> encryptKey({
    required VaultAadProfile profile,
    required Map<String, Object?> context,
    required core.SecretKeyHandle wrapped,
    required core.SecretKeyHandle key,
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
  Future<core.SecretKeyHandle> randomKey(String kind) async =>
      core.SecretKeyHandle.generate(kindName: kind);

  @override
  Future<Uint8List> decrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> envelope,
    required core.SecretKeyHandle key,
    required VaultEnvelopeExpectations expected,
  }) async {
    try {
      return core.decryptVaultEnvelope(
        profile: profile.wireName,
        envelopeJson: jsonEncode(envelope),
        key: key,
        expectedContextJson: jsonEncode(expected.aadContext),
        minimumGenerationJson: jsonEncode(expected.minimumMemberKeyGeneration),
      );
    } on core.PalladinCryptoException catch (error) {
      throw FormatException(error.message);
    }
  }

  @override
  Future<Map<String, String>> encrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> context,
    required Uint8List plaintext,
    required core.SecretKeyHandle key,
  }) async {
    try {
      final sealed = core.encryptVaultEnvelope(
        profile: profile.wireName,
        contextJson: jsonEncode(context),
        plaintext: plaintext,
        key: key,
      );
      return {'nonce': sealed.nonce, 'ciphertext': sealed.ciphertext};
    } on core.PalladinCryptoException catch (error) {
      throw FormatException(error.message);
    }
  }

  @override
  Future<core.SecretKeyHandle> decryptKey({
    required VaultAadProfile profile,
    required Map<String, Object?> envelope,
    required core.SecretKeyHandle key,
    required VaultEnvelopeExpectations expected,
    required String kind,
  }) async {
    try {
      return core.decryptVaultEnvelopeKey(
        profile: profile.wireName,
        envelopeJson: jsonEncode(envelope),
        key: key,
        expectedContextJson: jsonEncode(expected.aadContext),
        minimumGenerationJson: jsonEncode(expected.minimumMemberKeyGeneration),
        kind: kind,
      );
    } on core.PalladinCryptoException catch (error) {
      throw FormatException(error.message);
    }
  }

  @override
  Future<Map<String, String>> encryptKey({
    required VaultAadProfile profile,
    required Map<String, Object?> context,
    required core.SecretKeyHandle wrapped,
    required core.SecretKeyHandle key,
  }) async {
    try {
      final sealed = core.encryptVaultEnvelopeKey(
        profile: profile.wireName,
        contextJson: jsonEncode(context),
        wrapped: wrapped,
        key: key,
      );
      return {'nonce': sealed.nonce, 'ciphertext': sealed.ciphertext};
    } on core.PalladinCryptoException catch (error) {
      throw FormatException(error.message);
    }
  }
}
