import 'dart:async';
import 'dart:math';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/utils/app_logger.dart';
import '../../data/repositories/agent_pairing_repository.dart';
import '../../domain/agent_pairing_metadata.dart';
import '../../domain/entities/agent_pairing.dart';

/// API key the approved Agent is bound to.
sealed class AgentPairingKeyChoice {
  const AgentPairingKeyChoice();
}

final class ExistingPairingKey extends AgentPairingKeyChoice {
  const ExistingPairingKey(this.apiKeyId);
  final String apiKeyId;
}

final class NewPairingKey extends AgentPairingKeyChoice {
  const NewPairingKey(this.name);
  final String name;
}

enum AgentPairingOutcome { approved, rejected, expired }

enum AgentPairingAction { approving, rejecting }

sealed class AgentPairingState {
  const AgentPairingState();
}

final class AgentPairingLoading extends AgentPairingState {
  const AgentPairingLoading();
}

final class AgentPairingLoadFailed extends AgentPairingState {
  const AgentPairingLoadFailed({required this.unavailable});

  /// 404 or an invalid link: the request no longer exists for this member.
  final bool unavailable;
}

final class AgentPairingReady extends AgentPairingState {
  const AgentPairingReady({
    required this.claim,
    required this.initialDisplayName,
    this.fallbackNameUnavailable = false,
    this.action,
    this.nameConflict = false,
    this.actionError,
  });

  final AgentPairingClaim claim;
  final String initialDisplayName;

  /// Every suggested name was taken; the member must type one.
  final bool fallbackNameUnavailable;
  final AgentPairingAction? action;
  final bool nameConflict;
  final AgentPairingErrorKind? actionError;

  AgentPairingReady copyWith({
    AgentPairingAction? action,
    bool clearAction = false,
    bool? nameConflict,
    AgentPairingErrorKind? actionError,
    bool clearActionError = false,
  }) => AgentPairingReady(
    claim: claim,
    initialDisplayName: initialDisplayName,
    fallbackNameUnavailable: fallbackNameUnavailable,
    action: clearAction ? null : action ?? this.action,
    nameConflict: nameConflict ?? this.nameConflict,
    actionError: clearActionError ? null : actionError ?? this.actionError,
  );
}

final class AgentPairingFinished extends AgentPairingState {
  const AgentPairingFinished(this.outcome, {this.agentId});
  final AgentPairingOutcome outcome;
  final String? agentId;
}

/// Claims one browser-pairing request and drives its approve/reject flow.
class AgentPairingCubit extends Cubit<AgentPairingState> {
  AgentPairingCubit({
    required AgentPairingRepository repository,
    required this.pairingId,
    required this.canReadApiKeys,
    required this.languageCode,
    DateTime Function()? now,
    Random? random,
    Future<void> Function()? provisionDiscovery,
  }) : _repository = repository,
       _provisionDiscovery = provisionDiscovery,
       _now = now ?? DateTime.now,
       _random = random,
       super(const AgentPairingLoading());

  final AgentPairingRepository _repository;
  final String pairingId;

  /// Selects the `claim` variant listing existing keys; otherwise the
  /// new-key-only claim is used.
  final bool canReadApiKeys;
  final String languageCode;
  final DateTime Function() _now;
  final Random? _random;

  /// Provisions Agent Discovery after activation so the Agent can search the
  /// Vault index at once; a failure is retried by the unlocked reconciler.
  final Future<void> Function()? _provisionDiscovery;
  Timer? _deadline;

  Future<void> load() async {
    emit(const AgentPairingLoading());
    try {
      final claim = canReadApiKeys
          ? await _repository.claim(pairingId)
          : await _repository.claimForNewKey(pairingId);
      final supplied = claim.suppliedDisplayName;
      final ready = supplied != null
          ? AgentPairingReady(claim: claim, initialDisplayName: supplied)
          : await _withReservedFallbackName(claim);
      if (isClosed) return;
      if (_expired(claim)) {
        emit(const AgentPairingFinished(AgentPairingOutcome.expired));
        return;
      }
      emit(ready);
      _scheduleDeadline(claim.expiresAt);
    } on AgentPairingException catch (e) {
      if (isClosed) return;
      emit(
        AgentPairingLoadFailed(
          unavailable:
              e.kind == AgentPairingErrorKind.notFound ||
              e.kind == AgentPairingErrorKind.invalidPairingId,
        ),
      );
    } catch (_) {
      if (!isClosed) emit(const AgentPairingLoadFailed(unavailable: false));
    }
  }

  Future<void> approve({
    required String displayName,
    required AgentPairingKeyChoice key,
    String? type,
    String? iconKey,
  }) async {
    final ready = state;
    if (ready is! AgentPairingReady || ready.action != null) return;
    final name = AgentPairingMetadata.normalize(displayName);
    if (name == null) return;
    final typeOverride = _typeOverride(ready.claim, type);
    emit(
      ready.copyWith(
        action: AgentPairingAction.approving,
        nameConflict: false,
        clearActionError: true,
      ),
    );
    final String agentId;
    try {
      try {
        await _repository.reserveDisplayName(pairingId, name);
      } on AgentPairingException catch (e) {
        if (e.kind != AgentPairingErrorKind.nameConflict) rethrow;
        _emitIfOpen(ready.copyWith(clearAction: true, nameConflict: true));
        return;
      }
      agentId = switch (key) {
        ExistingPairingKey(:final apiKeyId) =>
          await _repository.approveWithExistingKey(
            pairingId,
            displayName: name,
            apiKeyId: apiKeyId,
            type: typeOverride,
            iconKey: iconKey,
          ),
        NewPairingKey(name: final keyName) =>
          await _repository.approveWithNewKey(
            pairingId,
            displayName: name,
            newApiKeyName: keyName.trim(),
            type: typeOverride,
            iconKey: iconKey,
          ),
      };
      _deadline?.cancel();
    } catch (e) {
      _failAction(ready, e);
      return;
    }
    // The Agent is already active: Discovery failure must not undo approval.
    try {
      await _provisionDiscovery?.call();
    } catch (error) {
      AppLogger.w(
        'AgentPairing',
        'Discovery provisioning deferred: ${error.runtimeType}',
      );
    }
    _emitIfOpen(
      AgentPairingFinished(AgentPairingOutcome.approved, agentId: agentId),
    );
  }

  /// Only a non-empty change from the declared type is sent; null keeps it.
  static String? _typeOverride(AgentPairingClaim claim, String? type) {
    final trimmed = type?.trim() ?? '';
    if (trimmed.isEmpty || trimmed == claim.type) return null;
    return trimmed;
  }

  void clearNameConflict() {
    final current = state;
    if (current is AgentPairingReady && current.nameConflict) {
      emit(current.copyWith(nameConflict: false));
    }
  }

  Future<void> reject() async {
    final ready = state;
    if (ready is! AgentPairingReady || ready.action != null) return;
    emit(
      ready.copyWith(
        action: AgentPairingAction.rejecting,
        clearActionError: true,
      ),
    );
    try {
      await _repository.reject(pairingId);
      _deadline?.cancel();
      _emitIfOpen(const AgentPairingFinished(AgentPairingOutcome.rejected));
    } catch (e) {
      _failAction(ready, e);
    }
  }

  Future<AgentPairingReady> _withReservedFallbackName(
    AgentPairingClaim claim,
  ) async {
    final rejected = <String>{};
    while (true) {
      final candidate = AgentPairingMetadata.friendlyName(
        languageCode,
        excluded: rejected,
        random: _random,
      );
      if (candidate == null) {
        return AgentPairingReady(
          claim: claim,
          initialDisplayName: '',
          fallbackNameUnavailable: true,
        );
      }
      try {
        await _repository.reserveDisplayName(pairingId, candidate);
        return AgentPairingReady(claim: claim, initialDisplayName: candidate);
      } on AgentPairingException catch (e) {
        if (e.kind != AgentPairingErrorKind.nameConflict) rethrow;
        rejected.add(candidate);
      }
    }
  }

  void _failAction(AgentPairingReady ready, Object error) {
    final kind = error is AgentPairingException
        ? error.kind
        : AgentPairingErrorKind.unknown;
    if (_expired(ready.claim)) {
      _emitIfOpen(const AgentPairingFinished(AgentPairingOutcome.expired));
      return;
    }
    // Approved, rejected or withdrawn elsewhere before the deadline: the
    // request is gone, so the form must not offer a retry.
    if (kind == AgentPairingErrorKind.notFound) {
      _deadline?.cancel();
      _emitIfOpen(const AgentPairingLoadFailed(unavailable: true));
      return;
    }
    _emitIfOpen(ready.copyWith(clearAction: true, actionError: kind));
  }

  bool _expired(AgentPairingClaim claim) => !_now().isBefore(claim.expiresAt);

  void _scheduleDeadline(DateTime expiresAt) {
    _deadline?.cancel();
    _deadline = Timer(expiresAt.difference(_now()), () {
      final current = state;
      // An in-flight action decides the outcome itself.
      if (current is AgentPairingReady && current.action == null) {
        _emitIfOpen(const AgentPairingFinished(AgentPairingOutcome.expired));
      }
    });
  }

  void _emitIfOpen(AgentPairingState next) {
    if (!isClosed) emit(next);
  }

  @override
  Future<void> close() {
    _deadline?.cancel();
    return super.close();
  }
}
