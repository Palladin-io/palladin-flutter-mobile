import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/key_wrapper/key_wrapper.dart';
import 'package:palladin_crypto/test_vectors.dart' as tv;
import '../../support/vector_helpers.dart';

void main() {
  final vectors = readJsonFixture('test/fixtures/key-wrapper-v1/vectors.json');
  final registry = readJsonFixture(
    'test/fixtures/key-wrapper-v1/registry.json',
  );
  late KeyWrapper wrapper;

  setUpAll(() async {
    wrapper = KeyWrapper();
  });

  KeyWrapperDescriptor descriptorOf(Map<String, dynamic> vector) =>
      KeyWrapperDescriptor.fromJson(
        Map<String, dynamic>.from(vector['descriptor'] as Map),
      );

  RecipientPublicKey recipientOf(Map<String, dynamic> vector) {
    final recipient = vector['recipient'] as Map<String, dynamic>;
    return RecipientPublicKey(
      suite: WrapperSuite.parse(recipient['directorySuiteId']),
      keyKind: RecipientKeyKind.tryParse(recipient['keyKind'])!,
      keyVersion: recipient['keyVersion'] as int,
      publicKey: hexBytes(recipient['publicKeyHex'] as String),
    );
  }

  Uint8List privateKeyOf(Map<String, dynamic> vector) =>
      hexBytes((vector['recipient'] as Map)['privateKeyHex'] as String);

  test('the build-time registry mirrors the protocol registry', () {
    final suites = {
      for (final suite in registry['suites'] as List)
        (suite as Map)['id']: suite['status'],
    };
    expect(suites, {
      for (final suite in WrapperSuite.values)
        suite.wireValue: suite.status == WrapperSuiteStatus.active
            ? 'active'
            : 'read-only',
    });
    expect(WrapperSuite.memberKeySuite, WrapperSuite.xwingV1);
  });

  for (final vector in [
    ...vectors['positive'] as List,
    ...vectors['legacy'] as List,
  ].cast<Map<String, dynamic>>()) {
    test('opens ${vector['name']}', () async {
      final descriptor = descriptorOf(vector);
      expect(
        toHex(wrapper.encodeContext(descriptor)),
        vector['expectedContextHex'],
      );
      final opened = await wrapper.open(
        descriptor: descriptor,
        encodedPackage: vector['encodedSealedKeyPackage'] as String,
        recipient: recipientOf(vector),
        recipientPrivateKey: testMemberPrivateKeyFrom(privateKeyOf(vector)),
        kind: 'vault-key',
      );
      expect(toHex(tv.exportKeyBytes(key: opened)), vector['wrappedKeyHex']);
    });
  }

  for (final vector
      in (vectors['positive'] as List).cast<Map<String, dynamic>>().where(
        (vector) =>
            (vector['descriptor'] as Map)['wrapperSuiteId'] ==
            'palladin-xwing-v1',
      )) {
    test('reproduces the shared package of ${vector['name']}', () async {
      // Cross-implementation seal check: Rust and TypeScript reproduce the
      // same bytes from the published encapsulation randomness.
      final sealed = await wrapper.sealDerandomized(
        descriptor: descriptorOf(vector),
        key: testKeyFrom(
          'vault-key',
          hexBytes(vector['wrappedKeyHex'] as String),
        ),
        recipient: recipientOf(vector),
        encapsulationRandomness: hexBytes(
          vector['encapsulationRandomnessHex'] as String,
        ),
      );
      expect(sealed, vector['encodedSealedKeyPackage']);
    });

    test('seals and reopens ${vector['name']}', () async {
      final descriptor = descriptorOf(vector);
      final keyBytes = hexBytes(vector['wrappedKeyHex'] as String);
      final key = testKeyFrom('vault-key', keyBytes);
      final sealed = await wrapper.seal(
        descriptor: descriptor,
        key: key,
        recipient: recipientOf(vector),
      );
      expect(b64urlBytes(sealed), hasLength(1168));
      expect(sealed, isNot(vector['encodedSealedKeyPackage']));
      final opened = await wrapper.open(
        descriptor: descriptor,
        encodedPackage: sealed,
        recipient: recipientOf(vector),
        recipientPrivateKey: testMemberPrivateKeyFrom(privateKeyOf(vector)),
        kind: 'vault-key',
      );
      expect(opened.matches(other: key), isTrue);
      expect(tv.exportKeyBytes(key: opened), keyBytes);
    });
  }

  for (final vector
      in (vectors['negative'] as List).cast<Map<String, dynamic>>()) {
    test('rejects ${vector['name']} as ${vector['expectedError']}', () async {
      Future<Object?> run() => vector['operation'] == 'seal'
          ? wrapper.seal(
              descriptor: descriptorOf(vector),
              key: testVaultKey(),
              recipient: recipientOf(vector),
            )
          : wrapper.open(
              descriptor: descriptorOf(vector),
              encodedPackage: vector['encodedSealedKeyPackage'] as String,
              recipient: recipientOf(vector),
              recipientPrivateKey: testMemberPrivateKeyFrom(
                privateKeyOf(vector),
              ),
              kind: 'vault-key',
            );
      await expectLater(
        run,
        throwsA(
          isA<KeyWrapperException>().having(
            (error) => error.error.code,
            'code',
            vector['expectedError'],
          ),
        ),
      );
    });
  }

  for (final field in ['wrapperSuiteId', 'purpose']) {
    test('an explicit null $field is malformed-descriptor', () async {
      final vector = (vectors['positive'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere(
            (vector) =>
                (vector['descriptor'] as Map)['wrapperSuiteId'] ==
                'palladin-xwing-v1',
          );
      final descriptor = KeyWrapperDescriptor.fromJson({
        ...Map<String, dynamic>.from(vector['descriptor'] as Map),
        field: null,
      });
      final malformed = throwsA(
        isA<KeyWrapperException>().having(
          (error) => error.error,
          'error',
          KeyWrapperError.malformedDescriptor,
        ),
      );
      expect(() => wrapper.encodeContext(descriptor), malformed);
      await expectLater(
        () => wrapper.seal(
          descriptor: descriptor,
          key: testVaultKey(),
          recipient: recipientOf(vector),
        ),
        malformed,
      );
      await expectLater(
        () => wrapper.open(
          descriptor: descriptor,
          encodedPackage: vector['encodedSealedKeyPackage'] as String,
          recipient: recipientOf(vector),
          recipientPrivateKey: testMemberPrivateKeyFrom(privateKeyOf(vector)),
          kind: 'vault-key',
        ),
        malformed,
      );
    });
  }
}
