import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import 'envelope_contract.dart';

/// Opaque, bounded suite-owned payload.
final class EncodedSuitePayload {
  EncodedSuitePayload._(this._bytes);

  static const int maxBytes = 1024 * 1024;
  final Uint8List _bytes;
  Uint8List get bytes => Uint8List.fromList(_bytes);

  factory EncodedSuitePayload.fromBytes(List<int> value) {
    if (value.length < XChaChaVaultEnvelopeSuite.minimumPayloadBytes ||
        value.length > maxBytes) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidPayload);
    }
    return EncodedSuitePayload._(Uint8List.fromList(value));
  }

  factory EncodedSuitePayload.fromBase64Url(String value) {
    if (value.isEmpty ||
        value.contains('=') ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value)) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidPayload);
    }
    try {
      final decoded = base64Url.decode(base64Url.normalize(value));
      if (base64UrlEncode(decoded).replaceAll('=', '') != value) {
        throw const EnvelopeException(EnvelopeErrorKind.invalidPayload);
      }
      return EncodedSuitePayload.fromBytes(decoded);
    } on FormatException {
      throw const EnvelopeException(EnvelopeErrorKind.invalidPayload);
    }
  }

  String toBase64Url() => base64UrlEncode(_bytes).replaceAll('=', '');
}

/// Client implementation selected only through a compiled allowlist.
abstract interface class ClientEnvelopeSuite {
  CryptoSuiteId get id;

  Future<EncodedSuitePayload> seal({
    required EnvelopeDescriptor descriptor,
    required core.SecretKeyHandle rootKey,
    required Uint8List plaintext,
    Uint8List? nonce,
  });

  Future<Uint8List> open({
    required EnvelopeDescriptor descriptor,
    required core.SecretKeyHandle rootKey,
    required EncodedSuitePayload payload,
  });

  /// Seals [key] (a DEK or VDK) without its bytes leaving the core.
  Future<EncodedSuitePayload> sealKey({
    required EnvelopeDescriptor descriptor,
    required core.SecretKeyHandle rootKey,
    required core.SecretKeyHandle key,
  });

  /// Opens a payload carrying a key into a handle of [kind], owned by the
  /// caller.
  Future<core.SecretKeyHandle> openKey({
    required EnvelopeDescriptor descriptor,
    required core.SecretKeyHandle rootKey,
    required EncodedSuitePayload payload,
    required String kind,
  });
}

/// XChaCha20-Poly1305-IETF with HKDF-SHA-256 purpose separation.
final class XChaChaVaultEnvelopeSuite implements ClientEnvelopeSuite {
  const XChaChaVaultEnvelopeSuite();

  static const int keyBytes = 32;
  static const int nonceBytes = 24;
  static const int tagBytes = 16;
  static const int minimumPayloadBytes = nonceBytes + tagBytes;

  @override
  CryptoSuiteId get id => CryptoSuiteId.palladinVaultXChaChaV1;

  @override
  Future<EncodedSuitePayload> seal({
    required EnvelopeDescriptor descriptor,
    required core.SecretKeyHandle rootKey,
    required Uint8List plaintext,
    Uint8List? nonce,
  }) async {
    _validateDescriptor(descriptor);
    _validateRootKey(rootKey);
    if (plaintext.length + minimumPayloadBytes > EncodedSuitePayload.maxBytes ||
        (nonce != null && nonce.length != nonceBytes)) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidPayload);
    }
    final derived = deriveSubkey(rootKey: rootKey, descriptor: descriptor);
    try {
      return EncodedSuitePayload.fromBytes(
        nonce == null
            ? core.vaultXchachaSeal(
                plaintext: plaintext,
                key: derived,
                aad: descriptor.encodeAad(),
              )
            : _sealForVectors(derived, descriptor, plaintext, nonce),
      );
    } finally {
      derived.dispose();
    }
  }

  @override
  Future<Uint8List> open({
    required EnvelopeDescriptor descriptor,
    required core.SecretKeyHandle rootKey,
    required EncodedSuitePayload payload,
  }) async {
    _validateDescriptor(descriptor);
    _validateRootKey(rootKey);
    final derived = deriveSubkey(rootKey: rootKey, descriptor: descriptor);
    try {
      return core.vaultXchachaOpen(
        payload: payload.bytes,
        key: derived,
        aad: descriptor.encodeAad(),
      );
    } on core.PalladinCryptoException {
      throw const EnvelopeException(EnvelopeErrorKind.authenticationFailed);
    } finally {
      derived.dispose();
    }
  }

  static Uint8List _sealForVectors(
    core.SecretKeyHandle derived,
    EnvelopeDescriptor descriptor,
    Uint8List plaintext,
    Uint8List nonce,
  ) {
    final key = vectors.exportKeyBytes(key: derived);
    try {
      return vectors.vaultXchachaSealForVectors(
        plaintext: plaintext,
        key: key,
        aad: descriptor.encodeAad(),
        nonce: nonce,
      );
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<EncodedSuitePayload> sealKey({
    required EnvelopeDescriptor descriptor,
    required core.SecretKeyHandle rootKey,
    required core.SecretKeyHandle key,
  }) async {
    _validateDescriptor(descriptor);
    _validateRootKey(rootKey);
    final derived = deriveSubkey(rootKey: rootKey, descriptor: descriptor);
    try {
      return EncodedSuitePayload.fromBytes(
        core.vaultXchachaSealKey(
          wrapped: key,
          key: derived,
          aad: descriptor.encodeAad(),
        ),
      );
    } on core.PalladinCryptoException {
      throw const EnvelopeException(EnvelopeErrorKind.invalidPayload);
    } finally {
      derived.dispose();
    }
  }

  @override
  Future<core.SecretKeyHandle> openKey({
    required EnvelopeDescriptor descriptor,
    required core.SecretKeyHandle rootKey,
    required EncodedSuitePayload payload,
    required String kind,
  }) async {
    _validateDescriptor(descriptor);
    _validateRootKey(rootKey);
    final derived = deriveSubkey(rootKey: rootKey, descriptor: descriptor);
    try {
      return core.vaultXchachaOpenKey(
        payload: payload.bytes,
        key: derived,
        aad: descriptor.encodeAad(),
        kind: kind,
      );
    } on core.PalladinCryptoException {
      throw const EnvelopeException(EnvelopeErrorKind.authenticationFailed);
    } finally {
      derived.dispose();
    }
  }

  void _validateDescriptor(EnvelopeDescriptor descriptor) {
    if (descriptor.cryptoSuiteId != id) {
      throw const EnvelopeException(EnvelopeErrorKind.unsupportedSuite);
    }
  }

  void _validateRootKey(core.SecretKeyHandle rootKey) {
    if (rootKey.isDisposed) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
  }

  /// Derives the purpose/scope subkey from the typed descriptor; the caller
  /// owns and disposes the returned handle.
  core.SecretKeyHandle deriveSubkey({
    required core.SecretKeyHandle rootKey,
    required EnvelopeDescriptor descriptor,
  }) {
    _validateDescriptor(descriptor);
    _validateRootKey(rootKey);
    try {
      return core.deriveSuiteSubkey(
        root: rootKey,
        info: descriptor.encodeKdfInfo(),
      );
    } on core.PalladinCryptoException {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
  }
}

/// Immutable suite allowlist; unknown identifiers never fall back.
final class CryptoSuiteRegistry {
  CryptoSuiteRegistry({List<ClientEnvelopeSuite>? suites})
    : _suites = {
        for (final suite in suites ?? [XChaChaVaultEnvelopeSuite()])
          suite.id: suite,
      };

  final Map<CryptoSuiteId, ClientEnvelopeSuite> _suites;

  ClientEnvelopeSuite resolve(CryptoSuiteId id) {
    final suite = _suites[id];
    if (suite == null) {
      throw const EnvelopeException(EnvelopeErrorKind.unsupportedSuite);
    }
    return suite;
  }

  /// Resolves an untrusted wire identifier without negotiation or fallback.
  ClientEnvelopeSuite resolveWire(String wireValue) {
    for (final entry in _suites.entries) {
      if (entry.key.wireValue == wireValue) return entry.value;
    }
    throw const EnvelopeException(EnvelopeErrorKind.unsupportedSuite);
  }
}
