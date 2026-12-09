import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/identity/qr_sign_in.dart';
import 'package:mobile_palladin/core/crypto/kem/xwing.dart';
import 'package:mobile_palladin/core/crypto/key_wrapper/key_wrapper.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'qr_sign_in_reference.dart' as ref;

const _cases = 10000;

Uint8List _bytes(Random random, int length) =>
    Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

String _uuid(Random random) {
  final hex = _bytes(
    random,
    16,
  ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-4${hex.substring(13, 16)}'
      '-a${hex.substring(17, 20)}-${hex.substring(20)}';
}

final class _Case {
  _Case(Random random)
    : seed = _bytes(random, 32),
      accountId = _uuid(random),
      signInId = _bytes(random, 16),
      challenge = _bytes(random, 32),
      memberSeed = _bytes(random, 32),
      accountSecret = _bytes(random, 32),
      version = 1 + random.nextInt(0xffffffff),
      randomness = _bytes(random, 64) {
    publicKey = const XWing().publicKeyFromSeed(seed);
    qr =
        '${QrSignInQr.prefix}${_b64(signInId)}.${_b64(challenge)}.'
        '${_b64(core.sha256(input: publicKey))}';
  }

  final Uint8List seed, signInId, challenge, memberSeed, accountSecret;
  final Uint8List randomness;
  final String accountId;
  final int version;
  late final Uint8List publicKey;
  late final String qr;

  QrSignInOffer offer({String? challenge, String? key}) => QrSignInOffer.verify(
    accountId: accountId,
    scanned: QrSignInQr.parse(qr),
    servedChallenge: challenge ?? _b64(this.challenge),
    servedRecipientPublicKey: key ?? _b64(publicKey),
  );

  ref.QrSignInOffer referenceOffer({String? challenge, String? key}) =>
      ref.QrSignInOffer.verify(
        accountId: accountId,
        scanned: ref.QrSignInQr.parse(qr),
        servedChallenge: challenge ?? _b64(this.challenge),
        servedRecipientPublicKey: key ?? _b64(publicKey),
      );

  QrSignInMaterial material({int? version, String? suite}) => QrSignInMaterial(
    memberPrivateKey: Uint8List.fromList(memberSeed),
    memberKeyVersion: version ?? this.version,
    memberKeySuiteId: suite ?? 'palladin-xwing-v1',
    accountSecret: Uint8List.fromList(accountSecret),
  );

  ref.QrSignInMaterial referenceMaterial({int? version, String? suite}) =>
      ref.QrSignInMaterial(
        memberPrivateKey: Uint8List.fromList(memberSeed),
        memberKeyVersion: version ?? this.version,
        memberKeySuiteId: suite ?? 'palladin-xwing-v1',
        accountSecret: Uint8List.fromList(accountSecret),
      );

  /// Opens with the frozen Dart construction (decapsulate, HKDF, XChaCha).
  Uint8List referenceOpen(String kemCiphertext, String ciphertext) {
    final kem = base64Url.decode(base64Url.normalize(kemCiphertext));
    final transcript = referenceOffer().transcriptHash(kem);
    return core.xchachaOpen(
      ciphertext: base64Url.decode(base64Url.normalize(ciphertext)),
      aad: Uint8List.fromList([...ascii.encode('PLDNQS1A'), ...transcript]),
      nonce: Uint8List(24),
      key: hkdfSha256(
        ikm: const XWing().decapsulate(kem, seed),
        salt: transcript,
        info: Uint8List.fromList(
          ascii.encode('palladin:qr-sign-in:v1:sign-in-material'),
        ),
      ),
    );
  }
}

Object? _error(Object? Function() call) {
  try {
    call();
    return null;
  } on QrSignInException catch (error) {
    return error.error.name;
  } on ref.QrSignInException catch (error) {
    return error.error.name;
  }
}

Future<Object?> _sealError(Future<Object?> Function() call) async {
  try {
    await call();
    return null;
  } on QrSignInException catch (error) {
    return error.error.name;
  } on ref.QrSignInException catch (error) {
    return error.error.name;
  }
}

void main() {
  test('offer bytes, SAS and deterministic envelopes match the frozen Dart '
      'construction', () async {
    final random = Random(6905);
    for (var index = 0; index < _cases; index++) {
      final value = _Case(random);
      final offer = value.offer();
      final reference = value.referenceOffer();
      expect(offer.offerBytes, reference.offerBytes, reason: 'case $index');
      expect(offer.sas, reference.sas, reason: 'case $index');
      final sealed = await const QrSignInCrypto().seal(
        confirmed: ConfirmedQrSignInOffer(offer),
        material: value.material(),
        encapsulationRandomness: value.randomness,
      );
      final expected = await const ref.QrSignInCrypto().seal(
        confirmed: ref.ConfirmedQrSignInOffer(reference),
        material: value.referenceMaterial(),
        encapsulationRandomness: value.randomness,
      );
      expect(sealed.kemCiphertext, expected.kemCiphertext, reason: '$index');
      expect(sealed.ciphertext, expected.ciphertext, reason: 'case $index');
    }
  });

  test(
    'fresh envelopes open with the frozen construction and the core',
    () async {
      final random = Random(6906);
      for (var index = 0; index < 1000; index++) {
        final value = _Case(random);
        final sealed = await const QrSignInCrypto().seal(
          confirmed: ConfirmedQrSignInOffer(value.offer()),
          material: value.material(),
        );
        final plaintext = ref.QrSignInCrypto.encodeMaterial(
          value.referenceMaterial(),
        );
        expect(
          value.referenceOpen(sealed.kemCiphertext, sealed.ciphertext),
          plaintext,
          reason: 'case $index',
        );
        final legacy = await const ref.QrSignInCrypto().seal(
          confirmed: ref.ConfirmedQrSignInOffer(value.referenceOffer()),
          material: value.referenceMaterial(),
        );
        expect(
          core.qrSignInOpen(
            accountId: value.accountId,
            signInId: _b64(value.signInId),
            challenge: _b64(value.challenge),
            seed: value.seed,
            kemCiphertext: legacy.kemCiphertext,
            ciphertext: legacy.ciphertext,
          ),
          plaintext,
          reason: 'case $index',
        );
      }
    },
  );

  test('substituted challenges, keys and material fail identically', () async {
    final random = Random(6907);
    for (var index = 0; index < _cases; index++) {
      final value = _Case(random);
      final otherChallenge = _b64(_bytes(random, 32));
      final otherKey = _b64(
        const XWing().publicKeyFromSeed(_bytes(random, 32)),
      );
      final malformed = _b64(_bytes(random, 1 + random.nextInt(40)));
      for (final (challenge, key) in [
        (otherChallenge, null),
        (null, otherKey),
        (malformed, null),
        (null, malformed),
      ]) {
        expect(
          _error(() => value.offer(challenge: challenge, key: key)),
          _error(() => value.referenceOffer(challenge: challenge, key: key)),
          reason: 'case $index',
        );
      }
      final (version, suite) = switch (random.nextInt(4)) {
        0 => (0, null),
        1 => (null, 'palladin-x25519-v1'),
        2 => (null, 'bad suite'),
        _ => (null, ''),
      };
      expect(
        await _sealError(
          () => const QrSignInCrypto().seal(
            confirmed: ConfirmedQrSignInOffer(value.offer()),
            material: value.material(version: version, suite: suite),
          ),
        ),
        await _sealError(
          () => const ref.QrSignInCrypto().seal(
            confirmed: ref.ConfirmedQrSignInOffer(value.referenceOffer()),
            material: value.referenceMaterial(version: version, suite: suite),
          ),
        ),
        reason: 'case $index',
      );
    }
  });

  test('a non-canonical account id is now rejected (decision 23)', () {
    final value = _Case(Random(6908));
    expect(
      () => QrSignInOffer.verify(
        accountId: value.accountId.toUpperCase(),
        scanned: QrSignInQr.parse(value.qr),
        servedChallenge: _b64(value.challenge),
        servedRecipientPublicKey: _b64(value.publicKey),
      ),
      throwsA(isA<QrSignInException>()),
    );
  });
}
