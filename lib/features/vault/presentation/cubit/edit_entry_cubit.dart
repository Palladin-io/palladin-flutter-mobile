import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/utils/app_logger.dart';
import '../../domain/entities/custom_field.dart';
import '../../domain/entities/agent_visibility_policy.dart';
import '../../domain/entities/entry_entity.dart';
import '../../domain/entities/sign_in_method.dart';
import '../../domain/exceptions/entry_exceptions.dart';
import '../../domain/repositories/entry_repository.dart';
import '../../data/services/canonical_entry_detail_service.dart';
import '../../data/services/local_current_entry_service.dart';
import 'edit_entry_state.dart';

export 'edit_entry_state.dart';

/// Drives the Edit Entry page.
///
/// Lifecycle:
///   1. [revealForEdit] — fetches and decrypts the existing payload so
///      the form can be pre-populated. Emits [EditEntryReady] when done.
///   2. [updateEntry]  — re-encrypts the edited payload and PUTs the
///      update. Emits [EditEntrySuccess] with the updated entity.
///
/// Callers that already hold the decrypted payload (from
/// [EntryListCubit.revealedEntries]) should call [setReady] instead of
/// [revealForEdit] to skip the redundant network+crypto round-trip.
class EditEntryCubit extends Cubit<EditEntryState> {
  EditEntryCubit({
    required this.repository,
    required this.canonicalService,
    this.localCurrentEntry,
  }) : super(const EditEntryInitial());

  final EntryRepository repository;
  final CanonicalEntryDetailService canonicalService;
  final LocalCurrentEntryService? localCurrentEntry;
  CanonicalEntrySnapshot? _snapshot;
  int _sensitiveEpoch = 0;
  bool _updateInFlight = false;

  /// Whether another save can safely reuse the authenticated base revision.
  bool get hasCanonicalSnapshot => _snapshot != null;

  /// Returns the authenticated policy held in the current in-memory snapshot.
  AgentVisibilityPolicy? agentVisibilityPolicy(EntryType type) {
    final snapshot = _snapshot;
    final raw = snapshot?.secret['agentVisibilityPolicy'];
    if (snapshot == null || raw is! Map) return null;
    return AgentVisibilityPolicy.fromJson(
      type,
      Map<String, dynamic>.from(raw),
      content: snapshot.payload,
    );
  }

  /// Agent-facing label from the authenticated in-memory snapshot.
  String? get agentLabel => _snapshot?.secret['agentLabel'] as String?;

  /// Skips the reveal step — the caller already has the plaintext payload
  /// cached (e.g. from the reveal panel on the entries tab).
  /// Surfaces a cryptoFailure error when the page is opened without a
  /// usable private key (vault locked / auth state out of sync). Without
  /// this the details tab would stay stuck on the reveal spinner forever.
  void markRevealUnavailable() {
    emit(const EditEntryError(EntryErrorKind.cryptoFailure));
  }

  /// Drops every reference to decrypted canonical state on lock/background.
  void clearSensitiveState() {
    _sensitiveEpoch++;
    _wipeSnapshot();
    emit(const EditEntryInitial());
  }

  void _wipeSnapshot() {
    final snapshot = _snapshot;
    snapshot?.payload.clear();
    snapshot?.secret.clear();
    snapshot?.entry.clear();
    _snapshot = null;
  }

  /// Decrypts the entry payload so form fields can be pre-populated.
  Future<void> revealForEdit({
    required EntryEntity entry,
    required core.SecretKeyHandle privateKey,
    String? wrappedVK,
    bool forceRemote = false,
  }) async {
    final epoch = _sensitiveEpoch;
    AppLogger.d('Entry', 'Revealing entry id=${entry.id} for edit');
    emit(const EditEntryRevealing());
    try {
      final snapshot = forceRemote || localCurrentEntry == null
          ? await canonicalService.reveal(
              expected: entry,
              memberPrivateKey: privateKey,
            )
          : await localCurrentEntry!.reveal(
              expected: entry,
              memberPrivateKey: privateKey,
            );
      if (epoch != _sensitiveEpoch || isClosed) {
        snapshot.payload.clear();
        snapshot.secret.clear();
        snapshot.entry.clear();
        return;
      }
      _wipeSnapshot();
      _snapshot = snapshot;
      emit(
        EditEntryReady(
          entry: _entryFromSnapshot(entry, snapshot),
          payload: snapshot.payload,
        ),
      );
    } on EntryException catch (e) {
      AppLogger.w('Entry', 'revealForEdit failed: ${e.kind.name}');
      emit(EditEntryError(e.kind));
    } on CanonicalEntryDetailException catch (e) {
      emit(
        EditEntryError(switch (e.kind) {
          CanonicalEntryDetailError.conflict => EntryErrorKind.validation,
          CanonicalEntryDetailError.corrupt => EntryErrorKind.cryptoFailure,
          CanonicalEntryDetailError.forbidden => EntryErrorKind.forbidden,
          CanonicalEntryDetailError.notFound => EntryErrorKind.notFound,
          CanonicalEntryDetailError.network => EntryErrorKind.networkError,
          CanonicalEntryDetailError.legacyFormat => EntryErrorKind.legacyFormat,
          // Only MCP servers are checked against the floor.
          CanonicalEntryDetailError.behind => EntryErrorKind.cryptoFailure,
        }),
      );
    } catch (e, s) {
      AppLogger.e(
        'Entry',
        'revealForEdit failed unexpectedly',
        error: e,
        stackTrace: s,
      );
      emit(const EditEntryError(EntryErrorKind.unknown));
    }
  }

  /// Re-encrypts and saves the edited entry.
  ///
  /// [createdAt] must be the entry's original creation timestamp —
  /// callers should pass `entry.createdAt`. Without this the repository
  /// would default to `DateTime.now()` and overwrite the real creation
  /// time on every edit (PUT returns 204, so the server timestamp is
  /// not echoed back).
  Future<void> updateEntry({
    required String vaultId,
    required String entryId,
    required String label,
    String? description,
    String? icon,
    required EntryType type,
    required Map<String, dynamic> payload,
    String? urlDomain,
    required core.SecretKeyHandle privateKey,
    String? wrappedVK,
    required DateTime createdAt,
    List<AgentField>? agentFields,
    AgentVisibilityPolicy? agentVisibilityPolicy,
    String? agentLabel,
  }) async {
    if (label.trim().isEmpty || privateKey.isDisposed) {
      AppLogger.w('Entry', 'updateEntry called with invalid input');
      emit(const EditEntryError(EntryErrorKind.unknown));
      return;
    }
    if (_updateInFlight) return;

    _updateInFlight = true;
    AppLogger.d('Entry', 'Updating entry id=$entryId');
    emit(const EditEntryLoading());
    try {
      final snapshot = _snapshot;
      if (snapshot == null) {
        emit(const EditEntryError(EntryErrorKind.cryptoFailure));
        return;
      }
      final updated = await canonicalService.update(
        snapshot: snapshot,
        expected: EntryEntity(
          id: entryId,
          vaultId: vaultId,
          label: label.trim(),
          type: type,
          createdAt: createdAt,
          updatedAt: createdAt,
        ),
        label: label.trim(),
        description: _trimToNull(description) ?? '',
        icon: _trimToNull(icon) ?? '',
        type: type,
        content: payload,
        memberPrivateKey: privateKey,
        agentVisibilityPolicy: agentVisibilityPolicy,
        agentLabel: agentLabel,
      );
      AppLogger.i('Entry', 'Entry updated: id=${updated.id}');
      // The backend switched to N+1. Never let a second edit reuse N as its
      // optimistic base; the next edit must reveal the new canonical head.
      _snapshot = null;
      emit(EditEntrySuccess(updated));
    } on EntryException catch (e) {
      AppLogger.w('Entry', 'updateEntry failed: ${e.kind.name}');
      emit(EditEntryError(e.kind));
    } on CanonicalEntryDetailException catch (e) {
      _emitCanonicalFailure(e);
    } catch (e, s) {
      AppLogger.e(
        'Entry',
        'updateEntry failed unexpectedly',
        error: e,
        stackTrace: s,
      );
      emit(const EditEntryError(EntryErrorKind.unknown));
    } finally {
      _updateInFlight = false;
    }
  }

  /// Adds a v2 method or edits/removes only the selected stable [fieldId].
  ///
  /// The change is applied to a freshly authenticated canonical head, which
  /// also becomes the optimistic base revision. Every other field, policy and
  /// presentation value is carried over unchanged. New methods default private;
  /// an explicit visibility choice affects only the selected method. The displayed snapshot stays intact until
  /// success, so a failed save leaves the details and the Edit base usable.
  Future<void> saveSignInMethod({
    required EntryEntity entry,
    required core.SecretKeyHandle privateKey,
    required SignInMethodBinding? binding,
    String? fieldId,
    bool? discovery,
    required String fieldLabel,
  }) async {
    if (privateKey.isDisposed || _updateInFlight) return;
    _updateInFlight = true;
    final epoch = _sensitiveEpoch;
    emit(const EditEntryLoading());
    CanonicalEntrySnapshot? fresh;
    try {
      fresh = await canonicalService.reveal(
        expected: entry,
        memberPrivateKey: privateKey,
      );
      if (epoch != _sensitiveEpoch || isClosed) return;
      final secret = fresh.secret;
      final rawPolicy = secret['agentVisibilityPolicy'];
      if (secret['entryType'] != EntryType.credential.toWire() ||
          rawPolicy is! Map) {
        emit(const EditEntryError(EntryErrorKind.validation));
        return;
      }
      final fields = CustomField.listFromPayload(fresh.payload);
      final next = SignInMethodField.update(
        fields,
        fieldId: fieldId,
        binding: binding,
        label: fieldLabel,
        newId: CustomField.newId(),
      );
      if (binding == null &&
          SignInMethodField.methods(
            entryType: EntryType.credential,
            fields: next,
          ).isEmpty &&
          ((fresh.payload['username'] as String? ?? '').trim().isEmpty ||
              (fresh.payload['password'] as String? ?? '').trim().isEmpty)) {
        emit(const EditEntryError(EntryErrorKind.validation));
        return;
      }
      final content = Map<String, dynamic>.from(fresh.payload)
        ..['fields'] = CustomField.listToJson(next);
      final previous = AgentVisibilityPolicy.fromJson(
        EntryType.credential,
        Map<String, dynamic>.from(rawPolicy),
        content: fresh.payload,
      );
      final retainedIds = next.map((field) => field.id).toSet();
      final policyFields = Map<String, AgentFieldAccess>.from(previous.fields)
        ..removeWhere(
          (id, _) =>
              fields.any((field) => field.id == id) &&
              !retainedIds.contains(id),
        );
      final editedId = fieldId ?? next.lastOrNull?.id;
      if (binding != null && editedId != null) {
        policyFields[editedId] = !previous.discoverable
            ? AgentFieldAccess.never
            : discovery == null
            ? (previous.fields[editedId] ?? AgentFieldAccess.never)
            : discovery
            ? AgentFieldAccess.discovery
            : AgentFieldAccess.never;
      }
      final label = secret['memberLabel'] as String? ?? entry.label;
      final updated = await canonicalService.update(
        snapshot: fresh,
        expected: entry,
        label: label,
        description: secret['description'] as String? ?? '',
        icon: secret['iconReference'] as String? ?? '',
        type: EntryType.credential,
        content: content,
        memberPrivateKey: privateKey,
        agentVisibilityPolicy: previous.copyWith(fields: policyFields),
        agentLabel: secret['agentLabel'] as String?,
      );
      _snapshot = null;
      emit(EditEntrySuccess(updated));
    } on EntryException catch (e) {
      emit(EditEntryError(e.kind));
    } on CanonicalEntryDetailException catch (e) {
      _emitCanonicalFailure(e);
    } catch (e, s) {
      AppLogger.e(
        'Entry',
        'saveSignInMethod failed unexpectedly',
        error: e,
        stackTrace: s,
      );
      emit(const EditEntryError(EntryErrorKind.unknown));
    } finally {
      // The fresh head is only this operation's base; the presentation keeps
      // its own snapshot, which must not be cleared by a failed save.
      fresh?.clear();
      _updateInFlight = false;
    }
  }

  void _emitCanonicalFailure(CanonicalEntryDetailException e) {
    if (e.kind == CanonicalEntryDetailError.conflict) {
      emit(const EditEntryConflict());
      return;
    }
    emit(
      EditEntryError(switch (e.kind) {
        CanonicalEntryDetailError.conflict => EntryErrorKind.validation,
        CanonicalEntryDetailError.corrupt => EntryErrorKind.cryptoFailure,
        CanonicalEntryDetailError.forbidden => EntryErrorKind.forbidden,
        CanonicalEntryDetailError.notFound => EntryErrorKind.notFound,
        CanonicalEntryDetailError.network => EntryErrorKind.networkError,
        CanonicalEntryDetailError.legacyFormat => EntryErrorKind.legacyFormat,
        // Only MCP servers are checked against the floor.
        CanonicalEntryDetailError.behind => EntryErrorKind.cryptoFailure,
      }),
    );
  }

  EntryEntity _entryFromSnapshot(
    EntryEntity fallback,
    CanonicalEntrySnapshot snapshot,
  ) {
    final secret = snapshot.secret;
    final entry = snapshot.entry;
    final rawType = secret['entryType'];
    final type = rawType is int
        ? EntryTypeExtension.fromWire(rawType)
        : fallback.type;
    final updatedAt = DateTime.tryParse(entry['updatedAt']?.toString() ?? '');
    return EntryEntity(
      id: fallback.id,
      vaultId: fallback.vaultId,
      label: secret['memberLabel'] as String? ?? fallback.label,
      description: secret['description'] as String? ?? fallback.description,
      icon: secret['iconReference'] as String? ?? fallback.icon,
      type: type,
      urlDomain: fallback.urlDomain,
      createdAt: fallback.createdAt,
      updatedAt: updatedAt ?? fallback.updatedAt,
      lastAccessedAt: fallback.lastAccessedAt,
      accessCount: fallback.accessCount,
      lifecycleState: fallback.lifecycleState,
      currentRevision:
          entry['currentRevision']?.toString() ?? fallback.currentRevision,
      currentKeyVersion:
          entry['currentKeyVersion'] as int? ?? fallback.currentKeyVersion,
      corrupt: fallback.corrupt,
    );
  }

  /// Moves the entry to Recently Deleted. Emits [EditEntryDeleted] on success.
  Future<void> deleteEntry({
    required String vaultId,
    required String entryId,
  }) async {
    AppLogger.d('Entry', 'Deleting entry id=$entryId');
    emit(const EditEntryLoading());
    try {
      await repository.deleteEntry(vaultId: vaultId, entryId: entryId);
      AppLogger.i('Entry', 'Entry deleted: id=$entryId');
      emit(EditEntryDeleted(entryId));
    } on EntryException catch (e) {
      AppLogger.w('Entry', 'deleteEntry failed: ${e.kind.name}');
      emit(EditEntryError(e.kind));
    } catch (e, s) {
      AppLogger.e(
        'Entry',
        'deleteEntry failed unexpectedly',
        error: e,
        stackTrace: s,
      );
      emit(const EditEntryError(EntryErrorKind.unknown));
    }
  }

  String? _trimToNull(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  @override
  Future<void> close() {
    _sensitiveEpoch++;
    _wipeSnapshot();
    return super.close();
  }
}
