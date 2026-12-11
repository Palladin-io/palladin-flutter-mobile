/// Locally verified and decrypted Agent submission, held in memory only for
/// the review screen. Plaintext never leaves the device or reaches logs.
enum SubmissionKind { newEntry, passwordUpdate }

enum SubmissionEntryType { credential, key }

class SubmissionTargetEntry {
  const SubmissionTargetEntry({
    required this.entryId,
    required this.vaultId,
    required this.label,
    this.icon,
  });

  final String entryId;
  final String vaultId;
  final String label;

  /// Member-index icon reference of the existing Entry.
  final String? icon;
}

class SubmissionReview {
  const SubmissionReview({
    required this.submissionId,
    required this.agentId,
    required this.agentName,
    required this.kind,
    required this.entryType,
    required this.createdAt,
    this.agentIconKey,
    this.agentIconColor,
    this.label,
    this.username,
    this.password,
    this.value,
    this.url,
    this.notes,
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
  final String? username;
  final String? password;
  final String? value;
  final String? url;
  final String? notes;
  final String? suggestedVaultId;

  /// Present for a password update: the Entry the Agent proposes to change.
  final SubmissionTargetEntry? target;
}
