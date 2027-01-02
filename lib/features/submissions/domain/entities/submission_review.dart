import '../../../vault/domain/entities/custom_field.dart';
import '../../../vault/domain/entities/totp_config.dart';

/// Structural Agent submission row from the authorized submissions list. It
/// carries no plaintext; the website host is resolved only after unlock.
enum SubmissionKind { newEntry, passwordUpdate, unknown }

enum SubmissionEntryType { credential, key, unknown }

enum SubmissionListState { pending, trashed }

class SubmissionListItem {
  const SubmissionListItem({
    required this.submissionId,
    required this.agentId,
    required this.agentName,
    required this.kind,
    required this.entryType,
    required this.createdAt,
    this.suggestedVaultId,
  });

  final String submissionId;
  final String agentId;
  final String agentName;
  final SubmissionKind kind;
  final SubmissionEntryType entryType;
  final DateTime createdAt;
  final String? suggestedVaultId;
}

/// One proposed custom field. Concealed values are revealed on demand.
class SubmissionCustomField {
  const SubmissionCustomField({
    required this.id,
    required this.type,
    this.value = '',
    this.totp,
    this.label,
  });

  final String id;

  /// Null when an update changes an existing field without renaming it.
  final String? label;
  final CustomFieldType type;
  final String value;

  /// Set only for [CustomFieldType.totp].
  final TotpConfig? totp;
}

/// The Entry an update submission targets, as signed by the Agent and
/// presented from the local Member index.
class SubmissionTargetEntry {
  const SubmissionTargetEntry({
    required this.entryId,
    required this.vaultId,
    this.label,
    this.icon,
  });

  final String entryId;
  final String vaultId;

  /// Null when the Entry is not in this Member's local index.
  final String? label;

  /// Member-index icon reference of the existing Entry.
  final String? icon;
}

/// Names of one submission for its Inbox card, read from the verified payload
/// and the local Member index. Memory-only, unlock-scoped.
class SubmissionCardLabels {
  const SubmissionCardLabels({this.entryLabel, this.host, this.target});

  final String? entryLabel;
  final String? host;

  /// The existing Entry an update proposes to change.
  final SubmissionTargetEntry? target;
}

/// Locally verified and decrypted Agent submission, held in memory only for
/// the review screen. Plaintext never leaves the device or reaches logs.
class SubmissionReview {
  const SubmissionReview({
    required this.submissionId,
    required this.agentId,
    required this.agentName,
    required this.kind,
    required this.entryType,
    required this.createdAt,
    required this.canCreate,
    required this.replacesSecret,
    this.agentIconKey,
    this.agentIconColor,
    this.label,
    this.description,
    this.username,
    this.password,
    this.value,
    this.url,
    this.notes,
    this.customFields = const [],
    this.suggestedVaultId,
    this.target,
  });

  final String submissionId;
  final String agentId;
  final String agentName;
  final String? agentIconKey;
  final String? agentIconColor;
  final SubmissionKind kind;
  final SubmissionEntryType entryType;
  final DateTime createdAt;
  final String? label;
  final String? description;
  final String? username;
  final String? password;
  final String? value;
  final String? url;
  final String? notes;
  final List<SubmissionCustomField> customFields;
  final String? suggestedVaultId;

  /// Present for a password update: the Entry the Agent proposes to change.
  final SubmissionTargetEntry? target;

  /// A sparse payload cannot be saved as a new Entry.
  final bool canCreate;

  /// The update replaces a secret the Agent has probably already changed.
  final bool replacesSecret;
}

/// Existing access of the submitting Agent to the approval target. Covered
/// targets get no second grant.
enum SubmissionAgentAccess { none, fullVault, entry }

/// Where an approval was saved.
class SubmissionApproval {
  const SubmissionApproval({required this.vaultId, required this.entryId});

  final String vaultId;
  final String entryId;
}

enum SubmissionErrorKind {
  /// The Vault locked or the session changed while the operation ran.
  locked,

  /// The submission is no longer pending (decided here or elsewhere).
  decided,

  /// This member's approver keys are not ready; Deny still works.
  approverKeysUnavailable,

  /// The submission, a Vault or an Entry failed an independent binding check.
  unverified,

  /// The target Entry moved past the signed revision.
  staleTarget,

  /// The target Entry has a different type than the proposal.
  typeMismatch,

  /// A secret is not in Unicode NFC and cannot be stored unchanged.
  secretNotNfc,

  /// The Agent already received access concurrently.
  agentHasAccess,

  /// Vault management permission is missing.
  forbidden,
  network,
  unknown,
}

class SubmissionException implements Exception {
  const SubmissionException(this.kind);

  final SubmissionErrorKind kind;

  @override
  String toString() => 'SubmissionException(${kind.name})';
}
