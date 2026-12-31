import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/utils/app_logger.dart';
import '../../../public_asset_catalog/domain/services/website_icon_service.dart';
import '../../domain/entities/submission_review.dart';
import '../../domain/repositories/submission_review_repository.dart';

class SubmissionsState {
  const SubmissionsState({
    this.loaded = false,
    this.pending = const {},
    this.trashed = const {},
    this.labels = const {},
    this.siteIcons = const {},
  });

  /// Whether both authorized lists were fetched for the current account.
  final bool loaded;
  final Map<String, SubmissionListItem> pending;
  final Map<String, SubmissionListItem> trashed;

  /// Entry names and website hosts from locally verified payloads;
  /// memory-only, unlock-scoped.
  final Map<String, SubmissionCardLabels> labels;

  /// Public website icon references by host.
  final Map<String, String> siteIcons;

  SubmissionsState copyWith({
    bool? loaded,
    Map<String, SubmissionListItem>? pending,
    Map<String, SubmissionListItem>? trashed,
    Map<String, SubmissionCardLabels>? labels,
    Map<String, String>? siteIcons,
  }) => SubmissionsState(
    loaded: loaded ?? this.loaded,
    pending: pending ?? this.pending,
    trashed: trashed ?? this.trashed,
    labels: labels ?? this.labels,
    siteIcons: siteIcons ?? this.siteIcons,
  );
}

/// Pending and trashed Agent submissions behind the Inbox cards. The Inbox
/// feed carries only the opaque submission id; this resolves the rest from
/// the authorized submissions list and, after unlock, the verified payload.
class SubmissionsCubit extends Cubit<SubmissionsState> {
  SubmissionsCubit({required this._repository, required this._icons})
    : super(const SubmissionsState());

  final SubmissionReviewRepository _repository;
  final WebsiteIconService _icons;
  int _generation = 0;
  String? _accountId;
  Future<void>? _inFlight;
  bool _again = false;

  /// Refreshes both lists; concurrent callers share one request and queue at
  /// most one trailing refresh. [memberPrivateKey] enables label resolution.
  Future<void> refresh({core.SecretKeyHandle? memberPrivateKey}) {
    if (_inFlight != null) {
      _again = true;
      return _inFlight!;
    }
    return _inFlight = _run(memberPrivateKey).whenComplete(() {
      _inFlight = null;
      if (_again && !isClosed) {
        _again = false;
        refresh(memberPrivateKey: memberPrivateKey);
      }
    });
  }

  Future<void> _run(core.SecretKeyHandle? memberPrivateKey) async {
    final generation = _generation;
    try {
      final lists = await Future.wait([
        _repository.list(SubmissionListState.pending),
        _repository.list(SubmissionListState.trashed),
      ]);
      if (generation != _generation || isClosed) return;
      final pending = {for (final item in lists[0]) item.submissionId: item};
      final trashed = {for (final item in lists[1]) item.submissionId: item};
      emit(
        state.copyWith(
          loaded: true,
          pending: pending,
          trashed: trashed,
          labels: {
            for (final entry in state.labels.entries)
              if (pending.containsKey(entry.key) ||
                  trashed.containsKey(entry.key))
                entry.key: entry.value,
          },
        ),
      );
      if (memberPrivateKey != null) {
        await _resolveLabels(generation, memberPrivateKey, pending.keys);
        await _resolveLabels(generation, memberPrivateKey, trashed.keys);
      }
    } on SubmissionException catch (error) {
      if (generation != _generation || isClosed) return;
      // Lost permission or account: no submission presentation remains.
      if (error.kind == SubmissionErrorKind.forbidden) {
        emit(const SubmissionsState(loaded: true));
      }
      AppLogger.w('Submissions', 'Submission list refresh failed');
    }
  }

  Future<void> _resolveLabels(
    int generation,
    core.SecretKeyHandle memberPrivateKey,
    Iterable<String> submissionIds,
  ) async {
    if (generation != _generation || isClosed) return;
    final missing = [
      for (final id in submissionIds)
        if (!state.labels.containsKey(id)) id,
    ];
    if (missing.isEmpty) return;
    final resolved = await _repository.cardLabels(
      missing,
      memberPrivateKey: memberPrivateKey,
    );
    if (generation != _generation || isClosed) return;
    // A submission decided or dropped during the read keeps no labels.
    final labels = {
      for (final entry in resolved.entries)
        if (state.pending.containsKey(entry.key) ||
            state.trashed.containsKey(entry.key))
          entry.key: entry.value,
    };
    if (labels.isEmpty) return;
    emit(state.copyWith(labels: {...state.labels, ...labels}));
    for (final host in {for (final label in labels.values) ?label.host}) {
      if (state.siteIcons.containsKey(host)) continue;
      final asset = await _icons.ensureOne(host);
      if (generation != _generation || isClosed) return;
      if (asset != null) {
        emit(
          state.copyWith(
            siteIcons: {...state.siteIcons, host: asset.reference},
          ),
        );
      }
    }
  }

  /// Drops a decided submission at once, before the next authoritative list.
  void removePending(String submissionId) {
    if (!state.pending.containsKey(submissionId)) return;
    emit(
      state.copyWith(
        pending: {...state.pending}..remove(submissionId),
        labels: {...state.labels}..remove(submissionId),
      ),
    );
  }

  /// The unlocked key was replaced without a lock in between: labels verified
  /// with the old key are dropped, and lists of another (or an unknown
  /// previous) account too.
  void sessionReplaced(String accountId) {
    final sameAccount = _accountId == accountId;
    _accountId = accountId;
    if (sameAccount) {
      lock();
    } else {
      _clearAll();
    }
  }

  /// Lock: removes plaintext-derived labels and fences in-flight resolution.
  void lock() {
    _generation++;
    _repository.clear();
    if (!isClosed) {
      emit(state.copyWith(labels: const {}, siteIcons: const {}));
    }
  }

  /// Sign-out or permission loss: nothing of the account remains.
  void reset() {
    _accountId = null;
    _clearAll();
  }

  void _clearAll() {
    _generation++;
    _repository.clear();
    if (!isClosed) emit(const SubmissionsState());
  }
}
