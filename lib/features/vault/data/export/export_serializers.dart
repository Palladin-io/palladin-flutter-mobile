import 'dart:convert';
import 'dart:typed_data';

import '../../domain/entities/entry_entity.dart';
import '../../domain/entities/totp_config.dart';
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
      // The web panel's Palladin JSON (schema v1), so every client imports it.
      final header = jsonEncode({
        'version': 1,
        'exportedAt': DateTime.now().toUtc().toIso8601String(),
        'encrypted': false,
      });
      await _append(
        '${header.substring(0, header.length - 1)},"vaults":['
        '${jsonEncode({'id': vaultId, 'name': vaultName}).replaceFirst(RegExp(r'}$'), '')},'
        '"entries":[',
      );
    }
  }

  @override
  Future<void> write(ExportRecord record) async {
    if (_format == ExportFormat.cxf) {
      if (_records > 0) await _append(',');
      final item = cxfItem(_cxfItem(record));
      try {
        await _append(jsonEncode(item));
      } finally {
        _clearCopies(item);
      }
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
      final entry = _palladinEntry(record);
      try {
        await _append(jsonEncode(entry));
      } finally {
        _clearCopies(entry);
      }
    }
    _records++;
  }

  @override
  Future<String> finish() async {
    if (_format == ExportFormat.json) await _append(']}]}');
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

  /// One Entry as the web panel writes it; a passkey keeps every stored
  /// field in `passkey`, as in the web export.
  static Map<String, Object?> _palladinEntry(ExportRecord record) {
    final payload = record.payload;
    final type = EntryTypeExtension.parse(record.entryType);
    final passkey = type == EntryType.passkey
        ? (Map<String, Object?>.of(payload)
            ..remove('notes')
            ..remove('fields')
            ..remove('customFields'))
        : null;
    return {
      'id': record.entryId,
      'name': record.name,
      'type': type.toWire(),
      if (passkey == null) ...{
        'username': payload['username'],
        'password': payload['password'],
        // A Script's executable text is its single secret, as in the web schema.
        'value': type == EntryType.script
            ? payload['source']
            : payload['value'],
        'urlDomain': payload['url'],
        'totp': _totpUri(payload['totp']),
        'cardholderName': payload['cardholderName'],
        'cardNumber': payload['cardNumber'],
        'cvv': payload['cvv'],
        'expiryMonth': payload['expiryMonth'],
        'expiryYear': payload['expiryYear'],
        'billingAddress': payload['billingAddress'],
        'interpreter': payload['interpreter'],
        'execution': payload['execution'],
        'refs': payload['refs'],
      },
      'notes': payload['notes'],
      'passkey': ?passkey,
      // The export session yields canonical content; `fields` is the UI shape.
      'customFields': payload['customFields'] ?? payload['fields'],
      'state': record.lifecycle,
      'revision': record.revision,
      'historical': record.historical,
    }..removeWhere((_, value) => value == null);
  }

  /// Drops the serializer's own maps, which hold copied secrets such as a
  /// passkey key; the record's payload is cleared by its owner.
  static void _clearCopies(Object? value) {
    if (value is Map) {
      value.values.forEach(_clearCopies);
      try {
        value.clear();
      } on UnsupportedError {
        // A constant collection holds no copied secret.
      }
    } else if (value is List) {
      value.forEach(_clearCopies);
    }
  }

  /// Canonical content holds TOTP as an object; both file formats carry the
  /// `otpauth://` URI.
  static String? _totpUri(Object? totp) =>
      totp is String ? totp : canonicalTotpUri(totp);

  static CxfItem _cxfItem(ExportRecord record) {
    final payload = record.payload;
    String? text(String key) => payload[key] as String?;
    if (EntryTypeExtension.parse(record.entryType) == EntryType.passkey) {
      return CxfItem.passkey(
        id: record.entryId,
        title: record.name,
        passkey: payload,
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
      totp: _totpUri(payload['totp']),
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
