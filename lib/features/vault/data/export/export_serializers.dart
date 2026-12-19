import 'dart:convert';
import 'dart:typed_data';

import '../../domain/entities/entry_entity.dart';
import 'cxf_export.dart';
import 'export_models.dart';
import 'protected_export_staging.dart';

/// Incremental serializer writing bounded UTF-8 chunks to protected staging.
abstract interface class ExportWriter {
  Future<void> start({required String vaultId, required String vaultName});
  Future<void> write(ExportRecord record);
  Future<String> finish();
  Future<void> abort();
  int get bytesWritten;
}

final class ProtectedExportWriter implements ExportWriter {
  ProtectedExportWriter({
    required this._staging,
    required this._format,
    this.maximumBytes = 50 * 1024 * 1024,
  });

  final ProtectedExportStaging _staging;
  final ExportFormat _format;
  final int maximumBytes;
  ProtectedExportSink? _sink;
  int _bytesWritten = 0;
  int _records = 0;

  @override
  int get bytesWritten => _bytesWritten;

  @override
  Future<void> start({
    required String vaultId,
    required String vaultName,
  }) async {
    _sink = await _staging.create(fileExtension: _format.extension);
    if (_format == ExportFormat.csv) {
      await _append(
        'entryId,name,type,lifecycle,revision,historical,payload\r\n',
      );
    } else if (_format == ExportFormat.cxf) {
      await _append(cxfEnvelope().$1);
    } else {
      await _append(
        '{"format":"palladin","formatVersion":2,'
        '"lifecycleSchemaVersion":1,"vault":${jsonEncode({'id': vaultId, 'name': vaultName})},'
        '"entries":[',
      );
    }
  }

  @override
  Future<void> write(ExportRecord record) async {
    if (_format == ExportFormat.cxf) {
      if (_records > 0) await _append(',');
      await _append(jsonEncode(cxfItem(_cxfItem(record))));
      _records++;
      return;
    }
    if (_format == ExportFormat.csv) {
      final metadata = [
        record.entryId,
        record.name,
        record.entryType,
        record.lifecycle,
        record.revision,
        record.historical.toString(),
      ].map((cell) => _escapeCsv(_neutraliseFormula(cell)));
      // Secret values stay byte-exact so other password managers import them
      // unchanged; the JSON object cell cannot start a formula.
      final payload = _escapeCsv(jsonEncode(record.payload));
      await _append([...metadata, payload].join(','));
      await _append('\r\n');
    } else {
      if (_records > 0) await _append(',');
      await _append(
        jsonEncode({
          'entryId': record.entryId,
          'name': record.name,
          'type': record.entryType,
          'lifecycle': record.lifecycle,
          'revision': record.revision,
          'historical': record.historical,
          'payload': record.payload,
        }),
      );
    }
    _records++;
  }

  @override
  Future<String> finish() async {
    if (_format == ExportFormat.json) await _append(']}');
    if (_format == ExportFormat.cxf) await _append(cxfEnvelope().$2);
    return (_sink ?? (throw StateError('Writer not started'))).finish();
  }

  @override
  Future<void> abort() async => _sink?.abort();

  Future<void> _append(String value) async {
    final bytes = Uint8List.fromList(utf8.encode(value));
    try {
      if (_bytesWritten + bytes.length > maximumBytes) {
        throw const ExportException(ExportErrorKind.tooLarge);
      }
      await (_sink ?? (throw StateError('Writer not started'))).append(bytes);
      _bytesWritten += bytes.length;
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  static CxfItem _cxfItem(ExportRecord record) {
    final payload = record.payload;
    String? text(String key) => payload[key] as String?;
    if (EntryTypeExtension.parse(record.entryType) == EntryType.passkey) {
      return CxfItem.passkey(
        id: record.entryId,
        title: record.name,
        passkey: Map<String, Object?>.of(payload),
        notes: text('notes'),
      );
    }
    return CxfItem.login(
      id: record.entryId,
      title: record.name,
      username: text('username'),
      password: text('password'),
      url: text('url'),
      notes: text('notes'),
      totp: text('totp'),
    );
  }

  static String _neutraliseFormula(String value) =>
      value.startsWith(RegExp('[=+\\-@\t\r]')) ? "'$value" : value;

  static String _escapeCsv(String value) {
    if (value.contains(',') ||
        value.contains('"') ||
        value.contains('\n') ||
        value.contains('\r')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }
}
