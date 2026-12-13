import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

/// Typed Secret Key input failures from `identity-kdf/v3`.
enum SecretKeyFormatError { malformed, checksumMismatch, accountMismatch }

class SecretKeyFormatException implements Exception {
  const SecretKeyFormatException(this.error);
  final SecretKeyFormatError error;
}

/// `PSK2` display string and Emergency Kit QR encodings of the Account Secret,
/// from the Rust core.
abstract final class SecretKeyCodec {
  static const accountSecretBytes = 32;

  /// `PSK2-` + nine groups of six Crockford base32 symbols.
  static String format(String accountId, Uint8List accountSecret) => _guard(
    () => core.formatSecretKey(
      accountId: accountId,
      accountSecret: accountSecret,
    ),
  );

  /// Parses user input bound to the account being unlocked; never derives
  /// from malformed input.
  static Uint8List parse(String accountId, String display) =>
      _guard(() => core.parseSecretKey(accountId: accountId, display: display));

  /// `palladin-kit:v1:` QR payload printed in the Emergency Kit.
  static String emergencyKitQr(String accountId, Uint8List accountSecret) =>
      _guard(
        () => core.encodeEmergencyKitQr(
          accountId: accountId,
          accountSecret: accountSecret,
        ),
      );

  /// Parses a scanned kit QR for exactly [expectedAccountId].
  static Uint8List parseEmergencyKitQr(String expectedAccountId, String raw) =>
      _guard(
        () => core.parseEmergencyKitQr(
          accountId: expectedAccountId,
          payload: raw,
        ),
      );

  static T _guard<T>(T Function() call) {
    try {
      return call();
    } on core.PalladinCryptoException catch (error) {
      throw SecretKeyFormatException(switch (error.message) {
        'secret-key-checksum-mismatch' => SecretKeyFormatError.checksumMismatch,
        'account-mismatch' => SecretKeyFormatError.accountMismatch,
        _ => SecretKeyFormatError.malformed,
      });
    }
  }
}
