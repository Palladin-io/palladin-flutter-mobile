import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

enum VaultPublicKeyKind {
  agentEncryption(1),
  agentSigning(2),
  vaultSigning(3),
  vaultAgentMessage(4),
  memberEncryption(5);

  const VaultPublicKeyKind(this.id);
  final int id;

  /// Parses the closed backend JSON enum contract while retaining support for
  /// the numeric protocol representation used by native fixtures and AAD.
  static VaultPublicKeyKind parseWire(Object? value) {
    if (value is String) {
      return VaultPublicKeyKind.values.firstWhere(
        (kind) => kind.name == value,
        orElse: () =>
            throw const FormatException('Unsupported Vault public key kind'),
      );
    }
    if (value is int) {
      return VaultPublicKeyKind.values.firstWhere(
        (kind) => kind.id == value,
        orElse: () =>
            throw const FormatException('Unsupported Vault public key kind'),
      );
    }
    throw const FormatException('Malformed Vault public key kind');
  }
}

/// Computes the domain-separated SHA-256 fingerprint of a raw public key.
Uint8List vaultPublicKeyFingerprint(
  VaultPublicKeyKind kind,
  Uint8List publicKey,
) {
  try {
    return core.vaultPublicKeyFingerprint(
      keyKind: kind.id,
      publicKey: publicKey,
    );
  } on core.PalladinCryptoException {
    throw const FormatException('Vault public key must be 32 raw bytes');
  }
}
