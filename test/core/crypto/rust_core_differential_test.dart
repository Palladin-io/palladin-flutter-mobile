// Removal gate for the libsodium/mldsa-native primitives: the Dart services
// built on them and the Rust core must agree byte for byte.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/unlock/data/services/identity_kdf_service.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:sodium/sodium_sumo.dart';

import 'reference/sodium_ml_dsa65.dart';
import 'reference/sodium_xwing.dart';

const _cases = 10000;
final _random = Random(690);

Uint8List _bytes(int length) =>
    Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

Uint8List _message([int maximum = 512]) => _bytes(_random.nextInt(maximum + 1));

Uint8List _tampered(Uint8List value) =>
    Uint8List.fromList(value)..[_random.nextInt(value.length)] ^= 0x01;

/// RFC 4122 text (version 4, variant 10x), as Identity issues account IDs.
String _uuid() {
  final bytes = _bytes(16);
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}'
      '-${hex.substring(16, 20)}-${hex.substring(20)}';
}

void main() {
  late SodiumSumo sodium;

  setUpAll(() async {
    sodium = await SodiumSumoInit.init();
  });

  test('secretbox: identical ciphertexts, both reject tampering', () {
    for (var i = 0; i < _cases; i++) {
      final key = _bytes(32);
      final nonce = _bytes(24);
      final message = _message();
      final secure = SecureKey.fromList(sodium, key);
      try {
        final old = sodium.crypto.secretBox.easy(
          message: message,
          nonce: nonce,
          key: secure,
        );
        final rust = core.secretboxSeal(
          plaintext: message,
          nonce: nonce,
          key: key,
        );
        expect(rust, old);
        final bad = _tampered(rust);
        expect(
          () => sodium.crypto.secretBox.openEasy(
            cipherText: bad,
            nonce: nonce,
            key: secure,
          ),
          throwsA(isA<SodiumException>()),
        );
        expect(
          () => core.secretboxOpen(ciphertext: bad, nonce: nonce, key: key),
          throwsA(isA<core.PalladinCryptoException>()),
        );
      } finally {
        secure.dispose();
      }
    }
  });

  test('XChaCha20-Poly1305 IETF: identical ciphertexts, both bind AAD', () {
    for (var i = 0; i < _cases; i++) {
      final key = _bytes(32);
      final nonce = _bytes(24);
      final message = _message();
      final aad = _message(64);
      final secure = SecureKey.fromList(sodium, key);
      try {
        final old = sodium.crypto.aeadXChaCha20Poly1305IETF.encrypt(
          message: message,
          nonce: nonce,
          key: secure,
          additionalData: aad,
        );
        final rust = core.xchachaSeal(
          plaintext: message,
          aad: aad,
          nonce: nonce,
          key: key,
        );
        expect(rust, old);
        final otherAad = Uint8List.fromList([...aad, 1]);
        expect(
          () => sodium.crypto.aeadXChaCha20Poly1305IETF.decrypt(
            cipherText: rust,
            nonce: nonce,
            key: secure,
            additionalData: otherAad,
          ),
          throwsA(isA<SodiumException>()),
        );
        expect(
          () => core.xchachaOpen(
            ciphertext: rust,
            aad: otherAad,
            nonce: nonce,
            key: key,
          ),
          throwsA(isA<core.PalladinCryptoException>()),
        );
      } finally {
        secure.dispose();
      }
    }
  });

  test('X25519 base point and Ed25519 signatures are identical', () {
    for (var i = 0; i < _cases; i++) {
      final scalar = _bytes(32);
      final secureScalar = SecureKey.fromList(sodium, scalar);
      final seed = _bytes(32);
      final secureSeed = SecureKey.fromList(sodium, seed);
      final message = _message();
      try {
        expect(
          core.scalarMultBase(privateKey: scalar),
          sodium.crypto.scalarmult.base(n: secureScalar),
        );
        final pair = sodium.crypto.sign.seedKeyPair(secureSeed);
        try {
          expect(core.ed25519SeedKeypair(seed: seed).publicKey, pair.publicKey);
          final old = sodium.crypto.sign.detached(
            message: message,
            secretKey: pair.secretKey,
          );
          final rust = core.ed25519Sign(seed: seed, message: message);
          expect(rust, old);
          final bad = _tampered(rust);
          expect(
            sodium.crypto.sign.verifyDetached(
              message: message,
              signature: bad,
              publicKey: pair.publicKey,
            ),
            isFalse,
          );
          expect(
            core.ed25519Verify(
              publicKey: pair.publicKey,
              message: message,
              signature: bad,
            ),
            isFalse,
          );
        } finally {
          pair.secretKey.dispose();
        }
      } finally {
        secureScalar.dispose();
        secureSeed.dispose();
      }
    }
  });

  test('sealed box: cross matrix in both directions', () {
    for (var i = 0; i < 2000; i++) {
      final pair = core.boxKeypair();
      final message = _message();
      final secret = SecureKey.fromList(sodium, pair.privateKey);
      try {
        final fromOld = sodium.crypto.box.seal(
          message: message,
          publicKey: pair.publicKey,
        );
        expect(
          core.boxSealOpen(
            sealed: fromOld,
            publicKey: pair.publicKey,
            privateKey: pair.privateKey,
          ),
          message,
        );
        final fromRust = core.boxSeal(
          plaintext: message,
          recipientPublicKey: pair.publicKey,
        );
        expect(
          sodium.crypto.box.sealOpen(
            cipherText: fromRust,
            publicKey: pair.publicKey,
            secretKey: secret,
          ),
          message,
        );
        expect(
          () => core.boxSealOpen(
            sealed: _tampered(fromOld),
            publicKey: pair.publicKey,
            privateKey: pair.privateKey,
          ),
          throwsA(isA<core.PalladinCryptoException>()),
        );
      } finally {
        secret.dispose();
      }
    }
  });

  test(
    'X-Wing: identical keys, deterministic encapsulation and decapsulation',
    () {
      final xwing = SodiumXWing(sodium);
      for (var i = 0; i < _cases; i++) {
        final seed = _bytes(32);
        final randomness = _bytes(64);
        final publicKey = xwing.publicKeyFromSeed(seed);
        expect(core.xwingSeedKeypair(seed: seed).publicKey, publicKey);
        final (oldShared, oldCiphertext) = xwing.encapsulateDerandomized(
          publicKey,
          randomness,
        );
        final rust = core.xwingEncapsulate(
          publicKey: publicKey,
          randomness: randomness,
        );
        expect(rust.ciphertext, oldCiphertext);
        expect(rust.sharedSecret, oldShared);
        final bad = _tampered(oldCiphertext);
        expect(
          core.xwingDecapsulate(ciphertext: bad, seed: seed),
          xwing.decapsulate(bad, seed),
        );
      }
      for (var i = 0; i < 1000; i++) {
        final seed = _bytes(32);
        final publicKey = xwing.publicKeyFromSeed(seed);
        final (oldShared, oldCiphertext) = xwing.encapsulate(publicKey);
        expect(
          core.xwingDecapsulate(ciphertext: oldCiphertext, seed: seed),
          oldShared,
        );
        final rust = core.xwingEncapsulate(publicKey: publicKey);
        expect(xwing.decapsulate(rust.ciphertext, seed), rust.sharedSecret);
      }
    },
  );

  test('ML-DSA-65: identical keys and signatures, hedged cross-verify', () {
    final mldsa = SodiumMlDsa65(sodium);
    for (var i = 0; i < _cases; i++) {
      final seed = _bytes(32);
      final message = _message(256);
      final context = _message(32);
      final randomness = _bytes(32);
      final publicKey = mldsa.publicKeyFromSeed(seed);
      expect(core.mldsa65PublicKey(seed: seed), publicKey);
      final old = mldsa.signWithRandomness(seed, message, context, randomness);
      expect(
        core.mldsa65Sign(
          seed: seed,
          message: message,
          context: context,
          randomness: randomness,
        ),
        old,
      );
      final hedged = core.mldsa65Sign(
        seed: seed,
        message: message,
        context: context,
      );
      expect(mldsa.verify(publicKey, message, context, hedged), isTrue);
      final bad = _tampered(old);
      expect(mldsa.verify(publicKey, message, context, bad), isFalse);
      expect(
        core.mldsa65Verify(
          publicKey: publicKey,
          message: message,
          context: context,
          signature: bad,
        ),
        isFalse,
      );
    }
  });

  test('Argon2id: identical raw hashes across parameters', () async {
    for (var i = 0; i < _cases; i++) {
      final password = _bytes(1 + _random.nextInt(64));
      final salt = _bytes(16);
      final memoryKib = 8 + _random.nextInt(57);
      final iterations = 1 + _random.nextInt(3);
      final outputBytes = 16 + _random.nextInt(49);
      final old = sodium.crypto.pwhash.callRaw(
        outLen: outputBytes,
        password: Int8List.sublistView(password),
        salt: salt,
        opsLimit: iterations,
        memLimit: memoryKib * 1024,
        alg: CryptoPwhashAlgorithm.argon2id13,
      );
      try {
        expect(
          await core.argon2Id(
            password: password,
            salt: salt,
            memoryKib: memoryKib,
            iterations: iterations,
            parallelism: 1,
            outputBytes: outputBytes,
          ),
          old.extractBytes(),
        );
      } finally {
        old.dispose();
      }
    }
  });

  test('identity KDF v1/v2 framing and outputs are identical', () {
    final service = IdentityKdfService();
    for (var i = 0; i < _cases; i++) {
      final accountId = _uuid();
      final salt = _bytes(16);
      final root = _bytes(32);
      final accountSecret = _bytes(32);
      final password = String.fromCharCodes(
        List.generate(
          _random.nextInt(40),
          (_) => 0x20 + _random.nextInt(0x2000),
        ),
      );
      expect(
        core.identityV2Prehash(
          password: utf8.encode(password),
          accountSecret: accountSecret,
        ),
        service.passwordPrehashV2(
          password: password,
          accountSecret: accountSecret,
        ),
      );
      final oldV2 = service.deriveV2OutputsFromRoot(
        accountRoot: root,
        accountId: accountId,
        kdfSalt: salt,
      );
      final rustV2 = core.identityV2OutputsFromRoot(
        root: root,
        accountId: accountId,
        salt: salt,
      );
      expect(rustV2.authCredential, oldV2.authCredential);
      expect(rustV2.masterKey, oldV2.masterKey);
      final oldV1 = service.deriveOutputsFromRoot(
        accountRoot: root,
        accountId: accountId,
      );
      final rustV1 = core.identityV1OutputsFromRoot(
        root: root,
        accountId: accountId,
        salt: salt,
      );
      expect(rustV1.authCredential, oldV1.authCredential);
      expect(rustV1.masterKey, oldV1.masterKey);
    }
  });
}
