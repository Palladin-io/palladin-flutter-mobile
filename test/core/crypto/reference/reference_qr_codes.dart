import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Pre-switch Dart QR sign-in and device-pairing code handling, kept only as
/// the differential gate's reference (CVT-690); removed after the switch.
abstract final class ReferenceQrCodes {
  static const _qrPrefix = 'palladin-qr-sign-in:v1:';
  static const _recipientPrefix = 'palladin-pair:v2:r:';
  static const _senderPrefix = 'palladin-pair:v2:s:';

  /// `(signInId, challenge, digest)` as canonical base64url, or null.
  static (String, String, String)? parseQrSignIn(String raw) {
    if (raw.length > 160 || !raw.startsWith(_qrPrefix)) return null;
    final parts = raw.substring(_qrPrefix.length).split('.');
    if (parts.length != 3) return null;
    if (_exact(parts[0], 16) == null ||
        _exact(parts[1], 32) == null ||
        _exact(parts[2], 32) == null) {
      return null;
    }
    return (parts[0], parts[1], parts[2]);
  }

  /// `(flow, transferId, value)` as canonical base64url, or null.
  static (String, String, String)? parsePairing(String raw) {
    final (flow, rest) = raw.startsWith(_recipientPrefix)
        ? ('recipient-shows-qr', raw.substring(_recipientPrefix.length))
        : raw.startsWith(_senderPrefix)
        ? ('sender-shows-qr', raw.substring(_senderPrefix.length))
        : (null, '');
    if (flow == null) return null;
    final parts = rest.split('.');
    if (parts.length != 2 ||
        _exact(parts[0], 16) == null ||
        _exact(parts[1], 32) == null) {
      return null;
    }
    return (flow, parts[0], parts[1]);
  }

  static String recipientShows(Uint8List transferId, Uint8List recipientKey) =>
      '$_recipientPrefix${_b64(transferId)}.'
      '${_b64(sha256.convert(recipientKey).bytes)}';

  static String senderShows(Uint8List transferId, Uint8List challenge) =>
      '$_senderPrefix${_b64(transferId)}.${_b64(challenge)}';

  static String digest(Uint8List publicKey) =>
      _b64(sha256.convert(publicKey).bytes);

  static Uint8List? _exact(String value, int length) {
    if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value)) return null;
    try {
      final bytes = Uint8List.fromList(
        base64Url.decode(base64Url.normalize(value)),
      );
      if (bytes.length == length && _b64(bytes) == value) return bytes;
    } on FormatException {
      return null;
    }
    return null;
  }

  static String _b64(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');
}
