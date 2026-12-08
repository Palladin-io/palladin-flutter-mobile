// Removal gate for the Dart device pairing v2 and recovery challenge v2: the
// frozen Dart implementation and the Rust core must agree.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/identity/device_pairing.dart';
import 'package:mobile_palladin/core/crypto/kem/xwing.dart';
import 'package:mobile_palladin/core/crypto/key_wrapper/key_wrapper.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'reference/dart_device_pairing.dart' as old;

const _cases = 10000;
final _random = Random(6904);

Uint8List _bytes(int length) =>
    Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

String _uuid() {
  final bytes = _bytes(16);
  bytes[6] = (bytes[6] & 0x0f) | 0x70;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

Uint8List _uuidBytes(String value) {
  final hex = value.replaceAll('-', '');
  return Uint8List.fromList([
    for (var i = 0; i < 32; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

String _outcome(Object? Function() call) {
  try {
    call();
    return 'ok';
  } on DevicePairingException catch (error) {
    return error.error.name;
  } on old.DevicePairingException catch (error) {
    return error.error.name;
  }
}

Future<String> _asyncOutcome(Future<Object?> Function() call) async {
  try {
    await call();
    return 'ok';
  } on DevicePairingException catch (error) {
    return error.error.name;
  } on old.DevicePairingException catch (error) {
    return error.error.name;
  } on ArgumentError {
    return 'argument';
  }
}

String _tamper(String value) {
  final bytes = base64Url.decode(base64Url.normalize(value));
  return switch (_random.nextInt(4)) {
    0 => _b64(Uint8List.fromList(bytes)..[_random.nextInt(bytes.length)] ^= 1),
    1 => _b64(bytes.sublist(1)),
    2 => '$value=',
    _ => value,
  };
}

void main() {
  const current = DevicePairingCrypto();
  const reference = old.DevicePairingCrypto();
  const xwing = XWing();

  test('pairing offer, SAS and deterministic envelopes are identical; '
      'tampered envelopes fail alike', () async {
    for (var i = 0; i < _cases; i++) {
      final accountId = _uuid();
      final transferId = _uuid();
      final challenge = _bytes(32);
      final seed = _bytes(32);
      final publicKey = xwing.publicKeyFromSeed(seed);
      final offer = PairingOffer.forRecipient(
        accountId: accountId,
        transferId: transferId,
        challenge: challenge,
        recipientPublicKey: publicKey,
      );
      final oldOffer = old.PairingOffer.forRecipient(
        accountId: accountId,
        transferId: transferId,
        challenge: challenge,
        recipientPublicKey: publicKey,
      );
      expect(offer.offerBytes, oldOffer.offerBytes);
      expect(offer.sas, oldOffer.sas);
      final secret = _bytes(32);
      final randomness = _bytes(64);
      final sealed = await current.seal(
        confirmed: ConfirmedPairingOffer(offer),
        recipientPublicKey: publicKey,
        accountSecret: secret,
        encapsulationRandomness: randomness,
      );
      final oldSealed = await reference.seal(
        confirmed: old.ConfirmedPairingOffer(oldOffer),
        recipientPublicKey: publicKey,
        accountSecret: secret,
        encapsulationRandomness: randomness,
      );
      expect(sealed.kemCiphertext, oldSealed.kemCiphertext);
      expect(sealed.ciphertext, oldSealed.ciphertext);
      final kem = _tamper(sealed.kemCiphertext);
      final ciphertext = _tamper(sealed.ciphertext);
      final openSeed = _random.nextInt(10) == 0 ? _bytes(32) : seed;
      final newResult = await _asyncOutcome(
        () => current.open(
          offer: offer,
          envelope: PairingEnvelope(kemCiphertext: kem, ciphertext: ciphertext),
          recipientSeed: openSeed,
        ),
      );
      final oldResult = await _asyncOutcome(
        () => reference.open(
          offer: oldOffer,
          envelope: old.PairingEnvelope(
            kemCiphertext: kem,
            ciphertext: ciphertext,
          ),
          recipientSeed: openSeed,
        ),
      );
      expect(newResult, oldResult, reason: '$kem $ciphertext');
      if (newResult == 'ok') {
        expect(
          await current.open(
            offer: offer,
            envelope: PairingEnvelope(
              kemCiphertext: kem,
              ciphertext: ciphertext,
            ),
            recipientSeed: openSeed,
          ),
          secret,
        );
      }
    }
  });

  test('randomized pairing envelopes open across implementations', () async {
    for (var i = 0; i < 1000; i++) {
      final accountId = _uuid();
      final transferId = _uuid();
      final challenge = _bytes(32);
      final seed = _bytes(32);
      final publicKey = xwing.publicKeyFromSeed(seed);
      final offer = PairingOffer.forRecipient(
        accountId: accountId,
        transferId: transferId,
        challenge: challenge,
        recipientPublicKey: publicKey,
      );
      final oldOffer = old.PairingOffer.forRecipient(
        accountId: accountId,
        transferId: transferId,
        challenge: challenge,
        recipientPublicKey: publicKey,
      );
      final secret = _bytes(32);
      final sealed = await current.seal(
        confirmed: ConfirmedPairingOffer(offer),
        recipientPublicKey: publicKey,
        accountSecret: secret,
      );
      expect(
        await reference.open(
          offer: oldOffer,
          envelope: old.PairingEnvelope(
            kemCiphertext: sealed.kemCiphertext,
            ciphertext: sealed.ciphertext,
          ),
          recipientSeed: seed,
        ),
        secret,
      );
      final oldSealed = await reference.seal(
        confirmed: old.ConfirmedPairingOffer(oldOffer),
        recipientPublicKey: publicKey,
        accountSecret: secret,
      );
      expect(
        await current.open(
          offer: offer,
          envelope: PairingEnvelope(
            kemCiphertext: oldSealed.kemCiphertext,
            ciphertext: oldSealed.ciphertext,
          ),
          recipientSeed: seed,
        ),
        secret,
      );
    }
  });

  test(
    'recovery challenge v2 opens alike, tampered packages fail alike',
    () async {
      for (var i = 0; i < _cases; i++) {
        final userId = _uuid();
        final seed = _bytes(32);
        final publicKey = xwing.publicKeyFromSeed(seed);
        final proof = _bytes(32);
        // Producer exactly as the backend writes recovery challenge v2.
        final (shared, kemCiphertext) = xwing.encapsulateDerandomized(
          publicKey,
          _bytes(64),
        );
        final user = _uuidBytes(userId);
        final key = hkdfSha256(
          ikm: shared,
          salt: Uint8List(0),
          info: Uint8List.fromList([
            ...ascii.encode('PLDNRCV2'),
            ...user,
            ...sha256.convert(publicKey).bytes,
            ...sha256.convert(kemCiphertext).bytes,
          ]),
        );
        final package = _b64([
          ...kemCiphertext,
          ...core.xchachaSeal(
            plaintext: proof,
            aad: [...ascii.encode('PLDNRCV2'), ...user],
            nonce: Uint8List(24),
            key: key,
          ),
        ]);
        final tampered = _tamper(package);
        final openUser = _random.nextInt(10) == 0 ? _uuid() : userId;
        final newResult = await _asyncOutcome(
          () => const RecoveryChallengeV2Crypto().open(
            encodedPackage: tampered,
            userId: openUser,
            memberSeed: seed,
          ),
        );
        final oldResult = await _asyncOutcome(
          () => const old.RecoveryChallengeV2Crypto().open(
            encodedPackage: tampered,
            userId: openUser,
            memberSeed: seed,
          ),
        );
        expect(newResult, oldResult, reason: tampered);
        if (tampered == package && openUser == userId) {
          expect(
            await const RecoveryChallengeV2Crypto().open(
              encodedPackage: package,
              userId: userId,
              memberSeed: seed,
            ),
            proof,
          );
        }
      }
    },
  );

  test('pairing QR binding checks are unchanged', () {
    for (var i = 0; i < 1000; i++) {
      final transferId = _uuid();
      final key = xwing.publicKeyFromSeed(_bytes(32));
      final raw = i.isEven
          ? PairingQr.recipientShows(transferId, key)
          : PairingQr.senderShows(transferId, _bytes(32));
      expect(
        raw,
        i.isEven ? old.PairingQr.recipientShows(transferId, key) : raw,
      );
      expect(
        _outcome(() => PairingQr.parse(raw)),
        _outcome(() => old.PairingQr.parse(raw)),
      );
    }
  });
}
