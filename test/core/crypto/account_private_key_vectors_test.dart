import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/account_private_key.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import '../../support/vector_helpers.dart';

void main() {
  final fixture = readJsonFixture(
    'test/fixtures/account-private-key-v1/vectors.json',
  );

  for (final vector in (fixture['positive'] as List).cast<Map>()) {
    test('opens and reproduces ${vector['name']}', () {
      final key = b64urlBytes(vector['wrappingKey'] as String);
      final sealed = b64urlBytes(vector['sealed'] as String);
      final privateKey = b64urlBytes(vector['privateKey'] as String);
      expect(
        vectors.exportKeyBytes(
          key: openAccountPrivateKey(sealed, _wrappingKey(key))!,
        ),
        privateKey,
      );
      expect(
        vectors.sealAccountPrivateKeyForVectors(
          privateKey: privateKey,
          wrappingKey: key,
          nonce: b64urlBytes(vector['nonce'] as String),
        ),
        sealed,
      );
    });
  }

  for (final vector in (fixture['negative'] as List).cast<Map>()) {
    test('rejects ${vector['name']}', () {
      expect(
        openAccountPrivateKey(
          b64urlBytes(vector['sealed'] as String),
          _wrappingKey(b64urlBytes(vector['wrappingKey'] as String)),
        ),
        isNull,
      );
    });
  }
}

core.SecretKeyHandle _wrappingKey(Uint8List bytes) =>
    core.SecretKeyHandle.importBytes(kindName: 'master-key', bytes: bytes);
