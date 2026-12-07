import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/signature/ml_dsa65.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:sodium/sodium_sumo.dart';

import '../../support/native_sodium.dart';

const _hybrid = SignatureSuiteIds.ed25519MlDsa65;
const _vaultContext = 'PLDNSIGFX1:VAULT-SIGNING:';

void main() {
  final registry = readJsonFixture(
    'test/fixtures/signature-suite-v1/registry.json',
  );
  final vectors = readJsonFixture(
    'test/fixtures/signature-suite-v1/vectors.json',
  );
  late SodiumSumo sodium;
  late SignatureSuiteService service;
  late Ed25519MlDsa65V1 hybrid;

  setUpAll(() async {
    sodium = await loadTestSodium();
    service = SignatureSuiteService(sodium);
    hybrid = Ed25519MlDsa65V1(sodium);
  });

  Matcher failsWith(SignatureSuiteErrorCode code) => throwsA(
    isA<SignatureSuiteException>().having((e) => e.code, 'code', code),
  );

  PinnedSigningKey pinnedFrom(Map<String, dynamic> json) => PinnedSigningKey(
    signatureSuiteId: json['signatureSuiteId'] as String,
    keyKind: json['keyKind'] as int,
    keyVersion: json['keyVersion'] as int,
    fingerprint: json['fingerprint'] as String,
  );

  SignatureEnvelope envelopeFrom(Map<String, dynamic> json) =>
      SignatureEnvelope(
        signatureSuiteId: json['signatureSuiteId'] as String,
        signature: json['signature'] as String,
      );

  void verifyVector(Map<String, dynamic> vector) => service.verify(
    pinned: pinnedFrom(vector['pinned'] as Map<String, dynamic>),
    publication: SigningKeyPublication.fromJson(
      vector['publication'] as Map<String, dynamic>,
    ),
    envelope: envelopeFrom(vector['envelope'] as Map<String, dynamic>),
    context: vector['context'] as String,
    message: hexBytes(vector['messageHex'] as String),
  );

  test('matches the protocol registry', () {
    expect(signatureSuiteProtocolVersion, registry['protocolVersion']);
    expect(
      [for (final suite in registry['suites'] as List) suite['id']],
      [SignatureSuiteIds.ed25519, SignatureSuiteIds.ed25519MlDsa65],
    );
    expect(
      {for (final suite in registry['suites'] as List) suite['status']},
      {'active'},
    );
    expect({
      for (final kind in registry['signingKeyKinds'] as List) kind['id'],
    }, SigningKeyKinds.all);
    expect(
      SignatureSuiteErrorCode.values.map((code) => code.wireValue),
      registry['errors'],
    );
  });

  test('RFC 10073 id-MLDSA65-Ed25519-SHA512 known answer', () {
    final kat = vectors['compositeKnownAnswer'] as Map<String, dynamic>;
    final publicKey = hexBytes(kat['publicKeyHex'] as String);
    final message = hexBytes(kat['messageHex'] as String);
    final context = hexBytes(kat['contextHex'] as String);
    final signature = hexBytes(kat['signatureHex'] as String);
    final signatureWithContext = hexBytes(
      kat['signatureWithContextHex'] as String,
    );

    expect(
      toHex(
        hybrid.publicKeyFromPrivateKey(
          hexBytes(kat['privateKeyHex'] as String),
        ),
      ),
      kat['publicKeyHex'],
    );
    expect(hybrid.verify(publicKey, Uint8List(0), message, signature), isTrue);
    expect(
      hybrid.verify(publicKey, context, message, signatureWithContext),
      isTrue,
    );
    expect(hybrid.verify(publicKey, context, message, signature), isFalse);
  });

  for (final raw in vectors['positive'] as List) {
    final vector = raw as Map<String, dynamic>;
    final envelope = vector['envelope'] as Map<String, dynamic>;
    final suiteId = envelope['signatureSuiteId'] as String;

    group('positive ${vector['name']}', () {
      test('reproduces publication, fingerprint and signature', () {
        final privateKey = hexBytes(vector['privateKeyHex'] as String);
        final message = hexBytes(vector['messageHex'] as String);
        final publication = SigningKeyPublication.fromJson(
          vector['publication'] as Map<String, dynamic>,
        );
        expect(
          b64url(service.derivePublicKey(suiteId, privateKey)),
          publication.publicKey,
        );
        expect(
          b64url(service.fingerprint(publication)),
          (vector['pinned'] as Map<String, dynamic>)['fingerprint'],
        );
        final randomness = vector['mldsaRandomnessHex'] as String?;
        if (randomness == null) {
          expect(
            service.sign(
              suiteId,
              privateKey,
              vector['context'] as String,
              message,
            ),
            envelope['signature'],
          );
          return;
        }
        final context = ascii.encode(vector['context'] as String);
        expect(
          toHex(Ed25519MlDsa65V1.messageRepresentative(message, context)),
          vector['messageRepresentativeHex'],
        );
        expect(
          b64url(
            hybrid.signWithRandomness(
              privateKey,
              context,
              message,
              hexBytes(randomness),
            ),
          ),
          envelope['signature'],
        );
      });

      test('verifies', () => verifyVector(vector));
    });
  }

  for (final raw in vectors['negative'] as List) {
    final vector = raw as Map<String, dynamic>;
    final expected = SignatureSuiteErrorCode.values.singleWhere(
      (code) => code.wireValue == vector['expectedError'],
    );

    test('negative ${vector['name']} fails with ${expected.wireValue}', () {
      if (vector['operation'] == 'sign') {
        expect(
          () => service.sign(
            vector['signatureSuiteId'] as String,
            hexBytes(vector['privateKeyHex'] as String),
            vector['context'] as String,
            hexBytes(vector['messageHex'] as String),
          ),
          failsWith(expected),
        );
        return;
      }
      expect(() => verifyVector(vector), failsWith(expected));
    });
  }

  group('production hybrid signing', () {
    late SigningKeyPair pair;
    late SigningKeyPublication publication;
    late PinnedSigningKey pinned;
    final message = utf8.encode(
      '$_vaultContext{"signatureSuiteId":"$_hybrid"}',
    );

    setUp(() {
      pair = service.generateKeyPair(_hybrid);
      publication = SigningKeyPublication(
        signatureSuiteId: _hybrid,
        keyKind: SigningKeyKinds.vaultSigning,
        keyVersion: 1,
        publicKey: b64url(pair.publicKey),
      );
      pinned = PinnedSigningKey(
        signatureSuiteId: _hybrid,
        keyKind: SigningKeyKinds.vaultSigning,
        keyVersion: 1,
        fingerprint: b64url(service.fingerprint(publication)),
      );
    });

    tearDown(() => pair.privateKey.fillRange(0, pair.privateKey.length, 0));

    void verify(String signature, {String context = _vaultContext}) =>
        service.verify(
          pinned: pinned,
          publication: publication,
          envelope: SignatureEnvelope(
            signatureSuiteId: _hybrid,
            signature: signature,
          ),
          context: context,
          message: message,
        );

    test('signs hedged and round-trips through the pinned publication', () {
      expect(pair.privateKey.length, 64);
      expect(pair.publicKey.length, 1984);
      final first = service.sign(
        _hybrid,
        pair.privateKey,
        _vaultContext,
        message,
      );
      final second = service.sign(
        _hybrid,
        pair.privateKey,
        _vaultContext,
        message,
      );
      expect(first, isNot(second));
      verify(first);
      verify(second);
    });

    test('rejects another context, swapped components and Ed25519 alone', () {
      final signature = b64urlBytes(
        service.sign(_hybrid, pair.privateKey, _vaultContext, message),
      );
      expect(
        () => verify(b64url(signature), context: 'PLDNSIGFX1:'),
        failsWith(SignatureSuiteErrorCode.verificationFailed),
      );

      final swapped = Uint8List.fromList([
        ...signature.sublist(MlDsa65.signatureBytes),
        ...signature.sublist(0, MlDsa65.signatureBytes),
      ]);
      expect(
        () => verify(b64url(swapped)),
        failsWith(SignatureSuiteErrorCode.verificationFailed),
      );

      final ed25519Only = signature.sublist(MlDsa65.signatureBytes);
      expect(
        () => verify(b64url(ed25519Only)),
        failsWith(SignatureSuiteErrorCode.malformedSignature),
      );
      final ed25519Padded = Uint8List(signature.length)
        ..setAll(MlDsa65.signatureBytes, ed25519Only);
      expect(
        () => verify(b64url(ed25519Padded)),
        failsWith(SignatureSuiteErrorCode.verificationFailed),
      );
    });

    test('rejects a transcript that does not begin with the context', () {
      expect(
        () => service.sign(
          _hybrid,
          pair.privateKey,
          _vaultContext,
          utf8.encode('{}'),
        ),
        failsWith(SignatureSuiteErrorCode.invalidContext),
      );
    });
  });

  test('ML-DSA-65 binds its context and rejects malformed inputs', () {
    final mlDsa = MlDsa65(sodium);
    final seed = sodium.randombytes.buf(MlDsa65.seedBytes);
    final publicKey = mlDsa.publicKeyFromSeed(seed);
    final message = utf8.encode('message');
    final context = utf8.encode('context');
    final signature = mlDsa.sign(seed, message, context);

    expect(mlDsa.verify(publicKey, message, context, signature), isTrue);
    expect(mlDsa.verify(publicKey, message, Uint8List(0), signature), isFalse);
    expect(
      mlDsa.verify(publicKey, message, context, signature.sublist(1)),
      isFalse,
    );
    expect(
      () => mlDsa.sign(seed, message, Uint8List(256)),
      throwsArgumentError,
    );
    expect(() => mlDsa.publicKeyFromSeed(Uint8List(31)), throwsArgumentError);
  });
}
