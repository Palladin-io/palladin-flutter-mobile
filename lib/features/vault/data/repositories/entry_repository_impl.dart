import 'dart:io';

import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:dio/dio.dart';

import '../../../../core/utils/app_logger.dart';
import '../../../../core/crypto/vault_session_store.dart';
import '../services/member_sync_service.dart';
import '../../../autofill/data/autofill_mutation_notifier.dart';
import '../../domain/entities/entry_entity.dart';
import '../../domain/entities/import_draft.dart';
import '../../domain/exceptions/entry_exceptions.dart';
import '../../domain/repositories/entry_repository.dart';
import '../datasources/entry_remote_datasource.dart';
import '../models/import_entries_request.dart';
import '../services/canonical_import_projection_service.dart';
import '../services/canonical_entry_detail_service.dart';
import '../services/local_current_entry_service.dart';

/// Concrete implementation of [EntryRepository].
///
/// Translates DioExceptions into typed [EntryException]s so the
/// presentation layer can render localized error messages.
class EntryRepositoryImpl implements EntryRepository {
  EntryRepositoryImpl({
    required this.entryDatasource,
    required this.canonicalImport,
    required this.localCurrentEntry,
    this.autoFillMutationNotifier,
    this.canonicalDetails,
    this.sessions,
    this.memberIndex,
  });

  final EntryRemoteDatasource entryDatasource;
  final CanonicalImportProjectionService canonicalImport;
  final AutoFillMutationNotifier? autoFillMutationNotifier;
  final LocalCurrentEntryService localCurrentEntry;
  final CanonicalEntryDetailService? canonicalDetails;
  final VaultSessionStore? sessions;
  final MemberIndexReader? memberIndex;
  final Map<String, _CanonicalImportProgress> _canonicalImports = {};

  @override
  Future<List<EntryEntity>> listEntries(String vaultId) async {
    try {
      AppLogger.d('Entry', 'GET /api/vaults/$vaultId/entries');
      final models = await entryDatasource.listEntries(vaultId);
      for (final m in models) {
        AppLogger.d('Entry', 'entry ${m.id} icon=${m.icon}');
      }
      return models.map((m) => m.toEntity()).toList(growable: false);
    } on DioException catch (e, s) {
      AppLogger.e('Entry', 'listEntries failed', error: e, stackTrace: s);
      throw EntryException(_classifyError(e));
    }
  }

  @override
  Future<void> deleteEntry({
    required String vaultId,
    required String entryId,
  }) async {
    final canonical = canonicalDetails;
    final session = sessions;
    final index = memberIndex;
    if (canonical == null || session == null || index == null) {
      throw const EntryException(EntryErrorKind.cryptoFailure);
    }
    core.SecretKeyHandle? privateKey;
    try {
      final generation = session.memberKeySessionGeneration;
      privateKey = session.memberPrivateKey();
      final matches = index
          .entries(vaultId)
          .where((entry) => entry.entryId == entryId);
      if (matches.length != 1 || matches.single.corrupt) {
        throw const EntryException(EntryErrorKind.cryptoFailure);
      }
      final entry = matches.single;
      final delete = entry.type == EntryType.unsupported
          ? canonical.deleteUnsupportedEntry
          : canonical.deleteEntry;
      await delete(
        expected: EntryEntity(
          id: entryId,
          vaultId: vaultId,
          label: entry.memberLabel,
          type: entry.type,
          createdAt: DateTime.fromMillisecondsSinceEpoch(0),
          updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
          currentRevision: entry.revision,
          currentKeyVersion: entry.currentKeyVersion,
          lifecycleState: entry.state,
        ),
        memberPrivateKey: privateKey,
        isSessionCurrent: () =>
            session.memberKeySessionGeneration == generation,
      );
    } on CanonicalEntryDetailException catch (error) {
      throw EntryException(switch (error.kind) {
        CanonicalEntryDetailError.conflict => EntryErrorKind.validation,
        CanonicalEntryDetailError.corrupt => EntryErrorKind.cryptoFailure,
        CanonicalEntryDetailError.forbidden => EntryErrorKind.forbidden,
        CanonicalEntryDetailError.notFound => EntryErrorKind.notFound,
        CanonicalEntryDetailError.network => EntryErrorKind.networkError,
        CanonicalEntryDetailError.legacyFormat => EntryErrorKind.legacyFormat,
      });
    } on StateError {
      throw const EntryException(EntryErrorKind.forbidden);
    }
  }

  @override
  Future<RevealedEntry> revealEntry({
    required String vaultId,
    required String entryId,
    required core.SecretKeyHandle privateKey,
  }) async {
    AppLogger.d('Entry', 'Revealing entry id=$entryId');
    try {
      final snapshot = await localCurrentEntry.revealCurrent(
        vaultId: vaultId,
        entryId: entryId,
        memberPrivateKey: privateKey,
      );
      try {
        final secret = snapshot.secret;
        final wireType = secret['entryType'];
        final label = secret['memberLabel'];
        final currentRevision = snapshot.entry['currentRevision'];
        final currentKeyVersion = snapshot.entry['currentKeyVersion'];
        if (wireType is! int ||
            label is! String ||
            currentRevision is! String ||
            currentKeyVersion is! int) {
          throw const EntryException(EntryErrorKind.cryptoFailure);
        }
        final payload = Map<String, dynamic>.from(snapshot.payload);
        final updatedAt = DateTime.tryParse(
          snapshot.entry['updatedAt'] as String? ?? '',
        );
        final entry = EntryEntity(
          id: entryId,
          vaultId: vaultId,
          label: label,
          description: secret['description'] as String?,
          icon: secret['iconReference'] as String?,
          type: EntryTypeExtension.fromWire(wireType),
          urlDomain: payload['urlDomain'] as String?,
          createdAt: updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
          updatedAt: updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
          currentRevision: currentRevision,
          currentKeyVersion: currentKeyVersion,
        );
        if (entry.type == EntryType.creditCard) {
          CreditCardPayload.fromJson(payload);
        }
        return RevealedEntry(entry: entry, payload: payload);
      } finally {
        snapshot.clear();
      }
    } on CanonicalEntryDetailException catch (error) {
      throw EntryException(switch (error.kind) {
        CanonicalEntryDetailError.conflict => EntryErrorKind.validation,
        CanonicalEntryDetailError.corrupt => EntryErrorKind.cryptoFailure,
        CanonicalEntryDetailError.forbidden => EntryErrorKind.forbidden,
        CanonicalEntryDetailError.notFound => EntryErrorKind.notFound,
        CanonicalEntryDetailError.network => EntryErrorKind.networkError,
        CanonicalEntryDetailError.legacyFormat => EntryErrorKind.legacyFormat,
      });
    }
  }

  @override
  Future<ImportResult> importEntriesEncrypted({
    required String vaultId,
    required String format,
    required List<ImportEntryDraft> creates,
    required List<ImportEntryOverwrite> overwrites,
    required core.SecretKeyHandle privateKey,
    int chunkSize = 50,
    void Function(int done, int total)? onProgress,
  }) => _importCanonical(
    vaultId: vaultId,
    format: format,
    creates: creates,
    overwrites: overwrites,
    privateKey: privateKey,
    chunkSize: chunkSize.clamp(1, 50),
    onProgress: onProgress,
    prepare: canonicalImport.prepareCredentialBatch,
  );

  @override
  Future<ImportResult> importPasskeysEncrypted({
    required String vaultId,
    required String format,
    required List<ImportEntryDraft> creates,
    required core.SecretKeyHandle privateKey,
    void Function(int done, int total)? onProgress,
  }) => _importCanonical(
    vaultId: vaultId,
    format: format,
    creates: creates,
    overwrites: const [],
    privateKey: privateKey,
    chunkSize: 50,
    onProgress: onProgress,
    prepare: canonicalImport.preparePasskeyBatch,
    progressKey: '$vaultId/passkeys',
  );

  Future<ImportResult> _importCanonical({
    required String vaultId,
    required String format,
    required List<ImportEntryDraft> creates,
    required List<ImportEntryOverwrite> overwrites,
    required core.SecretKeyHandle privateKey,
    required int chunkSize,
    void Function(int done, int total)? onProgress,
    required Future<List<Map<String, dynamic>>> Function({
      required String vaultId,
      required List<String> entryIds,
      required List<ImportEntryDraft> drafts,
      required core.SecretKeyHandle memberPrivateKey,
    })
    prepare,
    String? progressKey,
  }) async {
    final key = progressKey ?? vaultId;
    if (overwrites.isNotEmpty) {
      throw const EntryException(EntryErrorKind.validation);
    }
    var progress = _canonicalImports[key];
    if (progress == null ||
        progress.format != format ||
        progress.total != creates.length) {
      progress = _CanonicalImportProgress(format, creates.length);
      _canonicalImports[key] = progress;
    }
    var start = progress.committedRows;
    AutoFillMutationLease? autoFillMutation;
    var remoteOutcomeAmbiguous = false;

    Future<void> beginAutoFillMutation() async {
      if (autoFillMutation != null) return;
      final notifier = autoFillMutationNotifier;
      if (notifier != null) {
        autoFillMutation = await notifier.beginMutation();
      }
    }

    onProgress?.call(start, creates.length);
    try {
      while (start < creates.length) {
        final end = (start + chunkSize).clamp(0, creates.length);
        var pending = progress.pending;
        if (pending == null || pending.start != start || pending.end != end) {
          final ids = await entryDatasource.issueCreationChallenges(
            vaultId,
            count: end - start,
          );
          final payloads = await prepare(
            vaultId: vaultId,
            entryIds: ids,
            drafts: creates.sublist(start, end),
            memberPrivateKey: privateKey,
          );
          pending = _PendingCanonicalBatch(start, end, payloads);
          progress.pending = pending;
        }
        final request = ImportEntriesRequest(
          format: format,
          entries: pending.entries,
        );
        await beginAutoFillMutation();
        remoteOutcomeAmbiguous = true;
        try {
          await entryDatasource.importEntries(vaultId, request);
          remoteOutcomeAmbiguous = false;
        } on DioException catch (error) {
          if (error.response != null) {
            remoteOutcomeAmbiguous = false;
            throw EntryException(_classifyError(error));
          }
          // Lost response: retry the exact same ids, nonces and ciphertext.
          try {
            await entryDatasource.importEntries(vaultId, request);
            remoteOutcomeAmbiguous = false;
          } on DioException catch (retryError) {
            if (retryError.response != null) remoteOutcomeAmbiguous = false;
            throw EntryException(_classifyError(retryError));
          }
        }
        progress.committedRows = end;
        progress.pending = null;
        start = end;
        onProgress?.call(start, creates.length);
      }
      _canonicalImports.remove(key);
      return ImportResult(createdCount: creates.length, updatedCount: 0);
    } on CanonicalImportPreparationException catch (error) {
      AppLogger.e(
        'Entry',
        'Canonical import preparation failed at ${error.stage.name}'
            '${error.causeType == null ? '' : ' (${error.causeType})'}',
      );
      throw const EntryException(EntryErrorKind.cryptoFailure);
    } catch (_) {
      // Keep only the current unconfirmed ciphertext batch plus committed row
      // count. A retry resumes without rebuilding successful transitions.
      rethrow;
    } finally {
      final mutation = autoFillMutation;
      if (mutation != null) {
        if (remoteOutcomeAmbiguous) {
          await mutation.leaveAmbiguous();
        } else {
          await mutation.complete();
        }
      }
    }
  }

  /// Maps a [DioException] to a typed [EntryErrorKind].
  EntryErrorKind _classifyError(DioException e) {
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.connectionError ||
        e.error is SocketException) {
      return EntryErrorKind.networkError;
    }

    final status = e.response?.statusCode;
    return switch (status) {
      404 => EntryErrorKind.notFound,
      403 => EntryErrorKind.forbidden,
      400 => EntryErrorKind.validation,
      _ => EntryErrorKind.unknown,
    };
  }
}

final class _CanonicalImportProgress {
  _CanonicalImportProgress(this.format, this.total);

  final String format;
  final int total;
  int committedRows = 0;
  _PendingCanonicalBatch? pending;
}

final class _PendingCanonicalBatch {
  const _PendingCanonicalBatch(this.start, this.end, this.entries);

  final int start;
  final int end;
  final List<Map<String, dynamic>> entries;
}
