import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:sodium/sodium_sumo.dart';

import 'ml_dsa65.dart';

/// Build-time copy of palladin-protocol `contracts/signature-suite/v1`.
/// There is no runtime registration or negotiation: a suite is usable only
/// when it is listed here and implemented below.
abstract final class SignatureSuiteIds {
  static const ed25519 = 'palladin-ed25519-v1';
  static const ed25519MlDsa65 = 'palladin-ed25519-mldsa65-v1';

  static const registered = {ed25519, ed25519MlDsa65};
}

/// Signing key kinds from the registry `signingKeyKinds`.
abstract final class SigningKeyKinds {
  static const agentSigning = 2;
  static const vaultSigning = 3;
  static const organizationApproverSigning = 7;

  static const all = {agentSigning, vaultSigning, organizationApproverSigning};
}

const signatureSuiteProtocolVersion = 2;

enum SignatureSuiteErrorCode {
  unsupportedSuite('unsupported-suite'),
  suiteNotWritable('suite-not-writable'),
  malformedPublication('malformed-publication'),
  signerMismatch('signer-mismatch'),
  suiteMismatch('suite-mismatch'),
  invalidContext('invalid-context'),
  malformedSignature('malformed-signature'),
  verificationFailed('verification-failed');

  const SignatureSuiteErrorCode(this.wireValue);
  final String wireValue;
}

/// Carries only a registry error code; never key material or signed content.
final class SignatureSuiteException implements Exception {
  const SignatureSuiteException(this.code);
  final SignatureSuiteErrorCode code;

  @override
  String toString() => 'SignatureSuiteException(${code.wireValue})';
}

/// A signing public key as published by its owner.
final class SigningKeyPublication {
  const SigningKeyPublication({
    required this.signatureSuiteId,
    required this.keyKind,
    required this.keyVersion,
    required this.publicKey,
  });

  /// Decodes the publication object; unknown or missing fields are
  /// `malformed-publication` as the contract requires.
  factory SigningKeyPublication.fromJson(Map<String, Object?> json) {
    const fields = {'signatureSuiteId', 'keyKind', 'keyVersion', 'publicKey'};
    if (json.length != fields.length || !json.keys.every(fields.contains)) {
      throw _fail(SignatureSuiteErrorCode.malformedPublication);
    }
    final suite = json['signatureSuiteId'];
    final keyKind = json['keyKind'];
    final keyVersion = json['keyVersion'];
    final publicKey = json['publicKey'];
    if (suite is! String) throw _fail(SignatureSuiteErrorCode.unsupportedSuite);
    if (keyKind is! int || keyVersion is! int || publicKey is! String) {
      throw _fail(SignatureSuiteErrorCode.malformedPublication);
    }
    return SigningKeyPublication(
      signatureSuiteId: suite,
      keyKind: keyKind,
      keyVersion: keyVersion,
      publicKey: publicKey,
    );
  }

  /// Reads an optional publication from a trusted API response. Absent or
  /// unreadable is null, which every verifier treats as a refusal, never
  /// as a default Ed25519 key.
  static SigningKeyPublication? tryFromJson(Object? value) {
    if (value is! Map) return null;
    try {
      return SigningKeyPublication.fromJson(Map<String, Object?>.from(value));
    } on SignatureSuiteException {
      return null;
    }
  }

  final String signatureSuiteId;
  final int keyKind;
  final int keyVersion;

  /// Canonical unpadded base64url of the exact suite public key.
  final String publicKey;

  Map<String, Object> toJson() => {
    'signatureSuiteId': signatureSuiteId,
    'keyKind': keyKind,
    'keyVersion': keyVersion,
    'publicKey': publicKey,
  };
}

/// Trust anchor the verifier already holds independently of the signed
/// object: pinned Vault or approver trust, a local Agent profile anchor or a
/// continuity-signed predecessor.
final class PinnedSigningKey {
  const PinnedSigningKey({
    required this.signatureSuiteId,
    required this.keyKind,
    required this.keyVersion,
    required this.fingerprint,
  });

  final String signatureSuiteId;
  final int keyKind;
  final int keyVersion;

  /// Canonical unpadded base64url of the 32-byte suite fingerprint.
  final String fingerprint;
}

final class SignatureEnvelope {
  const SignatureEnvelope({
    required this.signatureSuiteId,
    required this.signature,
  });

  /// The suite claimed by the signed object; never selects the algorithm.
  final String signatureSuiteId;

  /// Canonical unpadded base64url of the exact suite signature.
  final String signature;
}

final class SigningKeyPair {
  const SigningKeyPair({
    required this.signatureSuiteId,
    required this.publicKey,
    required this.privateKey,
  });

  final String signatureSuiteId;
  final Uint8List publicKey;

  /// Seed form (suite private key bytes). Memory only; the owner wipes it.
  final Uint8List privateKey;
}

/// Signs and verifies with the suites of signature-suite v1. The verifying
/// suite always comes from the publication matched against the
/// independently pinned anchor, never from the envelope.
final class SignatureSuiteService {
  SignatureSuiteService(SodiumSumo sodium)
    : _sodium = sodium,
      _suites = {
        SignatureSuiteIds.ed25519: _Ed25519V1(sodium),
        SignatureSuiteIds.ed25519MlDsa65: Ed25519MlDsa65V1(sodium),
      };

  final SodiumSumo _sodium;
  final Map<String, _SignatureSuite> _suites;

  /// Fresh, independent component keys; never derived from or reused with
  /// another key.
  SigningKeyPair generateKeyPair(String signatureSuiteId) {
    final suite = _suiteFor(signatureSuiteId);
    final privateKey = _sodium.randombytes.buf(suite.privateKeyBytes);
    return SigningKeyPair(
      signatureSuiteId: signatureSuiteId,
      publicKey: suite.publicKeyFromPrivateKey(privateKey),
      privateKey: privateKey,
    );
  }

  Uint8List derivePublicKey(String signatureSuiteId, Uint8List privateKey) {
    final suite = _suiteFor(signatureSuiteId);
    if (privateKey.length != suite.privateKeyBytes) {
      throw _fail(SignatureSuiteErrorCode.malformedPublication);
    }
    return suite.publicKeyFromPrivateKey(privateKey);
  }

  /// Suite fingerprint of a publication: the value a trust anchor pins.
  Uint8List fingerprint(SigningKeyPublication publication) {
    final (suite, publicKey) = _parsePublication(publication);
    return suite.fingerprint(publicKey, publication.keyKind);
  }

  /// Signs a transcript that begins with ASCII([context]), the owning
  /// structure's signature domain, and already contains `signatureSuiteId`.
  /// Returns canonical unpadded base64url.
  String sign(
    String signatureSuiteId,
    Uint8List privateKey,
    String context,
    Uint8List message,
  ) {
    final suite = _suiteFor(signatureSuiteId);
    if (privateKey.length != suite.privateKeyBytes) {
      throw _fail(SignatureSuiteErrorCode.malformedPublication);
    }
    final contextValue = _contextBytes(context, message);
    return _encode(suite.sign(privateKey, contextValue, message));
  }

  /// Verifies in the order fixed by signature-suite v1; throws
  /// [SignatureSuiteException] and returns only on success.
  void verify({
    required PinnedSigningKey pinned,
    required SigningKeyPublication publication,
    required SignatureEnvelope envelope,
    required String context,
    required Uint8List message,
  }) {
    _suiteFor(envelope.signatureSuiteId);
    _suiteFor(pinned.signatureSuiteId);
    final (suite, publicKey) = _parsePublication(publication);
    final pinnedFingerprint = _tryDecode(pinned.fingerprint);
    if (pinned.signatureSuiteId != publication.signatureSuiteId ||
        pinned.keyKind != publication.keyKind ||
        pinned.keyVersion != publication.keyVersion ||
        pinnedFingerprint == null ||
        !_equal(
          pinnedFingerprint,
          suite.fingerprint(publicKey, publication.keyKind),
        )) {
      throw _fail(SignatureSuiteErrorCode.signerMismatch);
    }
    if (envelope.signatureSuiteId != publication.signatureSuiteId) {
      throw _fail(SignatureSuiteErrorCode.suiteMismatch);
    }
    final contextValue = _contextBytes(context, message);
    final signature = _tryDecode(envelope.signature);
    if (signature == null || signature.length != suite.signatureBytes) {
      throw _fail(SignatureSuiteErrorCode.malformedSignature);
    }
    if (!suite.verify(publicKey, contextValue, message, signature)) {
      throw _fail(SignatureSuiteErrorCode.verificationFailed);
    }
  }

  // Both registered suites are `active` (sign and verify); `suite-not-writable`
  // applies once a suite becomes read-only.
  _SignatureSuite _suiteFor(String id) =>
      _suites[id] ?? (throw _fail(SignatureSuiteErrorCode.unsupportedSuite));

  (_SignatureSuite, Uint8List) _parsePublication(
    SigningKeyPublication publication,
  ) {
    final suite = _suiteFor(publication.signatureSuiteId);
    final publicKey = _tryDecode(publication.publicKey);
    if (!SigningKeyKinds.all.contains(publication.keyKind) ||
        publication.keyVersion < 1 ||
        publication.keyVersion > 0xffffffff ||
        publicKey == null ||
        publicKey.length != suite.publicKeyBytes) {
      throw _fail(SignatureSuiteErrorCode.malformedPublication);
    }
    return (suite, publicKey);
  }

  static final _contextPattern = RegExp(r'^[\x21-\x7e]{1,255}$');

  static Uint8List _contextBytes(String context, Uint8List message) {
    if (!_contextPattern.hasMatch(context)) {
      throw _fail(SignatureSuiteErrorCode.invalidContext);
    }
    final bytes = ascii.encode(context);
    if (message.length < bytes.length) {
      throw _fail(SignatureSuiteErrorCode.invalidContext);
    }
    for (var index = 0; index < bytes.length; index++) {
      if (message[index] != bytes[index]) {
        throw _fail(SignatureSuiteErrorCode.invalidContext);
      }
    }
    return bytes;
  }

  static final _base64UrlPattern = RegExp(r'^[A-Za-z0-9_-]*$');

  /// Strict canonical unpadded base64url, or null.
  static Uint8List? _tryDecode(String value) {
    if (!_base64UrlPattern.hasMatch(value)) return null;
    try {
      final bytes = base64Url.decode(base64Url.normalize(value));
      return _encode(bytes) == value ? bytes : null;
    } on FormatException {
      return null;
    }
  }

  static String _encode(Uint8List value) =>
      base64Url.encode(value).replaceAll('=', '');

  static bool _equal(Uint8List left, Uint8List right) {
    if (left.length != right.length) return false;
    var difference = 0;
    for (var index = 0; index < left.length; index++) {
      difference |= left[index] ^ right[index];
    }
    return difference == 0;
  }
}

SignatureSuiteException _fail(SignatureSuiteErrorCode code) =>
    SignatureSuiteException(code);

sealed class _SignatureSuite {
  int get publicKeyBytes;
  int get privateKeyBytes;
  int get signatureBytes;
  Uint8List fingerprint(Uint8List publicKey, int keyKind);
  Uint8List publicKeyFromPrivateKey(Uint8List privateKey);
  Uint8List sign(Uint8List privateKey, Uint8List context, Uint8List message);
  bool verify(
    Uint8List publicKey,
    Uint8List context,
    Uint8List message,
    Uint8List signature,
  );
}

Uint8List _sha256(List<List<int>> parts) {
  final builder = BytesBuilder(copy: false);
  for (final part in parts) {
    builder.add(part);
  }
  return Uint8List.fromList(sha256.convert(builder.takeBytes()).bytes);
}

Uint8List _u16(int value) =>
    Uint8List(2)..buffer.asByteData().setUint16(0, value);

/// RFC 8032 Ed25519 over libsodium; the private key is the 32-byte seed.
final class _Ed25519 {
  _Ed25519(this._sodium);

  static const seedBytes = 32;
  static const publicKeyBytes = 32;
  static const signatureBytes = 64;

  final SodiumSumo _sodium;

  Uint8List publicKey(Uint8List seed) {
    final pair = _keyPair(seed);
    pair.secretKey.dispose();
    return pair.publicKey;
  }

  Uint8List sign(Uint8List seed, Uint8List message) {
    final pair = _keyPair(seed);
    try {
      return _sodium.crypto.sign.detached(
        message: message,
        secretKey: pair.secretKey,
      );
    } finally {
      pair.secretKey.dispose();
    }
  }

  bool verify(Uint8List publicKey, Uint8List message, Uint8List signature) {
    if (publicKey.length != publicKeyBytes ||
        signature.length != signatureBytes) {
      return false;
    }
    return _sodium.crypto.sign.verifyDetached(
      message: message,
      signature: signature,
      publicKey: publicKey,
    );
  }

  KeyPair _keyPair(Uint8List seed) {
    final secureSeed = SecureKey.fromList(_sodium, seed);
    try {
      return _sodium.crypto.sign.seedKeyPair(secureSeed);
    } finally {
      secureSeed.dispose();
    }
  }
}

/// `palladin-ed25519-v1`: classic Ed25519 over the transcript with the
/// frozen vault-v2 fingerprint (no suite id).
final class _Ed25519V1 extends _SignatureSuite {
  _Ed25519V1(SodiumSumo sodium) : _ed25519 = _Ed25519(sodium);

  final _Ed25519 _ed25519;

  @override
  int get publicKeyBytes => _Ed25519.publicKeyBytes;
  @override
  int get privateKeyBytes => _Ed25519.seedBytes;
  @override
  int get signatureBytes => _Ed25519.signatureBytes;

  @override
  Uint8List fingerprint(Uint8List publicKey, int keyKind) => _sha256([
    ascii.encode('PLDNV2FP'),
    _u16(signatureSuiteProtocolVersion),
    _u16(keyKind),
    publicKey,
  ]);

  @override
  Uint8List publicKeyFromPrivateKey(Uint8List privateKey) =>
      _ed25519.publicKey(privateKey);

  @override
  Uint8List sign(Uint8List privateKey, Uint8List context, Uint8List message) =>
      _ed25519.sign(privateKey, message);

  @override
  bool verify(
    Uint8List publicKey,
    Uint8List context,
    Uint8List message,
    Uint8List signature,
  ) => _ed25519.verify(publicKey, message, signature);
}

/// `palladin-ed25519-mldsa65-v1`: RFC 10073 Composite ML-DSA
/// id-MLDSA65-Ed25519-SHA512 with the Palladin signature domain as the
/// composite application context.
final class Ed25519MlDsa65V1 extends _SignatureSuite {
  Ed25519MlDsa65V1(SodiumSumo sodium)
    : _mlDsa = MlDsa65(sodium),
      _ed25519 = _Ed25519(sodium);

  static final _suiteId = ascii.encode(SignatureSuiteIds.ed25519MlDsa65);
  static final _prefix = ascii.encode('CompositeAlgorithmSignatures2025');
  static final _label = ascii.encode('COMPSIG-MLDSA65-Ed25519-SHA512');

  final MlDsa65 _mlDsa;
  final _Ed25519 _ed25519;

  @override
  int get publicKeyBytes => MlDsa65.publicKeyBytes + _Ed25519.publicKeyBytes;
  @override
  int get privateKeyBytes => MlDsa65.seedBytes + _Ed25519.seedBytes;
  @override
  int get signatureBytes => MlDsa65.signatureBytes + _Ed25519.signatureBytes;

  @override
  Uint8List fingerprint(Uint8List publicKey, int keyKind) => _sha256([
    ascii.encode('PLDNV2FP'),
    _u16(signatureSuiteProtocolVersion),
    _u16(keyKind),
    _u16(_suiteId.length),
    _suiteId,
    publicKey,
  ]);

  /// M' = prefix || label || u8(len(context)) || context || SHA-512(message).
  @visibleForTesting
  static Uint8List messageRepresentative(Uint8List message, Uint8List context) {
    if (context.length > 255) throw ArgumentError('Composite context length');
    return (BytesBuilder(copy: false)
          ..add(_prefix)
          ..add(_label)
          ..addByte(context.length)
          ..add(context)
          ..add(sha512.convert(message).bytes))
        .takeBytes();
  }

  @override
  Uint8List publicKeyFromPrivateKey(Uint8List privateKey) =>
      (BytesBuilder(copy: false)
            ..add(_mlDsa.publicKeyFromSeed(_mlDsaSeed(privateKey)))
            ..add(_ed25519.publicKey(_ed25519Seed(privateKey))))
          .takeBytes();

  @override
  Uint8List sign(Uint8List privateKey, Uint8List context, Uint8List message) {
    final representative = messageRepresentative(message, context);
    return _join(
      _mlDsa.sign(_mlDsaSeed(privateKey), representative, _label),
      _ed25519.sign(_ed25519Seed(privateKey), representative),
    );
  }

  /// Deterministic ML-DSA with explicit `rnd`; only for published vectors.
  @visibleForTesting
  Uint8List signWithRandomness(
    Uint8List privateKey,
    Uint8List context,
    Uint8List message,
    Uint8List mlDsaRandomness,
  ) {
    final representative = messageRepresentative(message, context);
    return _join(
      _mlDsa.signWithRandomness(
        _mlDsaSeed(privateKey),
        representative,
        _label,
        mlDsaRandomness,
      ),
      _ed25519.sign(_ed25519Seed(privateKey), representative),
    );
  }

  /// Accepts only when both the ML-DSA-65 and the Ed25519 component verify.
  @override
  bool verify(
    Uint8List publicKey,
    Uint8List context,
    Uint8List message,
    Uint8List signature,
  ) {
    if (publicKey.length != publicKeyBytes ||
        signature.length != signatureBytes ||
        context.length > 255) {
      return false;
    }
    final representative = messageRepresentative(message, context);
    final mlDsaValid = _mlDsa.verify(
      Uint8List.sublistView(publicKey, 0, MlDsa65.publicKeyBytes),
      representative,
      _label,
      Uint8List.sublistView(signature, 0, MlDsa65.signatureBytes),
    );
    final ed25519Valid = _ed25519.verify(
      Uint8List.sublistView(publicKey, MlDsa65.publicKeyBytes),
      representative,
      Uint8List.sublistView(signature, MlDsa65.signatureBytes),
    );
    return mlDsaValid && ed25519Valid;
  }

  static Uint8List _mlDsaSeed(Uint8List privateKey) =>
      Uint8List.sublistView(privateKey, 0, MlDsa65.seedBytes);

  static Uint8List _ed25519Seed(Uint8List privateKey) =>
      Uint8List.sublistView(privateKey, MlDsa65.seedBytes);

  static Uint8List _join(Uint8List mlDsa, Uint8List ed25519) =>
      (BytesBuilder(copy: false)
            ..add(mlDsa)
            ..add(ed25519))
          .takeBytes();
}
