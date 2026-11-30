import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sodium/sodium_sumo.dart';

import '../kem/xwing.dart';
import '../key_wrapper/key_wrapper.dart';
import '../sodium_provider.dart';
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
  QrSignInQr._(this.signInId, this._signInId, this._challenge, this._digest);

  static const prefix = 'palladin-qr-sign-in:v1:';
  static const _maximumLength = 160;

  /// Canonical unpadded base64url of the 16-byte id, as used in API paths.
  final String signInId;
  final Uint8List _signInId;
  final Uint8List _challenge;
  final Uint8List _digest;

  /// Whether [raw] claims to be a QR sign-in code; [parse] still decides.
  static bool hasPrefix(String raw) => raw.startsWith(prefix);

  static QrSignInQr parse(String raw) {
    if (raw.length > _maximumLength || !hasPrefix(raw)) {
      throw const QrSignInException(QrSignInError.malformedQr);
    }
    final parts = raw.substring(prefix.length).split('.');
    if (parts.length != 3) {
      throw const QrSignInException(QrSignInError.malformedQr);
    }
    return QrSignInQr._(
      parts[0],
      _exact(parts[0], 16, QrSignInError.malformedQr),
      _exact(parts[1], 32, QrSignInError.malformedQr),
      _exact(parts[2], 32, QrSignInError.malformedQr),
    );
  }
}

/// SAS offer built from the phone's own account and the scanned QR values.
final class QrSignInOffer {
  QrSignInOffer._(this._accountId, this._scanned, this.recipientPublicKey);

  /// Accepts the backend session only when its challenge and recipient key
  /// match the independently scanned QR code, so a substituted key or
  /// challenge never receives sign-in material.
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
      XWing.publicKeyBytes,
      QrSignInError.recipientKeyDigestMismatch,
    );
    if (!_equal(sha256.convert(publicKey).bytes, scanned._digest)) {
      throw const QrSignInException(QrSignInError.recipientKeyDigestMismatch);
    }
    return QrSignInOffer._(_uuidBytes(accountId), scanned, publicKey);
  }

  final Uint8List _accountId;
  final QrSignInQr _scanned;
  final Uint8List recipientPublicKey;

  String get signInId => _scanned.signInId;

  Uint8List get offerBytes => Uint8List.fromList([
    ...ascii.encode('PLDNQS1O'),
    ..._u16(1),
    ..._accountId,
    ..._scanned._signInId,
    ..._scanned._challenge,
    ..._scanned._digest,
  ]);

  String get sas => shortAuthenticationString(offerBytes);

  Uint8List transcriptHash(Uint8List kemCiphertext) => Uint8List.fromList(
    sha256.convert([
      ...ascii.encode('PLDNQS1T'),
      ..._u16(1),
      ..._u16(_envelopeSuite.length),
      ..._envelopeSuite,
      ..._accountId,
      ..._scanned._signInId,
      ..._scanned._challenge,
      ..._scanned._digest,
      ...sha256.convert(kemCiphertext).bytes,
    ]).bytes,
  );
}

/// Marker that the user compared the SAS and passed device-owner
/// verification for this approval.
final class ConfirmedQrSignInOffer {
  const ConfirmedQrSignInOffer(this.offer);
  final QrSignInOffer offer;
}

/// Material handed to the browser. The caller owns and wipes the buffers.
final class QrSignInMaterial {
  const QrSignInMaterial({
    required this.memberPrivateKey,
    required this.memberKeyVersion,
    required this.memberKeySuiteId,
    required this.accountSecret,
  });

  /// 32-byte X-Wing seed of the account's current member key.
  final Uint8List memberPrivateKey;
  final int memberKeyVersion;
  final String memberKeySuiteId;

  /// 32-byte Account Secret (Secret Key).
  final Uint8List accountSecret;

  void wipe() {
    memberPrivateKey.fillRange(0, memberPrivateKey.length, 0);
    accountSecret.fillRange(0, accountSecret.length, 0);
  }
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
/// key (`qr-sign-in/v1`).
class QrSignInCrypto {
  QrSignInCrypto({Future<SodiumSumo> Function()? sodiumLoader})
    : _sodiumLoader = sodiumLoader ?? SodiumProvider.instance;

  final Future<SodiumSumo> Function() _sodiumLoader;
  static const allowedMemberKeySuites = {'palladin-xwing-v1'};
  static const _kekInfo = 'palladin:qr-sign-in:v1:sign-in-material';

  Future<QrSignInEnvelope> seal({
    required ConfirmedQrSignInOffer confirmed,
    required QrSignInMaterial material,
    Uint8List? encapsulationRandomness,
  }) async {
    final offer = confirmed.offer;
    final plaintext = encodeMaterial(material);
    Uint8List? sharedSecret;
    Uint8List? kek;
    SecureKey? key;
    try {
      final sodium = await _sodiumLoader();
      final xwing = XWing(sodium);
      final (secret, kemCiphertext) = encapsulationRandomness == null
          ? xwing.encapsulate(offer.recipientPublicKey)
          : xwing.encapsulateDerandomized(
              offer.recipientPublicKey,
              encapsulationRandomness,
            );
      sharedSecret = secret;
      final transcript = offer.transcriptHash(kemCiphertext);
      kek = hkdfSha256(
        ikm: secret,
        salt: transcript,
        info: Uint8List.fromList(ascii.encode(_kekInfo)),
      );
      key = SecureKey.fromList(sodium, kek);
      final ciphertext = sodium.crypto.aeadXChaCha20Poly1305IETF.encrypt(
        message: plaintext,
        nonce: Uint8List(24),
        key: key,
        additionalData: Uint8List.fromList([
          ...ascii.encode('PLDNQS1A'),
          ...transcript,
        ]),
      );
      return QrSignInEnvelope(
        kemCiphertext: _b64(kemCiphertext),
        ciphertext: _b64(ciphertext),
      );
    } finally {
      key?.dispose();
      plaintext.fillRange(0, plaintext.length, 0);
      sharedSecret?.fillRange(0, sharedSecret.length, 0);
      kek?.fillRange(0, kek.length, 0);
    }
  }

  /// `memberPrivateKey || u32be(version) || u8(len) || suiteId ||
  /// accountSecret`; the caller wipes the result.
  static Uint8List encodeMaterial(QrSignInMaterial material) {
    final suite = material.memberKeySuiteId;
    if (material.memberPrivateKey.length != XWing.seedBytes ||
        material.accountSecret.length != 32 ||
        material.memberKeyVersion < 1 ||
        material.memberKeyVersion > 0xffffffff ||
        suite.isEmpty ||
        suite.length > 64 ||
        !RegExp(r'^[\x21-\x7e]+$').hasMatch(suite)) {
      throw const QrSignInException(QrSignInError.malformedMaterial);
    }
    if (!allowedMemberKeySuites.contains(suite)) {
      throw const QrSignInException(QrSignInError.unsupportedMemberKeySuite);
    }
    final suiteBytes = ascii.encode(suite);
    const suiteOffset = XWing.seedBytes + 5;
    final secretOffset = suiteOffset + suiteBytes.length;
    // Written in place so no unwiped intermediate list holds key bytes.
    final plaintext = Uint8List(secretOffset + 32)
      ..setRange(0, XWing.seedBytes, material.memberPrivateKey)
      ..[XWing.seedBytes + 4] = suiteBytes.length
      ..setRange(suiteOffset, secretOffset, suiteBytes)
      ..setRange(secretOffset, secretOffset + 32, material.accountSecret);
    ByteData.sublistView(plaintext)
        .setUint32(XWing.seedBytes, material.memberKeyVersion);
    return plaintext;
  }
}

final _envelopeSuite = ascii.encode('palladin-qr-sign-in-xwing-v1');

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

Uint8List _uuidBytes(String value) {
  final hex = value.replaceAll('-', '');
  if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(hex)) {
    throw const QrSignInException(QrSignInError.malformedMaterial);
  }
  return Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

Uint8List _u16(int value) =>
    (ByteData(2)..setUint16(0, value)).buffer.asUint8List();

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
