import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

/// X-Wing KEM, draft-connolly-cfrg-xwing-kem-10 (ML-KEM-768 + X25519), from
/// the Rust core.
///
/// The decapsulation key is the 32-byte seed; the core expands it on every
/// use, so the expanded key is never held by Dart.
final class XWing {
  const XWing();

  static const seedBytes = 32;
  static const publicKeyBytes = 1216;
  static const ciphertextBytes = 1120;
  static const sharedSecretBytes = 32;
  static const encapsulationRandomnessBytes = 64;

  Uint8List generateSeed() => core.randomBytes(length: seedBytes);

  Uint8List publicKeyFromSeed(Uint8List seed) {
    if (seed.length != seedBytes) throw ArgumentError('X-Wing seed length');
    return vectors.xwingSeedKeypair(seed: seed).publicKey;
  }

  /// Encapsulates with the core's CSPRNG; returns `(sharedSecret, ciphertext)`.
  (Uint8List, Uint8List) encapsulate(Uint8List publicKey) {
    _checkPublicKey(publicKey);
    final result = _guard(() => vectors.xwingEncapsulate(publicKey: publicKey));
    return (result.sharedSecret, result.ciphertext);
  }

  /// Deterministic encapsulation, used directly only by known-answer tests.
  (Uint8List, Uint8List) encapsulateDerandomized(
    Uint8List publicKey,
    Uint8List randomness,
  ) {
    _checkPublicKey(publicKey);
    if (randomness.length != encapsulationRandomnessBytes) {
      throw ArgumentError('X-Wing encapsulation input length');
    }
    final result = _guard(
      () => vectors.xwingEncapsulateForVectors(
        publicKey: publicKey,
        randomness: randomness,
      ),
    );
    return (result.sharedSecret, result.ciphertext);
  }

  Uint8List decapsulate(Uint8List ciphertext, Uint8List seed) {
    if (ciphertext.length != ciphertextBytes || seed.length != seedBytes) {
      throw ArgumentError('X-Wing decapsulation input length');
    }
    return _guard(
      () => vectors.xwingDecapsulate(ciphertext: ciphertext, seed: seed),
    );
  }

  static void _checkPublicKey(Uint8List publicKey) {
    if (publicKey.length != publicKeyBytes) {
      throw ArgumentError('X-Wing encapsulation input length');
    }
  }

  static T _guard<T>(T Function() call) {
    try {
      return call();
    } on core.PalladinCryptoException {
      // The core rejects a malformed encapsulation key or a low-order X25519
      // point; callers map ArgumentError to their own failure kind.
      throw ArgumentError('X-Wing key material');
    }
  }
}
