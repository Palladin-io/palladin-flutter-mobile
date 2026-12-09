import 'package:palladin_crypto/palladin_crypto.dart' as core;

enum VaultKdfPurpose {
  memberVaultMetadata(1),
  memberIndex(2),
  memberSecret(3),
  agentDiscovery(4),
  encryptedAsset(5);

  const VaultKdfPurpose(this.id);
  final int id;
}

/// Parameters authenticated into the Vault protocol 2 projection KDF.
final class VaultKdfContext {
  const VaultKdfContext({
    required this.purpose,
    required this.resourceKind,
    required this.organizationId,
    required this.vaultId,
    required this.keyVersion,
    required this.memberKeyGeneration,
    this.entryId,
  });

  final VaultKdfPurpose purpose;
  final int resourceKind;
  final String organizationId;
  final String vaultId;
  final String? entryId;
  final int keyVersion;
  final int memberKeyGeneration;
}

/// Derives a projection key with the frozen HKDF-SHA-256 profile from the
/// borrowed [baseKey]; the caller owns the returned handle.
core.SecretKeyHandle deriveVaultProjectionKey(
  core.SecretKeyHandle baseKey,
  VaultKdfContext context,
) {
  try {
    return core.deriveVaultProjectionKey(
      baseKey: baseKey,
      resourceKind: context.resourceKind,
      organizationId: context.organizationId,
      vaultId: context.vaultId,
      entryId: context.entryId,
      keyVersion: context.keyVersion,
      memberKeyGeneration: context.memberKeyGeneration,
      purposeId: context.purpose.id,
    );
  } on core.PalladinCryptoException {
    throw const FormatException('Invalid Vault projection key context');
  }
}
