// Frozen pre-Rust implementation (vendored mldsa-native via hook/build.dart),
// kept only as the differential reference until the hook is removed.
@DefaultAsset('package:mobile_palladin/core/crypto/signature/ml_dsa65.dart')
library;

import 'dart:ffi';

import 'package:flutter/foundation.dart';
import 'package:sodium/sodium.ffi.dart';
import 'package:sodium/sodium_sumo.dart';

/// Pure ML-DSA-65 (FIPS 204) from the vendored mldsa-native
/// (`third_party/mldsa-native`), compiled by `hook/build.dart`.
///
/// The private key is the 32-byte KeyGen seed; the native library expands it
/// per call on its own stack and wipes it, so Dart never holds the expanded
/// key. Seed and signing randomness travel in libsodium guarded memory.
final class SodiumMlDsa65 {
  SodiumMlDsa65(this._sodium);

  static const seedBytes = 32;
  static const publicKeyBytes = 1952;
  static const signatureBytes = 3309;
  static const randomnessBytes = 32;
  static const maxContextBytes = 255;

  final SodiumSumo _sodium;

  Uint8List publicKeyFromSeed(Uint8List seed) {
    _checkLength(seed, seedBytes, 'ML-DSA-65 seed');
    const ffi = LibSodiumFFI();
    final secret = _secure(ffi, seed);
    final publicKey = SodiumPointer<UnsignedChar>.alloc(
      ffi,
      count: publicKeyBytes,
    );
    try {
      _check(
        _publicKey(publicKey.ptr.cast(), secret.ptr.cast()),
        'ML-DSA-65 key generation',
      );
      return Uint8List.fromList(publicKey.asListView<Uint8List>());
    } finally {
      secret.dispose();
      publicKey.dispose();
    }
  }

  /// Hedged signing (FIPS 204 Algorithm 2) with 32 fresh libsodium CSPRNG
  /// bytes; the production path.
  Uint8List sign(Uint8List seed, Uint8List message, Uint8List context) {
    final randomness = _sodium.randombytes.buf(randomnessBytes);
    try {
      return signWithRandomness(seed, message, context, randomness);
    } finally {
      randomness.fillRange(0, randomness.length, 0);
    }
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
    const ffi = LibSodiumFFI();
    final secret = _secure(ffi, seed);
    final rnd = _secure(ffi, randomness);
    final messagePointer = _input(ffi, message);
    final contextPointer = _input(ffi, context);
    final signature = SodiumPointer<UnsignedChar>.alloc(
      ffi,
      count: signatureBytes,
    );
    try {
      _check(
        _sign(
          signature.ptr.cast(),
          messagePointer.ptr.cast(),
          message.length,
          contextPointer.ptr.cast(),
          context.length,
          rnd.ptr.cast(),
          secret.ptr.cast(),
        ),
        'ML-DSA-65 signing',
      );
      return Uint8List.fromList(signature.asListView<Uint8List>());
    } finally {
      secret.dispose();
      rnd.dispose();
      messagePointer.dispose();
      contextPointer.dispose();
      signature.dispose();
    }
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
    const ffi = LibSodiumFFI();
    final key = _input(ffi, publicKey);
    final messagePointer = _input(ffi, message);
    final contextPointer = _input(ffi, context);
    final signaturePointer = _input(ffi, signature);
    try {
      return _verify(
            signaturePointer.ptr.cast(),
            messagePointer.ptr.cast(),
            message.length,
            contextPointer.ptr.cast(),
            context.length,
            key.ptr.cast(),
          ) ==
          0;
    } finally {
      key.dispose();
      messagePointer.dispose();
      contextPointer.dispose();
      signaturePointer.dispose();
    }
  }

  // A zero-length input still gets a one-byte allocation: native code reads
  // `length` bytes, never past it.
  static SodiumPointer<UnsignedChar> _input(LibSodiumFFI ffi, Uint8List value) {
    if (value.isEmpty) return SodiumPointer<UnsignedChar>.alloc(ffi, count: 1);
    return value.toSodiumPointer<UnsignedChar>(
      ffi,
      memoryProtection: MemoryProtection.readOnly,
    );
  }

  static SodiumPointer<UnsignedChar> _secure(
    LibSodiumFFI ffi,
    Uint8List value,
  ) => value.toSodiumPointer<UnsignedChar>(
    ffi,
    memoryProtection: MemoryProtection.readOnly,
  );

  static void _checkLength(Uint8List value, int length, String name) {
    if (value.length != length) throw ArgumentError('$name length');
  }

  static void _checkContext(Uint8List context) {
    if (context.length > maxContextBytes) {
      throw ArgumentError('ML-DSA-65 context length');
    }
  }

  static void _check(int result, String operation) {
    if (result != 0) throw StateError('$operation failed');
  }
}

@Native<Int Function(Pointer<Uint8>, Pointer<Uint8>)>(
  symbol: 'palladin_mldsa65_public_key',
  isLeaf: true,
)
external int _publicKey(Pointer<Uint8> publicKey, Pointer<Uint8> seed);

@Native<
  Int Function(
    Pointer<Uint8>,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Pointer<Uint8>,
  )
>(symbol: 'palladin_mldsa65_sign', isLeaf: true)
external int _sign(
  Pointer<Uint8> signature,
  Pointer<Uint8> message,
  int messageLength,
  Pointer<Uint8> context,
  int contextLength,
  Pointer<Uint8> randomness,
  Pointer<Uint8> seed,
);

@Native<
  Int Function(
    Pointer<Uint8>,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
  )
>(symbol: 'palladin_mldsa65_verify', isLeaf: true)
external int _verify(
  Pointer<Uint8> signature,
  Pointer<Uint8> message,
  int messageLength,
  Pointer<Uint8> context,
  int contextLength,
  Pointer<Uint8> publicKey,
);
