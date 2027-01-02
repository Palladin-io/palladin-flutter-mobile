import 'package:palladin_crypto/palladin_crypto.dart' as core;
import '../entities/entry_entity.dart';
import '../entities/import_draft.dart';

/// A revealed entry — metadata bundled with the decrypted payload.
///
/// Returned by [EntryRepository.revealEntry] so the UI can render the
/// reveal panel without making two passes through the data layer.
class RevealedEntry {
  const RevealedEntry({required this.entry, required this.payload});

  /// Domain metadata for the row (label, type, urlDomain, …).
  final EntryEntity entry;

  /// Decrypted payload as a JSON map. Callers should narrow to
  /// [KeyPayload] / [CredentialPayload] via the `type` field on
  /// [entry].
  final Map<String, dynamic> payload;
}

/// Domain contract for vault entry operations.
///
/// Implemented in the data layer by `EntryRepositoryImpl`. All
/// failures surface as `EntryException` with a typed `EntryErrorKind`
/// so the presentation layer can render localized messages.
abstract interface class EntryRepository {
  /// Returns every entry in the vault visible to the current user.
  /// Server-side ordering is preserved.
  Future<List<EntryEntity>> listEntries(String vaultId);

  /// Permanently deletes an entry.
  Future<void> deleteEntry({required String vaultId, required String entryId});

  /// Opens the current Entry from the local Member index with
  /// [privateKey] from the unlocked auth state and returns the decrypted
  /// payload bundled with the entry metadata.
  Future<RevealedEntry> revealEntry({
    required String vaultId,
    required String entryId,
    required core.SecretKeyHandle privateKey,
  });

  /// Bulk-imports canonical Credential creates into [vaultId] in chunks
  /// of at most [chunkSize] (clamped to 50). [onProgress] fires after each
  /// committed chunk (`done` out of `total`). [format] is the stable
  /// source-format id recorded by the backend.
  Future<ImportResult> importEntriesEncrypted({
    required String vaultId,
    required String format,
    required List<ImportEntryDraft> creates,
    required List<ImportEntryOverwrite> overwrites,
    required core.SecretKeyHandle privateKey,
    int chunkSize,
    void Function(int done, int total)? onProgress,
  });

  /// Imports passkeys as new Entries only; a stored passkey is never
  /// overwritten, because that would destroy its key.
  Future<ImportResult> importPasskeysEncrypted({
    required String vaultId,
    required String format,
    required List<ImportEntryDraft> creates,
    required core.SecretKeyHandle privateKey,
    void Function(int done, int total)? onProgress,
  });
}
