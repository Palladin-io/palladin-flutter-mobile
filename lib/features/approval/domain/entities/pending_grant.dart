import '../../../../core/crypto/signature/signature_suite.dart';
import '../../../agents/domain/entities/agent_key_protection.dart';
import '../../../grants/domain/entities/grant_method.dart';
import 'encrypted_reason.dart';

/// Domain entity for a pending grant request awaiting the owner's
/// approval, as surfaced by `GET /api/dashboard/pending-grants`
/// (cross-vault).
///
/// Carries the routing identifiers and the agent's public key needed to
/// produce the approval envelope — but never any secret material. The
/// agent public key is, by design, public (it only *seals* data to the
/// agent; it cannot decrypt anything).
class PendingGrant {
  const PendingGrant({
    required this.grantId,
    required this.vaultId,
    required this.agentId,
    required this.entryId,
    required this.agentPublicKey,
    required this.createdAt,
    this.vaultName,
    this.agentName,
    this.entryLabel,
    required this.encryptedReason,
    this.recipientAgentKeyVersion,
    this.requestedMethods = const [],
    this.isAgentRegistered = true,
    this.agentKeyProtection,
    this.agentSigningKey,
    this.mcpEntryId,
  });

  final String grantId;

  /// Set exactly for an `McpAccess` request, from the grant's type; it is
  /// reviewed on its own screen, never with the Entry approval sheet.
  final String? mcpEntryId;

  bool get isMcpAccess => mcpEntryId != null;
  final String vaultId;
  final String agentId;

  /// Target entry id — always present for a GRANULAR request (an agent
  /// always requests exactly one entry).
  final String entryId;

  /// Base64 X25519 public key of the requesting agent. Used to seal the
  /// per-grant DEK on approval.
  final String agentPublicKey;

  final String? vaultName;
  final String? agentName;
  final String? entryLabel;

  /// Requesting Agent's declared key protection; informational only.
  final AgentKeyProtection? agentKeyProtection;

  /// Ciphertext-only while listed/locked. Decrypted only in an ephemeral
  /// approval review after explicit unlock.
  final EncryptedReason? encryptedReason;

  final int? recipientAgentKeyVersion;

  /// The Agent's current signing key publication; the only authority that
  /// verifies its encrypted reason. Null when unavailable: approval refuses.
  final SigningKeyPublication? agentSigningKey;

  /// Methods the agent requested — used to pre-select the approval
  /// choices. Empty when the backend predates the methods feature.
  final List<GrantMethod> requestedMethods;

  /// Whether the requesting agent is already enrolled in the system.
  ///
  /// `false` surfaces the "unknown agent" dashboard state, where the owner
  /// can register the agent and approve access in one flow. Defaults to
  /// `true` for backward compatibility with backends that predate the
  /// `agentRegistered` field.
  final bool isAgentRegistered;

  final DateTime createdAt;
}
