import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Shared synthetic Agent test derivations (landing, web and mobile).
///
/// The values are synthetic test credentials. The phrase and fingerprint are
/// computed locally from the decrypted Entry and are never sent anywhere.
abstract final class AgentTestDerivations {
  static const alphabet = 'abcdefghjkmnpqrstuvwxyz23456789';
  static const loginUrl = 'https://palladin.io/tests/login';
  static const username = 'agent@tests.palladin.io';
  static const totpIssuer = 'Palladin Tests';
  static const totpLabel = '2FA';
  static const execKeyPrefix = 'owl-exec-';

  static const _adjectives = [
    'brave', 'calm', 'clever', 'cosmic', 'curious', 'daring', 'eager', //
    'gentle', 'golden', 'happy', 'jolly', 'keen', 'lucky', 'mighty',
    'nimble', 'noble', 'patient', 'quick', 'quiet', 'rapid', 'sharp',
    'silent', 'silver', 'sleepy', 'snowy', 'steady', 'sunny', 'swift',
    'tidy', 'wise', 'witty', 'zesty',
  ];
  static const _birds = [
    'albatross', 'condor', 'crane', 'crow', 'eagle', 'egret', 'falcon', //
    'finch', 'flamingo', 'gull', 'harrier', 'hawk', 'heron', 'hoopoe',
    'ibis', 'jay', 'kestrel', 'kingfisher', 'kite', 'lark', 'magpie',
    'merlin', 'osprey', 'owl', 'parrot', 'pelican', 'puffin', 'raven',
    'robin', 'sparrow', 'tern', 'wren',
  ];
  static final _password = RegExp(r'^owl-([a-hjkmnp-z2-9]{20})-([0-9a-f]{4})$');

  static String checksum(String body) =>
      _sha256('palladin-agent-test:password:$body').toString().substring(0, 4);

  static String passwordFromBody(String body) => 'owl-$body-${checksum(body)}';

  static String generatePassword([Random? random]) =>
      passwordFromBody(_randomText(20, random));

  static String generateExecKey([Random? random]) =>
      '$execKeyPrefix${_randomText(24, random)}';

  static bool isValidPassword(String password) {
    final match = _password.firstMatch(password);
    return match != null && checksum(match.group(1)!) == match.group(2);
  }

  /// RFC 4648 base32 (no padding) of the first 20 digest bytes.
  static String totpSecret(String password) => _base32(
    _sha256('palladin-agent-test:totp:$password').bytes.sublist(0, 20),
  );

  static String phrase(String password) {
    final h = _sha256('palladin-agent-test:login:$password').bytes;
    final number = ((h[2] << 8) | h[3]) % 100;
    return '${_adjectives[h[0] % 32]}-${_birds[h[1] % 32]}-'
        '${number.toString().padLeft(2, '0')}';
  }

  static String execFingerprint(String key) =>
      sha256.convert(utf8.encode(key)).toString().substring(0, 12);

  static String? expectedPhrase({
    required String url,
    required String password,
  }) => url == loginUrl && isValidPassword(password) ? phrase(password) : null;

  static String? expectedExecFingerprint(String keyValue) =>
      keyValue.startsWith(execKeyPrefix) ? execFingerprint(keyValue) : null;

  static Digest _sha256(String value) => sha256.convert(utf8.encode(value));

  static String _randomText(int length, Random? random) {
    final source = random ?? Random.secure();
    return String.fromCharCodes(
      List.generate(
        length,
        (_) => alphabet.codeUnitAt(source.nextInt(alphabet.length)),
      ),
    );
  }

  static String _base32(List<int> bytes) {
    const symbols = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
    final output = StringBuffer();
    var buffer = 0;
    var bits = 0;
    for (final byte in bytes) {
      buffer = (buffer << 8) | byte;
      bits += 8;
      while (bits >= 5) {
        bits -= 5;
        output.write(symbols[(buffer >> bits) & 0x1f]);
      }
      buffer &= (1 << bits) - 1;
    }
    if (bits > 0) output.write(symbols[(buffer << (5 - bits)) & 0x1f]);
    return output.toString();
  }
}
