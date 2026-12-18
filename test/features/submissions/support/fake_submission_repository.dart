import 'dart:async';

import 'package:mobile_palladin/features/submissions/domain/entities/submission_review.dart';
import 'package:mobile_palladin/features/submissions/domain/repositories/submission_review_repository.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

/// Memory-only repository for presentation tests; records decisions.
class FakeSubmissionRepository implements SubmissionReviewRepository {
  FakeSubmissionRepository({
    this.pending = const [],
    this.trashed = const [],
    this.reviews = const {},
    this.siteHosts = const {},
    this.access = SubmissionAgentAccess.none,
  });

  List<SubmissionListItem> pending;
  List<SubmissionListItem> trashed;
  Map<String, SubmissionReview> reviews;
  Map<String, String> siteHosts;
  SubmissionAgentAccess access;

  /// Thrown by the next open, approval or deny when set.
  SubmissionException? failure;
  Completer<void>? openGate;
  Completer<void>? sitesGate;
  final calls = <String>[];
  int clears = 0;

  @override
  Future<List<SubmissionListItem>> list(SubmissionListState state) async =>
      state == SubmissionListState.pending ? pending : trashed;

  @override
  Future<SubmissionReview> open(
    String submissionId, {
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    calls.add('open:$submissionId');
    await openGate?.future;
    _throwIfFailing();
    return reviews[submissionId]!;
  }

  @override
  Future<Map<String, String>> sites(
    List<String> submissionIds, {
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    await sitesGate?.future;
    return {
      for (final id in submissionIds)
        if (siteHosts.containsKey(id)) id: siteHosts[id]!,
    };
  }

  @override
  Future<SubmissionAgentAccess> agentAccess({
    required String agentId,
    required String vaultId,
    String? entryId,
  }) async {
    calls.add('access:$vaultId:${entryId ?? ''}');
    return access;
  }

  @override
  Future<SubmissionApproval> approveNewEntry(
    String submissionId, {
    required String label,
    required String vaultId,
    required bool grantAgent,
    String? iconReference,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    calls.add('approveNew:$submissionId:$label:$vaultId:$grantAgent');
    _throwIfFailing();
    return SubmissionApproval(vaultId: vaultId, entryId: 'entry-new');
  }

  @override
  Future<SubmissionApproval> approveNewMcp(
    String submissionId, {
    required String vaultId,
    required String keyLabel,
    required McpSubmissionGrant? grant,
    String? iconReference,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    calls.add(
      'approveMcp:$submissionId:$vaultId:$keyLabel:'
      '${grant?.scope.kind.name}:${grant?.expiresAt != null}',
    );
    _throwIfFailing();
    return SubmissionApproval(vaultId: vaultId, entryId: 'mcp-new');
  }

  @override
  Future<SubmissionApproval> approveUpdate(
    String submissionId, {
    required bool grantAgent,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    calls.add('approveUpdate:$submissionId:$grantAgent');
    _throwIfFailing();
    final target = reviews[submissionId]!.target!;
    return SubmissionApproval(vaultId: target.vaultId, entryId: target.entryId);
  }

  @override
  Future<void> deny(String submissionId) async {
    calls.add('deny:$submissionId');
    _throwIfFailing();
  }

  @override
  Future<void> restore(String submissionId) async {
    calls.add('restore:$submissionId');
    _throwIfFailing();
  }

  @override
  void clear() => clears++;

  void _throwIfFailing() {
    final error = failure;
    if (error != null) {
      failure = null;
      throw error;
    }
  }
}
