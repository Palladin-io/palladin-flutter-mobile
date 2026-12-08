// Removal gate for the Dart Secret Key codec and identity KDF framing: the
// frozen Dart implementation and the Rust core must agree.
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/identity/secret_key_codec.dart';
import 'package:mobile_palladin/features/unlock/data/services/identity_kdf_service.dart';

import 'reference/dart_identity_kdf_service.dart' as old_kdf;
import 'reference/dart_secret_key_codec.dart' as old;

const _cases = 10000;
final _random = Random(6907);

Uint8List _bytes(int length) =>
    Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

String _uuid() {
  final bytes = _bytes(16);
  bytes[6] = (bytes[6] & 0x0f) | (_random.nextBool() ? 0x40 : 0x70);
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String _password() => String.fromCharCodes(
  List.generate(_random.nextInt(48), (_) => 0x20 + _random.nextInt(0x2fff)),
);

String _outcome(Object? Function() call) {
  try {
    final value = call();
    return value is Uint8List ? value.join(',') : '$value';
  } on SecretKeyFormatException catch (error) {
    return error.error.name;
  } on old.SecretKeyFormatException catch (error) {
    return error.error.name;
  }
}

String _mutate(String display) {
  final chars = display.split('');
  switch (_random.nextInt(8)) {
    case 0:
      final index = 5 + _random.nextInt(chars.length - 5);
      if (chars[index] != '-') {
        chars[index] = '0123456789ABCDEFGHJKMNPQRSTVWXYZ'[_random.nextInt(32)];
      }
    case 1:
      return display.toLowerCase();
    case 2:
      return display.replaceAll('-', ' ');
    case 3:
      return display.replaceAll('0', 'O').replaceAll('1', 'l');
    case 4:
      return display.substring(0, display.length - 1);
    case 5:
      return 'PSK1${display.substring(4)}';
    default:
      return display;
  }
  return chars.join();
}

void main() {
  test('Secret Key display and Emergency Kit QR agree', () {
    for (var i = 0; i < _cases; i++) {
      final accountId = _uuid();
      final secret = _bytes(32);
      final display = SecretKeyCodec.format(accountId, secret);
      expect(display, old.SecretKeyCodec.format(accountId, secret));
      final input = _mutate(display);
      final parseAs = _random.nextInt(10) == 0 ? _uuid() : accountId;
      expect(
        _outcome(() => SecretKeyCodec.parse(parseAs, input)),
        _outcome(() => old.SecretKeyCodec.parse(parseAs, input)),
        reason: input,
      );
      final kit = SecretKeyCodec.emergencyKitQr(accountId, secret);
      expect(kit, old.SecretKeyCodec.emergencyKitQr(accountId, secret));
      final scanned = switch (_random.nextInt(5)) {
        0 => '$kit=',
        1 => kit.replaceFirst('v1', 'v2'),
        2 => kit.substring(0, kit.length - 2),
        _ => kit,
      };
      final expected = _random.nextInt(8) == 0 ? _uuid() : accountId;
      expect(
        _outcome(() => SecretKeyCodec.parseEmergencyKitQr(expected, scanned)),
        _outcome(
          () => old.SecretKeyCodec.parseEmergencyKitQr(expected, scanned),
        ),
        reason: scanned,
      );
    }
  });

  test('identity KDF prehash and outputs from root agree (v1 and v2)', () {
    final current = IdentityKdfService();
    final reference = old_kdf.IdentityKdfService();
    for (var i = 0; i < _cases; i++) {
      final accountId = _uuid();
      final salt = _bytes(16);
      final root = _bytes(32);
      final secret = _bytes(32);
      final password = _password();
      expect(
        current.passwordPrehashV2(password: password, accountSecret: secret),
        reference.passwordPrehashV2(password: password, accountSecret: secret),
      );
      final v2 = current.deriveV2OutputsFromRoot(
        accountRoot: root,
        accountId: accountId,
        kdfSalt: salt,
      );
      final oldV2 = reference.deriveV2OutputsFromRoot(
        accountRoot: root,
        accountId: accountId,
        kdfSalt: salt,
      );
      expect(v2.authCredential, oldV2.authCredential);
      expect(v2.masterKey, oldV2.masterKey);
      final v1 = current.deriveOutputsFromRoot(
        accountRoot: root,
        accountId: accountId,
        kdfSalt: salt,
      );
      final oldV1 = reference.deriveOutputsFromRoot(
        accountRoot: root,
        accountId: accountId,
      );
      expect(v1.authCredential, oldV1.authCredential);
      expect(v1.masterKey, oldV1.masterKey);
    }
  });

  test('full identity KDF v1/v2 (Argon2id) agree', () async {
    final current = IdentityKdfService();
    final reference = old_kdf.IdentityKdfService();
    for (var i = 0; i < 100; i++) {
      final accountId = _uuid();
      final salt = _bytes(16);
      final secret = _bytes(32);
      final password = _password();
      final v2 = await current.deriveV2(
        password: password,
        accountId: accountId,
        kdfSalt: salt,
        accountSecret: secret,
      );
      final oldV2 = await reference.deriveV2(
        password: password,
        accountId: accountId,
        kdfSalt: salt,
        accountSecret: secret,
      );
      expect(v2.masterKey, oldV2.masterKey);
      expect(v2.authCredential, oldV2.authCredential);
      if (password.isEmpty) continue;
      final v1 = await current.derive(
        password: password,
        accountId: accountId,
        kdfSalt: salt,
      );
      final oldV1 = await reference.derive(
        password: password,
        accountId: accountId,
        kdfSalt: salt,
      );
      expect(v1.masterKey, oldV1.masterKey);
    }
  });
}
