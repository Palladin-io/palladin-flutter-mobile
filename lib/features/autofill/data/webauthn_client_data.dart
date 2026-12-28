import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

/// WebAuthn `CollectedClientData` built by the provider when the platform did
/// not supply a client data hash (an Android app calling Credential Manager).
/// `origin` comes from the platform's caller identity, never from the request.
final class WebAuthnClientData {
  WebAuthnClientData._(this.json);

  factory WebAuthnClientData.build({
    required bool create,
    required String challenge,
    required String origin,
    String? androidPackageName,
  }) {
    final bytes = base64Url.decode(base64Url.normalize(challenge));
    if (bytes.isEmpty || bytes.length > 1024) {
      throw const FormatException('Invalid WebAuthn challenge');
    }
    // Member order follows the specification's serialization.
    final members = <String, Object>{
      'type': create ? 'webauthn.create' : 'webauthn.get',
      'challenge': base64Url.encode(bytes).replaceAll('=', ''),
      'origin': origin,
      'crossOrigin': false,
      'androidPackageName': ?androidPackageName,
    };
    return WebAuthnClientData._(utf8.encode(jsonEncode(members)));
  }

  final Uint8List json;

  Uint8List get hash => core.sha256(input: json);

  String get encoded => base64Url.encode(json).replaceAll('=', '');
}
