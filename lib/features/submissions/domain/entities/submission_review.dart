import '../../../mcp/domain/entities/mcp_server.dart';

/// Structural Agent submission row from the authorized submissions list. It
/// carries no plaintext; the website host is resolved only after unlock.
enum SubmissionKind { newEntry, passwordUpdate, unknown }

enum SubmissionEntryType { credential, key, mcp, unknown }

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
    required this.value,
    this.label,
  });

  final String id;
  final String? label;

  /// `text`, `multiline`, `concealed` or `totp` (value is the TOTP secret).
  final String type;
  final String value;

  bool get concealed => type == 'concealed' || type == 'totp';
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
    this.mcp,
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

  /// Present for a proposed MCP server, which has its own approval.
  final McpSubmission? mcp;
}

/// A proposed MCP server as the member reviews it. Tokens, the API key and
/// extra header values stay in the opened payload; an approval opens it again.
class McpSubmission {
  const McpSubmission({
    required this.host,
    required this.address,
    required this.authKind,
    required this.account,
    required this.signInHost,
    required this.keyHeader,
    required this.extraHeaderNames,
    required this.tools,
    required this.skippedToolCount,
    required this.agentCanReceiveAccess,
  });

  final String host;

  /// Without query values, which can be private.
  final String address;
  final McpAuthKind authKind;

  /// The account the Agent names for an OAuth sign-in; nothing confirms it.
  /// Null when the Agent names none.
  final String? account;

  /// Only when sign-in happens on another host than the server's.
  final String? signInHost;
  final String? keyHeader;
  final List<String> extraHeaderNames;
  final List<McpTool> tools;
  final int skippedToolCount;

  /// The submitting Agent is active with a key that can receive access.
  final bool agentCanReceiveAccess;
}

/// The access a member gives the submitting Agent with a new MCP server.
class McpSubmissionGrant {
  const McpSubmissionGrant({
    required this.scope,
    this.expiresAt,
    this.queryLimit,
  });

  final McpGrantScope scope;
  final DateTime? expiresAt;
  final int? queryLimit;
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

  /// The Agent has no current key to receive access.
  agentUnavailable,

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
