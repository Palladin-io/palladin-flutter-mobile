import 'dart:convert';

/// One login or passkey written to a FIDO CXF 1.0 file. Values live only in
/// memory and are cleared by the caller after serialization.
final class CxfItem {
  const CxfItem.login({
    required this.id,
    required this.title,
    this.username,
    this.password,
    this.url,
    this.notes,
    this.totp,
  }) : passkey = null;

  /// [passkey] holds the stored passkey content, with its PKCS#8 key.
  const CxfItem.passkey({
    required this.id,
    required this.title,
    required Map<String, Object?> this.passkey,
    this.notes,
  }) : username = null,
       password = null,
       url = null,
       totp = null;

  final String id;
  final String title;
  final String? username;
  final String? password;
  final String? url;
  final String? notes;

  /// `otpauth://` URI of a login.
  final String? totp;
  final Map<String, Object?>? passkey;
}

/// FIDO CXF 1.0 JSON, in the same shape as the web panel: one item per Entry,
/// logins as `basic-auth`/`totp`/`note`, passkeys with their PKCS#8 `key`.
String cxfJson(List<CxfItem> items, {DateTime? now}) {
  final time = now ?? DateTime.now();
  final serialized = [for (final item in items) _item(item)];
  try {
    return const JsonEncoder.withIndent('  ').convert({
      'version': {'major': 1, 'minor': 0},
      'exporterRpId': 'palladin.io',
      'exporterDisplayName': 'Palladin',
      'timestamp': time.millisecondsSinceEpoch ~/ 1000,
      'accounts': [
        {
          'id': _textId('palladin'),
          'username': '',
          'email': '',
          'collections': <Object>[],
          'items': serialized,
        },
      ],
    });
  } finally {
    serialized.forEach(clearSerializedCopies);
  }
}

/// Drops the maps a CXF item built, which hold copied secrets such as a
/// passkey key. Shallow on purpose: nested values still belong to the caller.
void clearSerializedCopies(Map<String, Object?> item) {
  final credentials = item['credentials'];
  if (credentials is List) {
    for (final credential in credentials) {
      if (credential is Map) credential.clear();
    }
  }
  item.clear();
}

/// One passkey as a CXF 1.0 file: what its copy action puts on the
/// clipboard, importable like a CXF export.
String cxfPasskeyJson(String name, Map<String, Object?> passkey) => cxfJson([
  CxfItem.passkey(
    id: passkey['credentialId'] as String,
    title: name,
    passkey: passkey,
    notes: passkey['notes'] as String?,
  ),
]);

/// The CXF item of one Entry, for a streaming writer.
Map<String, Object?> cxfItem(CxfItem item) => _item(item);

/// A streaming writer's file prefix up to the item list, and its suffix.
(String, String) cxfEnvelope({DateTime? now}) {
  final time = now ?? DateTime.now();
  final prefix = jsonEncode({
    'version': {'major': 1, 'minor': 0},
    'exporterRpId': 'palladin.io',
    'exporterDisplayName': 'Palladin',
    'timestamp': time.millisecondsSinceEpoch ~/ 1000,
  });
  return (
    '${prefix.substring(0, prefix.length - 1)},"accounts":[{"id":"${_textId('palladin')}",'
        '"username":"","email":"","collections":[],"items":[',
    ']}]}',
  );
}

Map<String, Object?> _item(CxfItem item) {
  final passkey = item.passkey;
  final credentials = passkey == null ? _login(item) : [_passkey(passkey)];
  final notes = item.notes;
  if (notes != null && notes.isNotEmpty) {
    credentials.add({'type': 'note', 'content': _field(notes)});
  }
  final url = passkey == null ? item.url : 'https://${passkey['rpId']}';
  final createdAt = _seconds(passkey?['createdAt']);
  return {
    'id': _textId(item.id),
    'creationAt': ?createdAt,
    'title': item.title,
    if (url != null && url.isNotEmpty)
      'scope': {
        'urls': [url],
        'androidApps': <Object>[],
      },
    'credentials': credentials,
  };
}

List<Map<String, Object?>> _login(CxfItem item) {
  final credentials = <Map<String, Object?>>[];
  final username = item.username;
  final password = item.password;
  if ((username?.isNotEmpty ?? false) || (password?.isNotEmpty ?? false)) {
    credentials.add({
      'type': 'basic-auth',
      if (username != null && username.isNotEmpty) 'username': _field(username),
      if (password != null && password.isNotEmpty)
        'password': _field(password, 'concealed-string'),
    });
  }
  final totp = _totp(item.totp);
  if (totp != null) credentials.add(totp);
  return credentials;
}

Map<String, Object?> _passkey(Map<String, Object?> passkey) {
  final username = (passkey['username'] as String?) ?? '';
  return {
    'type': 'passkey',
    'credentialId': passkey['credentialId'],
    'rpId': passkey['rpId'],
    'username': username,
    'userDisplayName': (passkey['userDisplayName'] as String?) ?? username,
    'userHandle': (passkey['userHandle'] as String?) ?? '',
    'key': passkey['privateKey'],
    'fido2Extensions': ?passkey['fido2Extensions'],
  };
}

Map<String, Object?>? _totp(String? uri) {
  if (uri == null) return null;
  final parsed = Uri.tryParse(uri);
  final secret = parsed?.queryParameters['secret'];
  if (parsed == null || parsed.scheme != 'otpauth' || secret == null) {
    return null;
  }
  final query = parsed.queryParameters;
  return {
    'type': 'totp',
    'secret': secret,
    'period': int.tryParse(query['period'] ?? '') ?? 30,
    'digits': int.tryParse(query['digits'] ?? '') ?? 6,
    'algorithm': (query['algorithm'] ?? 'SHA1').toLowerCase(),
    'issuer': ?query['issuer'],
  };
}

Map<String, Object?> _field(String value, [String type = 'string']) => {
  'fieldType': type,
  'value': value,
};

int? _seconds(Object? instant) {
  final time = instant is String ? DateTime.tryParse(instant) : null;
  return time == null ? null : time.millisecondsSinceEpoch ~/ 1000;
}

String _textId(String value) =>
    base64Url.encode(utf8.encode(value)).replaceAll('=', '');
