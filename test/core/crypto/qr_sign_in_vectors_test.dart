import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/identity/device_pairing.dart';
import 'package:mobile_palladin/core/crypto/identity/qr_sign_in.dart';
import 'package:mobile_palladin/core/crypto/kem/xwing.dart';
import 'package:mobile_palladin/core/crypto/key_wrapper/key_wrapper.dart';
import 'package:sodium/sodium_sumo.dart';

import '../../support/native_sodium.dart';

Matcher _rejects(QrSignInError error) =>
    throwsA(isA<QrSignInException>().having((e) => e.error, 'error', error));

void main() {
  final vectors = readJsonFixture('test/fixtures/qr-sign-in-v1/vectors.json');
  final vector = vectors['qrSignIn'] as Map<String, dynamic>;
  final material = vector['material'] as Map<String, dynamic>;
  final envelope = vector['envelope'] as Map<String, dynamic>;
  final accountId = vector['accountId'] as String;
  late SodiumSumo sodium;
  late QrSignInCrypto crypto;

  setUpAll(() async {
    sodium = await loadTestSodium();
    crypto = QrSignInCrypto(sodiumLoader: () async => sodium);
  });

  QrSignInOffer offer({
    String? qr,
    String? challenge,
    String? recipientPublicKey,
    String? account,
  }) => QrSignInOffer.verify(
    accountId: account ?? accountId,
    scanned: QrSignInQr.parse(qr ?? vector['qr'] as String),
    servedChallenge: challenge ?? vector['challengeBase64url'] as String,
    servedRecipientPublicKey:
        recipientPublicKey ?? vector['recipientPublicKeyBase64url'] as String,
  );

  QrSignInMaterial vectorMaterial({int? version, String? suite}) =>
      QrSignInMaterial(
        memberPrivateKey: hexBytes(material['memberPrivateKeyHex'] as String),
        memberKeyVersion: version ?? material['memberKeyVersion'] as int,
        memberKeySuiteId: suite ?? material['memberKeySuiteId'] as String,
        accountSecret: b64urlBytes(
          material['accountSecretBase64url'] as String,
        ),
      );

  String qrFor({String? signInId, String? challenge, String? digest}) =>
      '${QrSignInQr.prefix}'
      '${signInId ?? vector['signInIdBase64url']}.'
      '${challenge ?? vector['challengeBase64url']}.'
      '${digest ?? vector['recipientPublicKeySha256Base64url']}';

  group('positive vector', () {
    test('the recipient key matches its seed and digest', () {
      final publicKey = XWing(sodium)
          .publicKeyFromSeed(hexBytes(vector['recipientSeedHex'] as String));
      expect(b64url(publicKey), vector['recipientPublicKeyBase64url']);
      expect(qrFor(), vector['qr']);
    });

    test('parses the QR code and binds the API path id', () {
      final qr = QrSignInQr.parse(vector['qr'] as String);
      expect(qr.signInId, vector['signInIdBase64url']);
      expect(offer().signInId, vector['signInIdBase64url']);
    });

    test('offer bytes and SAS match', () {
      final value = offer();
      expect(toHex(value.offerBytes), vector['offerBytesHex']);
      expect(value.sas, vector['sas']);
    });

    test('plaintext encoding matches', () {
      final plaintext = QrSignInCrypto.encodeMaterial(vectorMaterial());
      expect(toHex(plaintext), vector['plaintextHex']);
      expect(plaintext.length, 86);
    });

    test('transcript hash and deterministic envelope match', () async {
      final value = offer();
      final kemCiphertext = b64urlBytes(envelope['kemCiphertext'] as String);
      expect(
        toHex(value.transcriptHash(kemCiphertext)),
        vector['transcriptHashHex'],
      );
      final sealed = await crypto.seal(
        confirmed: ConfirmedQrSignInOffer(value),
        material: vectorMaterial(),
        encapsulationRandomness: hexBytes(
          vector['encapsulationRandomnessHex'] as String,
        ),
      );
      expect(sealed.kemCiphertext, envelope['kemCiphertext']);
      expect(sealed.ciphertext, envelope['ciphertext']);
      expect(b64urlBytes(sealed.kemCiphertext).length, 1120);
      expect(b64urlBytes(sealed.ciphertext).length, 102);
    });

    test('fresh encapsulation opens with the recipient seed', () async {
      final value = offer();
      final sealed = await crypto.seal(
        confirmed: ConfirmedQrSignInOffer(value),
        material: vectorMaterial(),
      );
      expect(sealed.kemCiphertext, isNot(envelope['kemCiphertext']));
      final kemCiphertext = b64urlBytes(sealed.kemCiphertext);
      final sharedSecret = XWing(sodium).decapsulate(
        kemCiphertext,
        hexBytes(vector['recipientSeedHex'] as String),
      );
      final transcript = value.transcriptHash(kemCiphertext);
      final kek = SecureKey.fromList(
        sodium,
        hkdfSha256(
          ikm: sharedSecret,
          salt: transcript,
          info: Uint8List.fromList(
            ascii.encode('palladin:qr-sign-in:v1:sign-in-material'),
          ),
        ),
      );
      final plaintext = sodium.crypto.aeadXChaCha20Poly1305IETF.decrypt(
        cipherText: b64urlBytes(sealed.ciphertext),
        nonce: Uint8List(24),
        key: kek,
        additionalData: Uint8List.fromList([
          ...ascii.encode('PLDNQS1A'),
          ...transcript,
        ]),
      );
      kek.dispose();
      expect(toHex(plaintext), vector['plaintextHex']);
    });
  });

  group('QR negatives', () {
    for (final negative
        in (vectors['qrNegative'] as List).cast<Map<String, dynamic>>()) {
      test(negative['name'], () {
        expect(negative['error'], 'malformed-qr');
        expect(
          () => QrSignInQr.parse(negative['payload'] as String),
          _rejects(QrSignInError.malformedQr),
        );
      });
    }

    test('device-pairing codes are not QR sign-in codes', () {
      expect(QrSignInQr.hasPrefix('palladin-pair:v2:r:AAAA.BBBB'), isFalse);
      expect(
        () => PairingQr.parse(vector['qr'] as String),
        throwsA(isA<DevicePairingException>()),
      );
    });
  });

  group('SAS negatives', () {
    for (final negative
        in (vectors['sasNegative'] as List).cast<Map<String, dynamic>>()) {
      test(negative['name'], () {
        final account = negative['accountId'] as String? ?? accountId;
        final sas = shortAuthenticationString([
          ...ascii.encode('PLDNQS1O'),
          0,
          1,
          ...hexBytes(account.replaceAll('-', '')),
          ...b64urlBytes(
            negative['signInIdBase64url'] as String? ??
                vector['signInIdBase64url'] as String,
          ),
          ...b64urlBytes(
            negative['challengeBase64url'] as String? ??
                vector['challengeBase64url'] as String,
          ),
          ...b64urlBytes(
            negative['recipientPublicKeySha256Base64url'] as String? ??
                vector['recipientPublicKeySha256Base64url'] as String,
          ),
        ]);
        expect(sas, negative['sas']);
        expect(sas, isNot(vector['sas']));
        if (negative['accountId'] case final String other) {
          expect(offer(account: other).sas, negative['sas']);
        }
      });
    }
  });

  group('seal-side negatives', () {
    test('a served challenge different from the scanned one', () {
      final other =
          (vectors['sasNegative'] as List)
                  .cast<Map<String, dynamic>>()
                  .firstWhere(
                    (n) => n['name'] == 'other-challenge',
                  )['challengeBase64url']
              as String;
      expect(
        () => offer(challenge: other),
        _rejects(QrSignInError.challengeMismatch),
      );
      expect(
        () => offer(challenge: '${vector['challengeBase64url']}='),
        _rejects(QrSignInError.challengeMismatch),
      );
    });

    test('a served recipient key different from the scanned digest', () {
      final substitute = XWing(sodium).publicKeyFromSeed(hexBytes('56' * 32));
      expect(
        () => offer(recipientPublicKey: b64url(substitute)),
        _rejects(QrSignInError.recipientKeyDigestMismatch),
      );
      expect(
        () => offer(
          recipientPublicKey: b64url(
            b64urlBytes(vector['recipientPublicKeyBase64url'] as String)
                .sublist(0, 1215),
          ),
        ),
        _rejects(QrSignInError.recipientKeyDigestMismatch),
      );
    });

    test('an unsupported member key suite is never sealed', () async {
      await expectLater(
        crypto.seal(
          confirmed: ConfirmedQrSignInOffer(offer()),
          material: vectorMaterial(suite: 'palladin-x25519-sealed-box-v1'),
        ),
        _rejects(QrSignInError.unsupportedMemberKeySuite),
      );
    });

    test('a zero member key version is never sealed', () async {
      await expectLater(
        crypto.seal(
          confirmed: ConfirmedQrSignInOffer(offer()),
          material: vectorMaterial(version: 0),
        ),
        _rejects(QrSignInError.malformedMaterial),
      );
    });

    test('wrong key and secret lengths are never sealed', () {
      for (final value in [
        QrSignInMaterial(
          memberPrivateKey: Uint8List(31),
          memberKeyVersion: 3,
          memberKeySuiteId: 'palladin-xwing-v1',
          accountSecret: Uint8List(32),
        ),
        QrSignInMaterial(
          memberPrivateKey: Uint8List(32),
          memberKeyVersion: 3,
          memberKeySuiteId: 'palladin-xwing-v1',
          accountSecret: Uint8List(33),
        ),
      ]) {
        expect(
          () => QrSignInCrypto.encodeMaterial(value),
          _rejects(QrSignInError.malformedMaterial),
        );
      }
    });
  });
}
