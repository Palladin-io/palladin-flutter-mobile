/// Export file format selected by the user.
enum ExportFormat {
  csv('csv', 'text/csv'),
  json('json', 'application/json'),

  /// FIDO CXF 1.0 JSON: current logins and passkeys only, no history.
  cxf('json', 'application/json');

  const ExportFormat(this.extension, this.mimeType);

  final String extension;
  final String mimeType;
}

/// Explicit scope of a local plaintext export.
final class ExportOptions {
  const ExportOptions({
    required this.format,
    this.includeArchived = false,
    this.includeDeleted = false,
    this.includeHistory = false,
  });

  final ExportFormat format;
  final bool includeArchived;
  final bool includeDeleted;
  final bool includeHistory;
}

/// One short-lived plaintext record passed directly to a streaming writer.
final class ExportRecord {
  ExportRecord({
    required this.entryId,
    required this.name,
    required this.entryType,
    required this.lifecycle,
    required this.revision,
    required this.payload,
    this.historical = false,
  });

  final String entryId;
  final String name;
  final String entryType;
  final String lifecycle;
  final String revision;
  final Map<String, dynamic> payload;
  final bool historical;

  /// Drops references to decrypted fields immediately after the writer copies
  /// the record. Dart strings cannot be reliably overwritten in managed memory.
  void clear() => payload.clear();
}

final class ExportResult {
  const ExportResult({
    required this.path,
    required this.entryCount,
    this.unsupportedCount = 0,
    this.passkeyCount = 0,
  });

  final String path;
  final int entryCount;

  /// Passkeys in the scope: written to JSON and CXF, left out of CSV.
  final int passkeyCount;

  /// Entries never written: types this app does not know and, in CXF, every
  /// type other than logins and passkeys.
  final int unsupportedCount;
}

enum ExportErrorKind {
  cancelled,
  locked,
  empty,
  corrupt,
  network,
  tooLarge,
  staging,
}

final class ExportException implements Exception {
  const ExportException(this.kind, {this.unsupportedCount = 0});
  final ExportErrorKind kind;

  /// Set with [ExportErrorKind.empty] when only unsupported Entries are in
  /// scope.
  final int unsupportedCount;
}
