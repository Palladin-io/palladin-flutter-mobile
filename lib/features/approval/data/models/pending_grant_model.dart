import '../../../../core/crypto/signature/signature_suite.dart';
import '../../../agents/domain/entities/agent_key_protection.dart';
import '../../../grants/domain/entities/grant_method.dart';
import '../../domain/entities/pending_grant.dart';
import '../../domain/entities/encrypted_reason.dart';
import 'encrypted_reason_model.dart';

/// DTO for a pending grant returned by `GET /api/dashboard/pending-grants`.
///
/// camelCase keys to match the .NET API. The `agentPublicKey` is the only
/// "key" field and is public by definition — it can only seal data *to*
/// the agent, never decrypt.
class PendingGrantModel {
  const PendingGrantModel({
    required this.grantId,
    required this.vaultId,
    required this.agentId,
    required this.entryId,
    required this.agentPublicKey,
    required this.createdAt,
    this.vaultName,
    this.agentName,
    this.agentKeyProtection,
    this.entryLabel,
    required this.encryptedReason,
    this.recipientAgentKeyVersion,
    this.methods,
    this.isAgentRegistered = true,
    this.agentSigningKey,
    this.mcpEntryId,
  });

  final String grantId;

  /// The server of an `McpAccess` request; null for every other grant type.
  final String? mcpEntryId;
  final String vaultId;
  final String agentId;
  final String entryId;
  final String agentPublicKey;
  final String createdAt;
  final String? vaultName;
  final String? agentName;
  final AgentKeyProtection? agentKeyProtection;
  final String? entryLabel;
  final EncryptedReason? encryptedReason;
  final int? recipientAgentKeyVersion;
  final SigningKeyPublication? agentSigningKey;

  /// Combined-flags string the agent requested, e.g. "get, exec".
  final String? methods;

  /// Whether the requesting agent is already enrolled. Defaults to `true`
  /// when the backend omits `agentRegistered`.
  final bool isAgentRegistered;

  factory PendingGrantModel.fromJson(Map<String, dynamic> json) {
    return PendingGrantModel(
      // Tolerate both `grantId` and `id` keys.
      grantId: (json['grantId'] ?? json['id']) as String,
      vaultId: json['vaultId'] as String,
      agentId: json['agentId'] as String,
      entryId: json['entryId'] as String,
      agentPublicKey: json['agentPublicKey'] as String,
      createdAt: json['createdAt'] as String,
      vaultName: json['vaultName'] as String?,
      agentName: json['agentName'] as String?,
      agentKeyProtection: AgentKeyProtection.fromWire(
        json['agentKeyProtection'],
      ),
      entryLabel: json['entryLabel'] as String?,
      encryptedReason: _encryptedReason(json),
      recipientAgentKeyVersion: json['recipientAgentKeyVersion'] as int?,
      methods: _methods(json['methods']),
      isAgentRegistered: json['agentRegistered'] as bool? ?? true,
      agentSigningKey: SigningKeyPublication.tryFromJson(
        json['agentSigningKey'],
      ),
      // The grant type is the discriminator; the field alone is not.
      mcpEntryId: json['type'] == 'mcpAccess'
          ? json['mcpEntryId'] as String
          : null,
    );
  }

  PendingGrant toEntity() {
    return PendingGrant(
      grantId: grantId,
      vaultId: vaultId,
      agentId: agentId,
      entryId: entryId,
      agentPublicKey: agentPublicKey,
      // The locked/push list remains structural. Canonical display metadata is
      // resolved only inside the explicit unlocked approval review.
      vaultName: null,
      agentName: null,
      entryLabel: null,
      encryptedReason: encryptedReason,
      recipientAgentKeyVersion: recipientAgentKeyVersion,
      requestedMethods: parseGrantMethods(methods),
      isAgentRegistered: isAgentRegistered,
      agentKeyProtection: agentKeyProtection,
      agentSigningKey: agentSigningKey,
      mcpEntryId: mcpEntryId,
      createdAt: DateTime.parse(createdAt).toLocal(),
    );
  }

  static String? _methods(Object? value) => switch (value) {
    String value => value,
    int value => [
      if ((value & 1) != 0) 'get',
      if ((value & 2) != 0) 'exec',
      if ((value & 4) != 0) 'inject',
    ].join(', '),
    _ => null,
  };

  // A missing or unreadable reason makes this request unavailable for approval,
  // not unavailable for listing. Authentication happens in the review service.
  static EncryptedReason? _encryptedReason(Map<String, dynamic> grant) {
    try {
      return EncryptedReasonModel.fromJson(grant['encryptedReason']);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }
}
