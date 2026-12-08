// Frozen copy for the signature-suite differential reference.
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

/// Pure ML-DSA-65 (FIPS 204) from the Rust core's vendored mldsa-native.
///
/// The private key is the 32-byte KeyGen seed; the core expands it per call
/// and wipes it, so Dart never holds the expanded key.
final class MlDsa65 {
  const MlDsa65();

  static const seedBytes = 32;
  static const publicKeyBytes = 1952;
  static const signatureBytes = 3309;
  static const randomnessBytes = 32;
  static const maxContextBytes = 255;

  Uint8List publicKeyFromSeed(Uint8List seed) {
    _checkLength(seed, seedBytes, 'ML-DSA-65 seed');
    return _guard(() => core.mldsa65PublicKey(seed: seed), 'key generation');
  }

  /// Hedged signing (FIPS 204 Algorithm 2) with fresh core CSPRNG bytes; the
  /// production path.
  Uint8List sign(Uint8List seed, Uint8List message, Uint8List context) {
    _checkLength(seed, seedBytes, 'ML-DSA-65 seed');
    _checkContext(context);
    return _guard(
      () => core.mldsa65Sign(seed: seed, message: message, context: context),
      'signing',
    );
  }

  /// Signs with explicit `rnd`; 32 zero bytes is the deterministic variant
  /// that reproduces published vectors. Production callers use [sign].
  Uint8List signWithRandomness(
    Uint8List seed,
    Uint8List message,
    Uint8List context,
    Uint8List randomness,
  ) {
    _checkLength(seed, seedBytes, 'ML-DSA-65 seed');
    _checkLength(randomness, randomnessBytes, 'ML-DSA-65 randomness');
    _checkContext(context);
    return _guard(
      () => core.mldsa65Sign(
        seed: seed,
        message: message,
        context: context,
        randomness: randomness,
      ),
      'signing',
    );
  }

  /// Returns `false` for any length mismatch or invalid signature.
  bool verify(
    Uint8List publicKey,
    Uint8List message,
    Uint8List context,
    Uint8List signature,
  ) {
    if (publicKey.length != publicKeyBytes ||
        signature.length != signatureBytes ||
        context.length > maxContextBytes) {
      return false;
    }
    return core.mldsa65Verify(
      publicKey: publicKey,
      message: message,
      context: context,
      signature: signature,
    );
  }

  static void _checkLength(Uint8List value, int length, String name) {
    if (value.length != length) throw ArgumentError('$name length');
  }

  static void _checkContext(Uint8List context) {
    if (context.length > maxContextBytes) {
      throw ArgumentError('ML-DSA-65 context length');
    }
  }

  static T _guard<T>(T Function() call, String operation) {
    try {
      return call();
    } on core.PalladinCryptoException {
      throw StateError('ML-DSA-65 $operation failed');
    }
  }
}
