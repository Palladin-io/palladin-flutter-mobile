import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import 'device_pairing.dart';

/// Phone-side rejections from palladin-protocol `qr-sign-in/v1`.
enum QrSignInError {
  malformedQr,
  challengeMismatch,
  recipientKeyDigestMismatch,
  malformedMaterial,
  unsupportedMemberKeySuite,
}

/// Carries only a contract error; never key material.
class QrSignInException implements Exception {
  const QrSignInException(this.error);
  final QrSignInError error;
}

/// Parsed `palladin-qr-sign-in:v1:` payload shown by the browser.
final class QrSignInQr {
  QrSignInQr._(this.signInId, this._challenge, this._digest);

  static const prefix = 'palladin-qr-sign-in:v1:';

  /// Canonical unpadded base64url of the 16-byte id, as used in API paths.
  final String signInId;
  final Uint8List _challenge;
  final Uint8List _digest;

  /// Whether [raw] claims to be a QR sign-in code; [parse] still decides.
  static bool hasPrefix(String raw) => raw.startsWith(prefix);

  /// Parsed by the shared core; any malformed code fails closed.
  static QrSignInQr parse(String raw) {
    final core.ScannedQrSignIn scanned;
    try {
      scanned = core.qrSignInParseQr(payload: raw);
    } on core.PalladinCryptoException {
      throw const QrSignInException(QrSignInError.malformedQr);
    }
    return QrSignInQr._(
      scanned.signInId,
      _exact(scanned.challenge, 32, QrSignInError.malformedQr),
      _exact(scanned.recipientPublicKeyDigest, 32, QrSignInError.malformedQr),
    );
  }
}

/// SAS offer built from the phone's own account and the scanned QR values.
final class QrSignInOffer {
  QrSignInOffer._(
    this._accountId,
    this._scanned,
    this._servedChallenge,
    this.recipientPublicKey,
  );

  /// Accepts the backend session only when its challenge and recipient key
  /// match the independently scanned QR code, so a substituted key or
  /// challenge never receives sign-in material. The core seal repeats both
  /// checks.
  factory QrSignInOffer.verify({
    required String accountId,
    required QrSignInQr scanned,
    required String servedChallenge,
    required String servedRecipientPublicKey,
  }) {
    final challenge = _exact(
      servedChallenge,
      32,
      QrSignInError.challengeMismatch,
    );
    if (!_equal(challenge, scanned._challenge)) {
      throw const QrSignInException(QrSignInError.challengeMismatch);
    }
    final publicKey = _exact(
      servedRecipientPublicKey,
      _xwingPublicKeyBytes,
      QrSignInError.recipientKeyDigestMismatch,
    );
    final String digest;
    try {
      digest = core.qrSignInRecipientKeyDigest(recipientPublicKey: publicKey);
    } on core.PalladinCryptoException {
      throw const QrSignInException(QrSignInError.recipientKeyDigestMismatch);
    }
    if (digest != _b64(scanned._digest)) {
      throw const QrSignInException(QrSignInError.recipientKeyDigestMismatch);
    }
    return QrSignInOffer._(accountId, scanned, servedChallenge, publicKey)
      ..offerBytes;
  }

  final String _accountId;
  final QrSignInQr _scanned;
  final String _servedChallenge;
  final Uint8List recipientPublicKey;

  String get signInId => _scanned.signInId;

  Uint8List get offerBytes => _guard(
    () => core.qrSignInOffer(
      accountId: _accountId,
      signInId: _scanned.signInId,
      challenge: _b64(_scanned._challenge),
      recipientPublicKeyDigest: _b64(_scanned._digest),
    ),
  );

  String get sas => shortAuthenticationString(offerBytes);
}

/// Marker that the user compared the SAS and passed device-owner
/// verification for this approval.
final class ConfirmedQrSignInOffer {
  const ConfirmedQrSignInOffer(this.offer);
  final QrSignInOffer offer;
}

/// Material handed to the browser. The caller owns and wipes [accountSecret];
/// [memberPrivateKey] is borrowed from the session.
final class QrSignInMaterial {
  const QrSignInMaterial({
    required this.memberPrivateKey,
    required this.memberKeyVersion,
    required this.memberKeySuiteId,
    required this.accountSecret,
  });

  /// The account's current member key.
  final core.SecretKeyHandle memberPrivateKey;
  final int memberKeyVersion;
  final String memberKeySuiteId;

  /// 32-byte Account Secret (Secret Key).
  final Uint8List accountSecret;

  void wipe() => accountSecret.fillRange(0, accountSecret.length, 0);
}

/// Wire envelope `{kemCiphertext, ciphertext}` for the approve endpoint.
final class QrSignInEnvelope {
  const QrSignInEnvelope({
    required this.kemCiphertext,
    required this.ciphertext,
  });
  final String kemCiphertext;
  final String ciphertext;
}

/// Seals the member key and the Secret Key to the browser's one-time X-Wing
/// key (`qr-sign-in/v1`) through the shared core.
class QrSignInCrypto {
  const QrSignInCrypto();

  /// [encapsulationRandomness] only reproduces vectors in tests; production
  /// builds of the core reject it.
  Future<QrSignInEnvelope> seal({
    required ConfirmedQrSignInOffer confirmed,
    required QrSignInMaterial material,
    @visibleForTesting Uint8List? encapsulationRandomness,
  }) async {
    final offer = confirmed.offer;
    final scanned = offer._scanned;
    final envelope = _guard(
      () => encapsulationRandomness == null
          ? core.qrSignInSeal(
              accountId: offer._accountId,
              signInId: scanned.signInId,
              challenge: _b64(scanned._challenge),
              recipientPublicKeyDigest: _b64(scanned._digest),
              servedChallenge: offer._servedChallenge,
              recipientPublicKey: offer.recipientPublicKey,
              memberPrivateKey: material.memberPrivateKey,
              memberKeyVersion: material.memberKeyVersion.toDouble(),
              memberKeySuiteId: material.memberKeySuiteId,
              accountSecret: material.accountSecret,
            )
          : _sealForVectors(offer, material, encapsulationRandomness),
    );
    return QrSignInEnvelope(
      kemCiphertext: envelope.kemCiphertext,
      ciphertext: envelope.ciphertext,
    );
  }

  core.TransferEnvelope _sealForVectors(
    QrSignInOffer offer,
    QrSignInMaterial material,
    Uint8List encapsulationRandomness,
  ) {
    final scanned = offer._scanned;
    // Transitional (decision 34): the vector-only core entry point takes bytes.
    final memberKeyBytes = vectors.exportKeyBytes(
      key: material.memberPrivateKey,
    );
    try {
      return vectors.qrSignInSealForVectors(
        accountId: offer._accountId,
        signInId: scanned.signInId,
        challenge: _b64(scanned._challenge),
        recipientPublicKeyDigest: _b64(scanned._digest),
        servedChallenge: offer._servedChallenge,
        recipientPublicKey: offer.recipientPublicKey,
        memberPrivateKey: memberKeyBytes,
        memberKeyVersion: material.memberKeyVersion.toDouble(),
        memberKeySuiteId: material.memberKeySuiteId,
        accountSecret: material.accountSecret,
        encapsulationRandomness: encapsulationRandomness,
      );
    } finally {
      memberKeyBytes.fillRange(0, memberKeyBytes.length, 0);
    }
  }
}

/// Maps the core's `qr-sign-in/v1` codes; anything else is malformed input.
T _guard<T>(T Function() call) {
  try {
    return call();
  } on core.PalladinCryptoException catch (error) {
    throw QrSignInException(switch (error.message) {
      'malformed-qr' => QrSignInError.malformedQr,
      'challenge-mismatch' => QrSignInError.challengeMismatch,
      'recipient-key-digest-mismatch' =>
        QrSignInError.recipientKeyDigestMismatch,
      'unsupported-member-key-suite' => QrSignInError.unsupportedMemberKeySuite,
      _ => QrSignInError.malformedMaterial,
    });
  }
}

Uint8List _exact(String value, int length, QrSignInError error) {
  if (RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value)) {
    try {
      final bytes = Uint8List.fromList(
        base64Url.decode(base64Url.normalize(value)),
      );
      if (bytes.length == length && _b64(bytes) == value) return bytes;
    } on FormatException {
      // Reported below with the caller's typed error.
    }
  }
  throw QrSignInException(error);
}

bool _equal(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  var difference = 0;
  for (var i = 0; i < left.length; i++) {
    difference |= left[i] ^ right[i];
  }
  return difference == 0;
}

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

const _xwingPublicKeyBytes = 1216;
