import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../entities/submission_review.dart';

/// Agent submission review boundary. The interactive preview and widget tests
/// substitute it. A new Entry and an update are separate approvals because
/// they produce different cryptographic writes.
abstract interface class SubmissionReviewRepository {
  Future<List<SubmissionListItem>> list(SubmissionListState state);

  /// Verifies and decrypts one pending submission with the unlocked Member
  /// key. The result lives only in memory and is dropped by [clear].
  Future<SubmissionReview> open(
    String submissionId, {
    required core.SecretKeyHandle memberPrivateKey,
  });

  /// Website host of each listed pending submission this member can open.
  /// One unreadable submission never hides the others.
  Future<Map<String, String>> sites(
    List<String> submissionIds, {
    required core.SecretKeyHandle memberPrivateKey,
  });

  Future<SubmissionAgentAccess> agentAccess({
    required String agentId,
    required String vaultId,
    String? entryId,
  });

  Future<SubmissionApproval> approveNewEntry(
    String submissionId, {
    required String label,
    required String vaultId,
    required bool grantAgent,
    String? iconReference,
    required core.SecretKeyHandle memberPrivateKey,
  });

  /// Creates the proposed MCP server, the Key Entry of a submitted API key
  /// and, with [grant], the submitting Agent's access, in one request.
  Future<SubmissionApproval> approveNewMcp(
    String submissionId, {
    required String vaultId,
    required String keyLabel,
    required McpSubmissionGrant? grant,
    String? iconReference,
    required core.SecretKeyHandle memberPrivateKey,
  });

  Future<SubmissionApproval> approveUpdate(
    String submissionId, {
    required bool grantAgent,
    required core.SecretKeyHandle memberPrivateKey,
  });

  Future<void> deny(String submissionId);

  Future<void> restore(String submissionId);

  /// Drops verified plaintext and fences in-flight opens (lock, sign-out).
  void clear();
}
