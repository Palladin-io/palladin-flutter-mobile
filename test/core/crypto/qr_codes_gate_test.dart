import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/identity/device_pairing.dart';
import 'package:mobile_palladin/core/crypto/identity/qr_sign_in.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'reference/reference_qr_codes.dart';

/// CVT-690 gate: QR sign-in and device-pairing codes parsed and encoded by
/// the core against the pre-switch Dart logic, 10 000 random cases each.
void main() {
  final random = Random(690);
  Uint8List bytes(int length) =>
      Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
  String b64(List<int> value) => base64Url.encode(value).replaceAll('=', '');

  String segment() => switch (random.nextInt(8)) {
    0 => b64(bytes(16)),
    1 => b64(bytes(32)),
    2 => b64(bytes(random.nextInt(40))),
    3 => '${b64(bytes(32))}=',
    4 => b64(bytes(32)).replaceFirst(RegExp('.\$'), '+'),
    5 => '',
    6 => b64(bytes(31)),
    _ => String.fromCharCodes(
      List.generate(random.nextInt(50), (_) => 32 + random.nextInt(95)),
    ),
  };

  String mutate(String value) {
    if (value.isEmpty || random.nextInt(3) != 0) return value;
    final chars = value.split('');
    final index = random.nextInt(chars.length);
    switch (random.nextInt(4)) {
      case 0:
        chars[index] = String.fromCharCode(32 + random.nextInt(95));
      case 1:
        chars.removeAt(index);
      case 2:
        chars.insert(index, '.');
      default:
        return '$value${segment()}';
    }
    return chars.join();
  }

  test('QR sign-in codes: 10 000 random payloads parse alike', () {
    var accepted = 0;
    for (var i = 0; i < 10000; i++) {
      final payload = mutate(
        [
              'palladin-qr-sign-in:v1:',
              'palladin-pair:v2:r:',
              'palladin-qr-sign-in:v2:',
              '',
            ][random.nextInt(4)] +
            [
              for (var part = 0; part < 1 + random.nextInt(4); part++)
                random.nextInt(4) == 0
                    ? segment()
                    : b64(bytes(part == 0 ? 16 : 32)),
            ].join('.'),
      );
      final reference = ReferenceQrCodes.parseQrSignIn(payload);
      QrSignInQr? parsed;
      try {
        parsed = QrSignInQr.parse(payload);
      } on QrSignInException {
        parsed = null;
      }
      expect(parsed == null, reference == null, reason: payload);
      if (parsed != null) {
        expect(parsed.signInId, reference!.$1, reason: payload);
        accepted++;
      }
    }
    expect(accepted, greaterThan(200));
  });

  test('pairing codes: 10 000 random payloads parse alike', () {
    var accepted = 0;
    for (var i = 0; i < 10000; i++) {
      final payload = mutate(
        [
              'palladin-pair:v2:r:',
              'palladin-pair:v2:s:',
              'palladin-pair:v1:r:',
              'palladin-qr-sign-in:v1:',
            ][random.nextInt(4)] +
            [
              for (var part = 0; part < 1 + random.nextInt(3); part++)
                random.nextInt(4) == 0
                    ? segment()
                    : b64(bytes(part == 0 ? 16 : 32)),
            ].join('.'),
      );
      final reference = ReferenceQrCodes.parsePairing(payload);
      PairingQr? parsed;
      try {
        parsed = PairingQr.parse(payload);
      } on DevicePairingException {
        parsed = null;
      }
      expect(parsed == null, reference == null, reason: payload);
      if (parsed != null) {
        expect(
          parsed.role == PairingQrRole.recipientShows
              ? 'recipient-shows-qr'
              : 'sender-shows-qr',
          reference!.$1,
        );
        expect(b64(parsed.binding), reference.$3);
        accepted++;
      }
    }
    expect(accepted, greaterThan(200));
  });

  test('pairing codes and key digests: 10 000 random encodings alike', () {
    for (var i = 0; i < 10000; i++) {
      final transferBytes = bytes(16);
      final hex = transferBytes
          .map((value) => value.toRadixString(16).padLeft(2, '0'))
          .join();
      final transferId =
          '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
          '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
          '${hex.substring(20)}';
      if (i.isEven) {
        final key = bytes(1216);
        expect(
          PairingQr.recipientShows(transferId, key),
          ReferenceQrCodes.recipientShows(transferBytes, key),
        );
        expect(
          core.qrSignInRecipientKeyDigest(recipientPublicKey: key),
          ReferenceQrCodes.digest(key),
        );
      } else {
        final challenge = bytes(32);
        expect(
          PairingQr.senderShows(transferId, challenge),
          ReferenceQrCodes.senderShows(transferBytes, challenge),
        );
      }
    }
  });
}
