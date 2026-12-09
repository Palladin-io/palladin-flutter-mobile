import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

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
  const SignatureSuiteService();

  static const _privateKeyBytes = {
    SignatureSuiteIds.ed25519: 32,
    SignatureSuiteIds.ed25519MlDsa65: 64,
  };

  /// Fresh, independent component keys; never derived from or reused with
  /// another key.
  SigningKeyPair generateKeyPair(String signatureSuiteId) {
    final length =
        _privateKeyBytes[signatureSuiteId] ??
        (throw _fail(SignatureSuiteErrorCode.unsupportedSuite));
    final privateKey = core.randomBytes(length: length);
    return SigningKeyPair(
      signatureSuiteId: signatureSuiteId,
      publicKey: derivePublicKey(signatureSuiteId, privateKey),
      privateKey: privateKey,
    );
  }

  Uint8List derivePublicKey(String signatureSuiteId, Uint8List privateKey) =>
      _guard(
        () => core.deriveSigningPublicKey(
          suiteId: signatureSuiteId,
          privateKey: privateKey,
        ),
      );

  /// Suite fingerprint of a publication: the value a trust anchor pins.
  Uint8List fingerprint(SigningKeyPublication publication) => _guard(
    () => core.signingKeyFingerprint(
      publicationJson: jsonEncode(publication.toJson()),
    ),
  );

  /// Signs a transcript that begins with ASCII([context]), the owning
  /// structure's signature domain, and already contains `signatureSuiteId`.
  /// Returns canonical unpadded base64url.
  String sign(
    String signatureSuiteId,
    Uint8List privateKey,
    String context,
    Uint8List message,
  ) => _guard(
    () => core.signWithSuite(
      suiteId: signatureSuiteId,
      privateKey: privateKey,
      contextJson: jsonEncode(context),
      message: message,
    ),
  );

  /// Verifies in the order fixed by signature-suite v1; throws
  /// [SignatureSuiteException] and returns only on success.
  void verify({
    required PinnedSigningKey pinned,
    required SigningKeyPublication publication,
    required SignatureEnvelope envelope,
    required String context,
    required Uint8List message,
  }) => _guard(
    () => core.verifyWithSuite(
      pinnedJson: jsonEncode({
        'signatureSuiteId': pinned.signatureSuiteId,
        'keyKind': pinned.keyKind,
        'keyVersion': pinned.keyVersion,
        'fingerprint': pinned.fingerprint,
      }),
      publicationJson: jsonEncode(publication.toJson()),
      envelopeJson: jsonEncode({
        'signatureSuiteId': envelope.signatureSuiteId,
        'signature': envelope.signature,
      }),
      contextJson: jsonEncode(context),
      message: message,
    ),
  );
}

/// Maps the core's contract codes onto [SignatureSuiteErrorCode].
T _guard<T>(T Function() call) {
  try {
    return call();
  } on core.PalladinCryptoException catch (error) {
    if (error.kind != 'SignatureSuiteError') rethrow;
    for (final code in SignatureSuiteErrorCode.values) {
      if (code.wireValue == error.message) throw SignatureSuiteException(code);
    }
    rethrow;
  }
}

SignatureSuiteException _fail(SignatureSuiteErrorCode code) =>
    SignatureSuiteException(code);

/// `palladin-ed25519-mldsa65-v1`: RFC 10073 Composite ML-DSA
/// id-MLDSA65-Ed25519-SHA512 with the Palladin signature domain as the
/// composite application context, from the Rust core. Exposed for vectors.
@visibleForTesting
final class Ed25519MlDsa65V1 {
  const Ed25519MlDsa65V1();

  /// M' = prefix || label || u8(len(context)) || context || SHA-512(message).
  static Uint8List messageRepresentative(Uint8List message, Uint8List context) {
    if (context.length > 255) throw ArgumentError('Composite context length');
    return core.compositeMessageRepresentative(
      message: message,
      context: context,
    );
  }

  Uint8List publicKeyFromPrivateKey(Uint8List privateKey) =>
      _guard(() => core.compositePublicKey(privateKey: privateKey));

  Uint8List sign(Uint8List privateKey, Uint8List context, Uint8List message) =>
      _guard(
        () => core.compositeSign(
          privateKey: privateKey,
          message: message,
          context: context,
        ),
      );

  /// Deterministic ML-DSA with explicit `rnd`; only for published vectors.
  Uint8List signWithRandomness(
    Uint8List privateKey,
    Uint8List context,
    Uint8List message,
    Uint8List mlDsaRandomness,
  ) => _guard(
    () => vectors.compositeSignForVectors(
      privateKey: privateKey,
      message: message,
      context: context,
      mldsaRandomness: mlDsaRandomness,
    ),
  );

  /// Accepts only when both the ML-DSA-65 and the Ed25519 component verify.
  bool verify(
    Uint8List publicKey,
    Uint8List context,
    Uint8List message,
    Uint8List signature,
  ) => core.compositeVerify(
    publicKey: publicKey,
    message: message,
    context: context,
    signature: signature,
  );
}
