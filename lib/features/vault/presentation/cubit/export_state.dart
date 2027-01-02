import '../../data/export/export_models.dart';

sealed class ExportState {
  const ExportState();
}

final class ExportInitial extends ExportState {
  const ExportInitial();
}

final class ExportInProgress extends ExportState {
  const ExportInProgress();
}

final class ExportSuccess extends ExportState {
  const ExportSuccess({
    required this.entryCount,
    required this.format,
    this.unsupportedCount = 0,
    this.passkeyCount = 0,
  });
  final int entryCount;
  final int unsupportedCount;

  /// Passkeys in the exported scope; CSV leaves them out.
  final int passkeyCount;
  final ExportFormat format;
}

final class ExportFailure extends ExportState {
  const ExportFailure(this.reason, {this.unsupportedCount = 0});
  final ExportErrorKind reason;
  final int unsupportedCount;
}
