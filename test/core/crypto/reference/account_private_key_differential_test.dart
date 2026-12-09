import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/account_private_key.dart';
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import 'account_private_key_reference.dart';

Uint8List _bytes(Random random, int length) =>
    Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));

void main() {
  test('wrappers match the frozen Dart framing and open both ways', () {
    final random = Random(6914);
    for (var index = 0; index < 10000; index++) {
      final key = _bytes(random, 32);
      final privateKey = _bytes(random, 32);
      final nonce = _bytes(random, 24);
      final frozen = frozenSeal(privateKey, key, nonce);
      expect(
        vectors.sealAccountPrivateKeyForVectors(
          privateKey: privateKey,
          wrappingKey: key,
          nonce: nonce,
        ),
        frozen,
        reason: 'case $index',
      );
      expect(openAccountPrivateKey(frozen, key), privateKey);
      expect(
        frozenOpen(sealAccountPrivateKey(privateKey, key), key),
        privateKey,
      );
      final tampered = Uint8List.fromList(frozen)
        ..[random.nextInt(frozen.length)] ^= 1 << random.nextInt(8);
      expect(openAccountPrivateKey(tampered, key), frozenOpen(tampered, key));
      expect(openAccountPrivateKey(frozen, _bytes(random, 32)), isNull);
      final truncated = Uint8List.sublistView(frozen, 0, random.nextInt(72));
      expect(openAccountPrivateKey(truncated, key), isNull);
      expect(frozenOpen(truncated, key), isNull);
    }
  });

  // Intended divergence: only a 32-byte key is ever wrapped. The frozen
  // framing accepted any plaintext length.
  test('a wrapper of any other length is rejected', () {
    final random = Random(6915);
    final key = _bytes(random, 32);
    for (final length in [0, 16, 31, 33, 64]) {
      final frozen = frozenSeal(
        _bytes(random, length),
        key,
        _bytes(random, 24),
      );
      expect(frozenOpen(frozen, key), hasLength(length));
      expect(openAccountPrivateKey(frozen, key), isNull);
      expect(
        () => sealAccountPrivateKey(_bytes(random, length), key),
        throwsA(anything),
      );
    }
  });
}
