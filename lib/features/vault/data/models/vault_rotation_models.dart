import '../../../../core/crypto/key_wrapper/key_wrapper.dart' show WrapperSuite;
import '../../../../core/crypto/signature/signature_suite.dart'
    show SigningKeyPublication;

final class VaultKeyEpochModel {
  const VaultKeyEpochModel({
    required this.vaultKeyVersion,
    required this.vdkVersion,
    required this.agentMessageKeyVersion,
    required this.manifestSigningKeyVersion,
  });

  final int vaultKeyVersion;
  final int vdkVersion;
  final int agentMessageKeyVersion;
  final int manifestSigningKeyVersion;

  @override
  bool operator ==(Object other) =>
      other is VaultKeyEpochModel &&
      vaultKeyVersion == other.vaultKeyVersion &&
      vdkVersion == other.vdkVersion &&
      agentMessageKeyVersion == other.agentMessageKeyVersion &&
      manifestSigningKeyVersion == other.manifestSigningKeyVersion;

  @override
  int get hashCode => Object.hash(
    vaultKeyVersion,
    vdkVersion,
    agentMessageKeyVersion,
    manifestSigningKeyVersion,
  );
}

final class RotationMemberRecipient {
  const RotationMemberRecipient({
    required this.memberId,
    required this.recipientKeyVersion,
    required this.recipientKeyFingerprint,
    required this.publicKey,
    required this.keySuite,
  });

  final String memberId;
  final int recipientKeyVersion;
  final String recipientKeyFingerprint;
  final String publicKey;

  /// Suite of [publicKey] from the authenticated key directory.
  final WrapperSuite keySuite;
}

final class RotationFullGrantRecipient {
  const RotationFullGrantRecipient({
    required this.grantId,
    required this.agentId,
    required this.agentAccessEpoch,
    required this.recipientKeyVersion,
    required this.recipientKeyFingerprint,
    required this.publicKey,
    required this.keySuite,
  });

  final String grantId;
  final String agentId;
  final int agentAccessEpoch;
  final int recipientKeyVersion;
  final String recipientKeyFingerprint;
  final String publicKey;

  /// Suite of [publicKey] from the authenticated key directory.
  final WrapperSuite keySuite;
}

final class RotationAgentRecipient {
  const RotationAgentRecipient({
    required this.agentId,
    required this.publicKey,
    required this.keySuite,
    required this.ed25519PublicKey,
    required this.recipientKeyVersion,
    this.agentSigningKey,
    this.manifestRevision,
  });

  final String agentId;
  final String publicKey;

  /// Suite of [publicKey] from the authenticated key directory.
  final WrapperSuite keySuite;
  final String ed25519PublicKey;

  /// The Agent's current signing key publication; a hybrid VaultManifest
  /// names it. Absent or unreadable refuses a hybrid manifest.
  final SigningKeyPublication? agentSigningKey;
  final int recipientKeyVersion;
  final String? manifestRevision;
}
