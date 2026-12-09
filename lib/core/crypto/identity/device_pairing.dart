import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import '../kem/xwing.dart';

/// Rejections from `identity-kdf/v3` `devicePairing.reject`.
enum DevicePairingError {
  malformedQr,
  recipientKeyDigestMismatch,
  challengeMismatch,
  malformedEnvelope,
  aeadFailure,
}

class DevicePairingException implements Exception {
  const DevicePairingException(this.error);
  final DevicePairingError error;
}

/// Which device shows the QR code.
enum PairingQrRole { recipientShows, senderShows }

/// Parsed `palladin-pair:v2:` QR payload.
final class PairingQr {
  PairingQr._(this.role, this.transferId, this.binding);

  final PairingQrRole role;

  /// Transfer id as the backend's RFC 4122 UUID; the QR carries its 16
  /// network-order bytes as unpadded base64url.
  final String transferId;

  /// `SHA-256(recipientPublicKey)` (recipient shows) or the server challenge
  /// (sender shows), as decoded bytes.
  final Uint8List binding;

  static const _recipientPrefix = 'palladin-pair:v2:r:';
  static const _senderPrefix = 'palladin-pair:v2:s:';

  static String recipientShows(String transferId, Uint8List recipientKey) =>
      '$_recipientPrefix${_b64(_uuidBytes(transferId))}.'
      '${_b64(sha256.convert(recipientKey).bytes)}';

  static String senderShows(String transferId, Uint8List challenge) =>
      '$_senderPrefix${_b64(_uuidBytes(transferId))}.${_b64(challenge)}';

  static PairingQr parse(String raw) {
    final (role, rest) = raw.startsWith(_recipientPrefix)
        ? (PairingQrRole.recipientShows, raw.substring(_recipientPrefix.length))
        : raw.startsWith(_senderPrefix)
        ? (PairingQrRole.senderShows, raw.substring(_senderPrefix.length))
        : throw const DevicePairingException(DevicePairingError.malformedQr);
    final parts = rest.split('.');
    if (parts.length != 2) {
      throw const DevicePairingException(DevicePairingError.malformedQr);
    }
    return PairingQr._(
      role,
      _uuidString(_decode(parts[0], 16, DevicePairingError.malformedQr)),
      _decode(parts[1], 32, DevicePairingError.malformedQr),
    );
  }
}

/// Offer both devices display as a SAS before the Secret Key is sealed.
final class PairingOffer {
  PairingOffer._(
    this.accountId,
    this._transferId,
    this._challenge,
    this._recipientPublicKey,
  );

  /// Builds the offer from backend session state, checking it against the
  /// independently scanned QR so a substituted key or challenge creates no
  /// envelope.
  factory PairingOffer.verify({
    required String accountId,
    required String transferId,
    required Uint8List challenge,
    required Uint8List recipientPublicKey,
    required PairingQr scanned,
  }) {
    if (recipientPublicKey.length != XWing.publicKeyBytes ||
        challenge.length != 32 ||
        scanned.transferId != transferId.toLowerCase()) {
      throw const DevicePairingException(DevicePairingError.malformedEnvelope);
    }
    final digest = Uint8List.fromList(sha256.convert(recipientPublicKey).bytes);
    switch (scanned.role) {
      case PairingQrRole.recipientShows when !_equal(scanned.binding, digest):
        throw const DevicePairingException(
          DevicePairingError.recipientKeyDigestMismatch,
        );
      case PairingQrRole.senderShows when !_equal(scanned.binding, challenge):
        throw const DevicePairingException(
          DevicePairingError.challengeMismatch,
        );
      default:
        break;
    }
    return PairingOffer._(
      accountId,
      _uuidBytes(transferId),
      Uint8List.fromList(challenge),
      Uint8List.fromList(recipientPublicKey),
    );
  }

  /// Recipient-side offer over its own in-memory key.
  factory PairingOffer.forRecipient({
    required String accountId,
    required String transferId,
    required Uint8List challenge,
    required Uint8List recipientPublicKey,
  }) => PairingOffer._(
    accountId,
    _uuidBytes(transferId),
    Uint8List.fromList(challenge),
    Uint8List.fromList(recipientPublicKey),
  );

  final String accountId;
  final Uint8List _transferId;
  final Uint8List _challenge;
  final Uint8List _recipientPublicKey;

  Uint8List get offerBytes => _guard(
    () => core.pairingOffer(
      accountId: accountId,
      transferId: _b64(_transferId),
      challenge: _b64(_challenge),
      recipientPublicKey: _recipientPublicKey,
    ),
  );

  String get sas => shortAuthenticationString(offerBytes);
}

/// First 50 bits of `SHA-256(offerBytes)`, lowercase Crockford, `5-5`;
/// shared by device pairing and QR sign-in over their own offer bytes.
String shortAuthenticationString(List<int> offerBytes) =>
    core.pairingSas(offer: offerBytes);

/// Marker that the user compared the SAS on both devices.
final class ConfirmedPairingOffer {
  const ConfirmedPairingOffer(this.offer);
  final PairingOffer offer;
}

/// Wire envelope `{kemCiphertext, ciphertext}`.
final class PairingEnvelope {
  const PairingEnvelope({
    required this.kemCiphertext,
    required this.ciphertext,
  });

  /// Exactly the two envelope fields of `identity-kdf/v3`; an unknown or
  /// missing field is `malformed-envelope` before decapsulation.
  factory PairingEnvelope.fromJson(Map<String, Object?> json) {
    final kemCiphertext = json['kemCiphertext'];
    final ciphertext = json['ciphertext'];
    if (json.length != 2 || kemCiphertext is! String || ciphertext is! String) {
      throw const DevicePairingException(DevicePairingError.malformedEnvelope);
    }
    return PairingEnvelope(
      kemCiphertext: kemCiphertext,
      ciphertext: ciphertext,
    );
  }
  final String kemCiphertext;
  final String ciphertext;
}

/// Seals and opens the Account Secret for device-to-device transfer.
class DevicePairingCrypto {
  const DevicePairingCrypto();

  /// Fresh single-use recipient key pair kept in memory only.
  Future<(Uint8List seed, Uint8List publicKey)> generateRecipientKey() async {
    const xwing = XWing();
    final seed = xwing.generateSeed();
    return (seed, xwing.publicKeyFromSeed(seed));
  }

  Future<PairingEnvelope> seal({
    required ConfirmedPairingOffer confirmed,
    required Uint8List recipientPublicKey,
    required Uint8List accountSecret,
    Uint8List? encapsulationRandomness,
  }) async {
    final offer = confirmed.offer;
    if (accountSecret.length != 32 ||
        !_equal(recipientPublicKey, offer._recipientPublicKey)) {
      throw const DevicePairingException(
        DevicePairingError.recipientKeyDigestMismatch,
      );
    }
    final envelope = _guard(
      () => encapsulationRandomness == null
          ? core.pairingSeal(
              accountId: offer.accountId,
              transferId: _b64(offer._transferId),
              challenge: _b64(offer._challenge),
              recipientPublicKey: recipientPublicKey,
              accountSecret: accountSecret,
            )
          : vectors.pairingSealForVectors(
              accountId: offer.accountId,
              transferId: _b64(offer._transferId),
              challenge: _b64(offer._challenge),
              recipientPublicKey: recipientPublicKey,
              accountSecret: accountSecret,
              encapsulationRandomness: encapsulationRandomness,
            ),
    );
    return PairingEnvelope(
      kemCiphertext: envelope.kemCiphertext,
      ciphertext: envelope.ciphertext,
    );
  }

  Future<Uint8List> open({
    required PairingOffer offer,
    required PairingEnvelope envelope,
    required Uint8List recipientSeed,
  }) async => _guard(
    () => core.pairingOpen(
      accountId: offer.accountId,
      transferId: _b64(offer._transferId),
      challenge: _b64(offer._challenge),
      seed: recipientSeed,
      kemCiphertext: envelope.kemCiphertext,
      ciphertext: envelope.ciphertext,
    ),
  );
}

/// Opens the X-Wing account recovery challenge v2 (`identity-kdf/v3`).
class RecoveryChallengeV2Crypto {
  const RecoveryChallengeV2Crypto();

  /// Returns the 32-byte challenge secret; [userId] is the authenticated
  /// session user, never a value from the challenge response.
  Future<Uint8List> open({
    required String encodedPackage,
    required String userId,
    required core.SecretKeyHandle memberPrivateKey,
  }) async => _guard(
    () => core.openAccountRecoveryChallenge(
      version: 2,
      challenge: encodedPackage,
      userId: userId,
      privateKey: memberPrivateKey,
    ),
  );
}

/// Maps the core's pairing and recovery codes onto [DevicePairingError].
T _guard<T>(T Function() call) {
  try {
    return call();
  } on core.PalladinCryptoException catch (error) {
    final code = switch (error.message) {
      'malformed-qr' => DevicePairingError.malformedQr,
      'recipient-key-digest-mismatch' =>
        DevicePairingError.recipientKeyDigestMismatch,
      'challenge-mismatch' => DevicePairingError.challengeMismatch,
      'malformed-envelope' => DevicePairingError.malformedEnvelope,
      'aead-failure' => DevicePairingError.aeadFailure,
      _ => null,
    };
    if (code == null) rethrow;
    throw DevicePairingException(code);
  }
}

Uint8List _decode(String value, int length, DevicePairingError error) {
  if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value)) {
    throw DevicePairingException(error);
  }
  try {
    final bytes = Uint8List.fromList(
      base64Url.decode(base64Url.normalize(value)),
    );
    if (bytes.length == length && _b64(bytes) == value) return bytes;
  } on FormatException {
    // Reported below with the caller's typed error.
  }
  throw DevicePairingException(error);
}

bool _equal(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  var difference = 0;
  for (var i = 0; i < left.length; i++) {
    difference |= left[i] ^ right[i];
  }
  return difference == 0;
}

Uint8List _uuidBytes(String value) {
  final hex = value.replaceAll('-', '');
  if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(hex)) {
    throw const DevicePairingException(DevicePairingError.malformedEnvelope);
  }
  return Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

String _uuidString(Uint8List bytes) {
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
