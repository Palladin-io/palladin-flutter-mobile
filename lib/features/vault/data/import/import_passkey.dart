import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'import_models.dart';

/// Why an imported passkey cannot be kept; the preview names it next to the
/// passkey instead of dropping it silently.
enum PasskeySkipReason { algorithm, counter, invalid }

/// A passkey from a source file: the content to store, or why it is skipped.
/// [content] holds the PKCS#8 private key and lives only in memory.
final class ParsedPasskey {
  const ParsedPasskey._(this.content, this.skipReason, [this.algorithmName]);

  /// Every stored passkey field except notes and custom fields.
  final Map<String, Object?>? content;
  final PasskeySkipReason? skipReason;

  /// The source's name of an unsupported algorithm, when it states one.
  final String? algorithmName;

  bool get supported => skipReason == null;

  /// COSE identifier of a kept passkey.
  int? get algorithm => content?['algorithm'] as int?;
}

final _base64Url = RegExp(r'^[A-Za-z0-9_-]+$');
final _guid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

/// A passkey from a Palladin JSON export: every field it stores.
ParsedEntry palladinPasskey(Map<String, dynamic> entry, {String? folder}) {
  final source = _object(entry['passkey']) ?? const <String, dynamic>{};
  final extensions = _object(source['fido2Extensions']);
  return _passkeyEntry(
    label: _text(entry['name']),
    fields: {
      'credentialId': _base64UrlText(source['credentialId']) ?? '',
      'rpId': _text(source['rpId']) ?? '',
      'rpName': _text(source['rpName']),
      'userHandle': _base64UrlText(source['userHandle']),
      'username': _text(source['username']) ?? '',
      'userDisplayName': _text(source['userDisplayName']),
      'createdAt': _instant(source['createdAt']),
      'fido2Extensions': ?extensions,
    },
    encodedKey: source['privateKey'],
    notes: _text(entry['notes']),
    folder: folder,
  );
}

/// Each passkey of a Bitwarden login becomes its own Entry named after the
/// login (owner decision: a login with a passkey imports as two Entries).
List<ParsedEntry> bitwardenPasskeys(
  String? label,
  Object? raw, {
  String? notes,
  String? folder,
}) {
  if (raw is! List) return const [];
  return [
    for (final item in raw)
      if (item is! Map)
        _skipped(label, PasskeySkipReason.invalid, folder: folder)
      else if (_text(item['keyAlgorithm']) != 'ECDSA' ||
          _text(item['keyCurve']) != 'P-256')
        _skipped(
          label,
          PasskeySkipReason.algorithm,
          folder: folder,
          algorithmName: [
            _text(item['keyAlgorithm']),
            _text(item['keyCurve']),
          ].whereType<String>().join(' '),
        )
      // A synchronized passkey cannot keep a device counter; a used one would
      // be rejected by the service.
      else if ((item['counter'] ?? '0').toString().trim() != '0')
        _skipped(label, PasskeySkipReason.counter, folder: folder)
      else
        _passkeyEntry(
          label: label,
          fields: {
            'credentialId': _bitwardenCredentialId(item['credentialId']) ?? '',
            'rpId': _text(item['rpId']) ?? '',
            'rpName': _text(item['rpName']),
            'userHandle': _base64UrlText(item['userHandle']),
            'username': _text(item['userName']) ?? '',
            'userDisplayName': _text(item['userDisplayName']),
            'createdAt': _instant(item['creationDate']),
          },
          encodedKey: item['keyValue'],
          notes: notes,
          folder: folder,
        ),
  ];
}

/// A FIDO CXF 1.0 `passkey` credential of an item.
ParsedEntry cxfPasskey(
  String? label,
  Map<String, dynamic> credential,
  Object? createdAt, {
  String? notes,
}) {
  final extensions = _object(credential['fido2Extensions']);
  return _passkeyEntry(
    label: label,
    fields: {
      'credentialId': _base64UrlText(credential['credentialId']) ?? '',
      'rpId': _text(credential['rpId']) ?? '',
      'rpName': null,
      'userHandle': _base64UrlText(credential['userHandle']),
      'username': _text(credential['username']) ?? '',
      'userDisplayName': _text(credential['userDisplayName']),
      'createdAt': _instant(createdAt),
      'fido2Extensions': ?extensions,
    },
    encodedKey: credential['key'],
    notes: notes,
  );
}

ParsedEntry _passkeyEntry({
  required String? label,
  required Map<String, Object?> fields,
  required Object? encodedKey,
  String? notes,
  String? folder,
}) {
  final key = encodedKey is String
      ? _importPrivateKey(encodedKey.trim())
      : PasskeySkipReason.invalid;
  if (key is PasskeySkipReason) return _skipped(label, key, folder: folder);
  final rpId = fields['rpId'] as String;
  if ((fields['credentialId'] as String).isEmpty || rpId.isEmpty) {
    return _skipped(label, PasskeySkipReason.invalid, folder: folder);
  }
  final (algorithm, privateKey) = key as (int, String);
  final username = fields['username'] as String;
  return ParsedEntry(
    name: label ?? rpId,
    username: username.isEmpty ? null : username,
    urlDomain: rpId,
    notes: notes,
    folder: folder,
    passkey: ParsedPasskey._({
      ...fields,
      'algorithm': algorithm,
      'privateKey': privateKey,
    }, null),
  );
}

ParsedEntry _skipped(
  String? label,
  PasskeySkipReason reason, {
  String? folder,
  String? algorithmName,
}) => ParsedEntry(
  name: label,
  folder: folder,
  passkey: ParsedPasskey._(
    null,
    reason,
    algorithmName == null || algorithmName.isEmpty ? null : algorithmName,
  ),
);

/// The key to store for a base64url PKCS#8 key, as the shared core accepts it.
Object _importPrivateKey(String encoded) {
  if (encoded.isEmpty || !_base64Url.hasMatch(encoded.replaceAll('=', ''))) {
    return PasskeySkipReason.invalid;
  }
  Uint8List bytes;
  try {
    bytes = base64Url.decode(base64Url.normalize(encoded));
  } on FormatException {
    return PasskeySkipReason.invalid;
  }
  try {
    final key = core.passkeyNormalizePrivateKey(pkcs8: bytes);
    try {
      return (key.algorithm, base64Url.encode(key.pkcs8).replaceAll('=', ''));
    } finally {
      key.pkcs8.fillRange(0, key.pkcs8.length, 0);
    }
  } on core.PalladinCryptoException catch (error) {
    return error.message == 'unsupported-algorithm'
        ? PasskeySkipReason.algorithm
        : PasskeySkipReason.invalid;
  } finally {
    bytes.fillRange(0, bytes.length, 0);
  }
}

/// Bitwarden names its own credential IDs as GUIDs and others as `b64.` +
/// base64url.
String? _bitwardenCredentialId(Object? value) {
  final candidate = _text(value);
  if (candidate == null) return null;
  if (candidate.startsWith('b64.')) {
    return _base64UrlText(candidate.substring(4));
  }
  if (!_guid.hasMatch(candidate)) return null;
  final hex = candidate.replaceAll('-', '');
  final bytes = [
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];
  return base64Url.encode(bytes).replaceAll('=', '');
}

Map<String, dynamic>? _object(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : null;

String? _text(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

String? _base64UrlText(Object? value) {
  final candidate = _text(value);
  return candidate != null && _base64Url.hasMatch(candidate) ? candidate : null;
}

/// RFC 3339 UTC instant, or null when the source has no readable date.
String? _instant(Object? value) {
  if (value is num && value.isFinite) {
    return DateTime.fromMillisecondsSinceEpoch(
      (value * 1000).round(),
      isUtc: true,
    ).toIso8601String();
  }
  final candidate = _text(value);
  final time = candidate == null ? null : DateTime.tryParse(candidate);
  return time?.toUtc().toIso8601String();
}
