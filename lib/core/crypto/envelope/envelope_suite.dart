import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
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
    @visibleForTesting Uint8List? nonce,
  });

  Future<Uint8List> open({
    required EnvelopeDescriptor descriptor,
    required core.SecretKeyHandle rootKey,
    required EncodedSuitePayload payload,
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
    @visibleForTesting Uint8List? nonce,
  }) async {
    _validateDescriptor(descriptor);
    _validateRootKey(rootKey);
    if (plaintext.length + minimumPayloadBytes > EncodedSuitePayload.maxBytes ||
        (nonce != null && nonce.length != nonceBytes)) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidPayload);
    }
    try {
      return EncodedSuitePayload.fromBytes(
        nonce == null
            ? core.sealDescriptorEnvelope(
                descriptorJson: descriptor.coreModelJson,
                extensionJson: descriptor.coreExtensionJson,
                root: rootKey,
                plaintext: plaintext,
              )
            : _sealForVectors(rootKey, descriptor, plaintext, nonce),
      );
    } on core.PalladinCryptoException {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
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
    try {
      return core.openDescriptorEnvelope(
        descriptorJson: descriptor.coreModelJson,
        extensionJson: descriptor.coreExtensionJson,
        root: rootKey,
        payload: payload.bytes,
      );
    } on core.PalladinCryptoException {
      throw const EnvelopeException(EnvelopeErrorKind.authenticationFailed);
    }
  }

  /// Fixed-nonce seal reproducing shared vectors; test builds only.
  static Uint8List _sealForVectors(
    core.SecretKeyHandle rootKey,
    EnvelopeDescriptor descriptor,
    Uint8List plaintext,
    Uint8List nonce,
  ) {
    final derived = vectors.deriveSuiteSubkey(
      root: rootKey,
      info: vectors.encodeKdfContext(contextJson: descriptor.coreModelJson),
    );
    final key = vectors.exportKeyBytes(key: derived);
    derived.dispose();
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
