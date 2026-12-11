import '../entities/submission_review.dart';

/// Agent submission review boundary. A new Entry and a password update are
/// separate approvals because they produce different cryptographic writes.
abstract interface class SubmissionReviewRepository {
  Future<SubmissionReview> open(String submissionId);

  Future<void> approveNewEntry(
    String submissionId, {
    required String label,
    required String vaultId,
  });

  Future<void> approvePasswordUpdate(String submissionId);

  Future<void> deny(String submissionId);

  Future<void> restore(String submissionId);
}
