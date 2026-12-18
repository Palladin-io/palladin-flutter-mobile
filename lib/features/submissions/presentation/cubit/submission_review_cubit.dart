import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../vault/data/services/member_sync_service.dart';
import '../../../vault/domain/entities/member_index_entry.dart';
import '../../../vault/domain/entities/vault_entity.dart';
import '../../data/services/submission_secret.dart';
import '../../domain/entities/submission_review.dart';
import '../../domain/repositories/submission_review_repository.dart';

sealed class SubmissionReviewState {
  const SubmissionReviewState();
}

final class SubmissionReviewLoading extends SubmissionReviewState {
  const SubmissionReviewLoading();
}

/// The submission could not be opened; only Deny remains available.
final class SubmissionReviewUnavailable extends SubmissionReviewState {
  const SubmissionReviewUnavailable(this.kind);
  final SubmissionErrorKind kind;
}

/// A locally verified submission. Plaintext lives only in this state.
final class SubmissionReviewReady extends SubmissionReviewState {
  const SubmissionReviewReady({
    required this.review,
    this.access,
    this.accessFailed = false,
    this.duplicate,
    this.busy = false,
    this.conflict,
  });

  final SubmissionReview review;

  /// Existing Agent access to the target; null while loading or unknown.
  final SubmissionAgentAccess? access;
  final bool accessFailed;

  /// A local Entry with the same HTTPS host and username, if any.
  final SubmissionDuplicate? duplicate;
  final bool busy;

  /// The last decision failure the reviewer must resolve.
  final SubmissionErrorKind? conflict;

  SubmissionReviewReady copyWith({
    SubmissionAgentAccess? access,
    bool clearAccess = false,
    bool? accessFailed,
    SubmissionDuplicate? duplicate,
    bool? busy,
    SubmissionErrorKind? conflict,
    bool clearConflict = false,
  }) => SubmissionReviewReady(
    review: review,
    access: clearAccess ? null : access ?? this.access,
    accessFailed: accessFailed ?? (clearAccess ? false : this.accessFailed),
    duplicate: duplicate ?? this.duplicate,
    busy: busy ?? this.busy,
    conflict: clearConflict ? null : conflict ?? this.conflict,
  );
}

/// The case is closed for this screen: decided here, elsewhere or locked.
final class SubmissionReviewClosed extends SubmissionReviewState {
  const SubmissionReviewClosed(this.outcome, {this.approval});
  final SubmissionReviewOutcome outcome;
  final SubmissionApproval? approval;
}

enum SubmissionReviewOutcome { approved, denied, decidedElsewhere, locked }

class SubmissionDuplicate {
  const SubmissionDuplicate({required this.label, required this.vaultName});
  final String label;
  final String vaultName;
}

/// Review and decision of one pending Agent submission.
class SubmissionReviewCubit extends Cubit<SubmissionReviewState> {
  SubmissionReviewCubit({
    required this.submissionId,
    required this._repository,
    required this._index,
    required this._memberKey,
    required Stream<void> sessionEnded,
  }) : super(const SubmissionReviewLoading()) {
    _sessionEnded = sessionEnded.listen((_) => lock());
  }

  final String submissionId;
  final SubmissionReviewRepository _repository;
  final MemberIndexReader _index;

  /// The current unlocked Member key, or null when locked.
  final core.SecretKeyHandle? Function() _memberKey;
  late final StreamSubscription<void> _sessionEnded;
  int _accessRequest = 0;

  Future<void> load({List<VaultEntity> vaults = const []}) async {
    final key = _memberKey();
    if (key == null) return lock();
    emit(const SubmissionReviewLoading());
    try {
      final review = await _repository.open(
        submissionId,
        memberPrivateKey: key,
      );
      if (isClosed || !identical(_memberKey(), key)) return;
      emit(SubmissionReviewReady(review: review));
      if (review.kind == SubmissionKind.passwordUpdate) {
        final target = review.target;
        if (target != null) {
          unawaited(loadAccess(target.vaultId, entryId: target.entryId));
        }
      } else {
        unawaited(_findDuplicate(review, vaults));
      }
    } on SubmissionException catch (error) {
      if (isClosed) return;
      switch (error.kind) {
        case SubmissionErrorKind.locked:
          lock();
        case SubmissionErrorKind.decided:
          emit(
            const SubmissionReviewClosed(
              SubmissionReviewOutcome.decidedElsewhere,
            ),
          );
        default:
          emit(SubmissionReviewUnavailable(error.kind));
      }
    }
  }

  /// Existing access of the Agent to the chosen target, so a covered target
  /// gets no second grant and the reviewer sees what remains in place.
  Future<void> loadAccess(String vaultId, {String? entryId}) async {
    final current = state;
    if (current is! SubmissionReviewReady) return;
    final request = ++_accessRequest;
    emit(current.copyWith(clearAccess: true));
    try {
      final access = await _repository.agentAccess(
        agentId: current.review.agentId,
        vaultId: vaultId,
        entryId: entryId,
      );
      final latest = state;
      if (request != _accessRequest || latest is! SubmissionReviewReady) {
        return;
      }
      emit(latest.copyWith(access: access));
    } on SubmissionException {
      // Unknown coverage keeps Approve disabled until a retry succeeds.
      final latest = state;
      if (request == _accessRequest && latest is SubmissionReviewReady) {
        emit(latest.copyWith(accessFailed: true));
      }
    }
  }

  Future<void> approveNew({
    required String label,
    required String vaultId,
    required bool grantAgent,
    String? iconReference,
  }) => _decide(
    (key) => _repository.approveNewEntry(
      submissionId,
      label: label,
      vaultId: vaultId,
      grantAgent: grantAgent,
      iconReference: iconReference,
      memberPrivateKey: key,
    ),
  );

  Future<void> approveMcp({
    required String vaultId,
    required String keyLabel,
    required McpSubmissionGrant? grant,
    String? iconReference,
  }) => _decide(
    (key) => _repository.approveNewMcp(
      submissionId,
      vaultId: vaultId,
      keyLabel: keyLabel,
      grant: grant,
      iconReference: iconReference,
      memberPrivateKey: key,
    ),
  );

  Future<void> approveUpdate({required bool grantAgent}) => _decide(
    (key) => _repository.approveUpdate(
      submissionId,
      grantAgent: grantAgent,
      memberPrivateKey: key,
    ),
  );

  Future<void> deny() async {
    final current = state;
    if (current is SubmissionReviewReady) {
      if (current.busy) return;
      emit(current.copyWith(busy: true));
    }
    try {
      await _repository.deny(submissionId);
      if (!isClosed) {
        emit(const SubmissionReviewClosed(SubmissionReviewOutcome.denied));
      }
    } on SubmissionException catch (error) {
      _fail(error.kind);
    }
  }

  Future<void> _decide(
    Future<SubmissionApproval> Function(core.SecretKeyHandle key) action,
  ) async {
    final current = state;
    final key = _memberKey();
    if (current is! SubmissionReviewReady || current.busy) return;
    if (key == null) return lock();
    emit(current.copyWith(busy: true, clearConflict: true));
    try {
      final approval = await action(key);
      if (!isClosed) {
        emit(
          SubmissionReviewClosed(
            SubmissionReviewOutcome.approved,
            approval: approval,
          ),
        );
      }
    } on SubmissionException catch (error) {
      _fail(error.kind);
    }
  }

  void _fail(SubmissionErrorKind kind) {
    if (isClosed) return;
    switch (kind) {
      case SubmissionErrorKind.locked:
        lock();
      case SubmissionErrorKind.decided:
        emit(
          const SubmissionReviewClosed(
            SubmissionReviewOutcome.decidedElsewhere,
          ),
        );
      default:
        final current = state;
        if (current is SubmissionReviewReady) {
          emit(current.copyWith(busy: false, conflict: kind));
        } else {
          emit(SubmissionReviewUnavailable(kind));
        }
    }
  }

  Future<void> _findDuplicate(
    SubmissionReview review,
    List<VaultEntity> vaults,
  ) async {
    final host = submissionHost(review.url);
    final username = review.username;
    if (review.entryType != SubmissionEntryType.credential ||
        host == null ||
        username == null) {
      return;
    }
    for (final vault in vaults) {
      try {
        await _index.waitForCurrent(vault.id);
      } catch (_) {
        continue;
      }
      final match = _index
          .entries(vault.id)
          .where(
            (entry) =>
                entry.entryType == 1 &&
                entry.state == MemberEntryState.active &&
                !entry.corrupt &&
                entry.username == username &&
                entry.autofillDomains.contains(host),
          )
          .firstOrNull;
      final current = state;
      if (isClosed || current is! SubmissionReviewReady) return;
      if (match != null) {
        emit(
          current.copyWith(
            duplicate: SubmissionDuplicate(
              label: match.memberLabel,
              vaultName: vault.name,
            ),
          ),
        );
        return;
      }
    }
  }

  /// Lock or session change: plaintext leaves memory immediately.
  void lock() {
    if (isClosed) return;
    emit(const SubmissionReviewClosed(SubmissionReviewOutcome.locked));
  }

  @override
  Future<void> close() async {
    await _sessionEnded.cancel();
    return super.close();
  }
}
