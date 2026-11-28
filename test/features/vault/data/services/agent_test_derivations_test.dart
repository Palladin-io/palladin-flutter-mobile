import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_test_derivations.dart';
import 'package:mobile_palladin/features/vault/data/services/totp_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/totp_config.dart';

void main() {
  const first = 'owl-abcdefghjkmnpqrs2345-e00d';
  const second = 'owl-zyxwvutsrqpnmkjhgf98-d4b6';

  String totpAt(String secret, int unixSeconds) => const TotpService()
      .generate(
        TotpConfig(secret: secret),
        at: DateTime.fromMillisecondsSinceEpoch(
          unixSeconds * 1000,
          isUtc: true,
        ),
      )
      .code;

  test('matches the shared password vectors', () {
    expect(
      AgentTestDerivations.passwordFromBody('abcdefghjkmnpqrs2345'),
      first,
    );
    expect(
      AgentTestDerivations.passwordFromBody('zyxwvutsrqpnmkjhgf98'),
      second,
    );
    expect(AgentTestDerivations.isValidPassword(first), isTrue);
    expect(AgentTestDerivations.isValidPassword(second), isTrue);
    expect(
      AgentTestDerivations.isValidPassword('owl-abcdefghjkmnpqrs2345-e00e'),
      isFalse,
    );
    expect(
      AgentTestDerivations.isValidPassword('owl-abcdefghjkmnpqrs234i-e00d'),
      isFalse,
    );
  });

  test('matches the shared TOTP secret and code vectors', () {
    final firstSecret = AgentTestDerivations.totpSecret(first);
    final secondSecret = AgentTestDerivations.totpSecret(second);
    expect(firstSecret, 'FKEZ74PXGJE5GEYAXHXES4LYAFJHRBPE');
    expect(secondSecret, '7K425SCPPQ47WYJZNUYOSGEQOT3H2B56');
    expect(totpAt(firstSecret, 1700000000), '836621');
    expect(totpAt(secondSecret, 1700000000), '300842');
    expect(totpAt(secondSecret, 1700000029), '969678');
  });

  test('TOTP generator matches the RFC 6238 SHA1 vector', () {
    // Base32 of the ASCII RFC secret `12345678901234567890`.
    expect(totpAt('GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ', 59), '287082');
  });

  test('matches the shared phrase and exec fingerprint vectors', () {
    expect(AgentTestDerivations.phrase(first), 'wise-heron-82');
    expect(AgentTestDerivations.phrase(second), 'wise-merlin-21');
    expect(
      AgentTestDerivations.execFingerprint('owl-exec-abcdefghjkmnpqrs23456789'),
      'dd13640e3e66',
    );
  });

  test('generated values are valid and use only the test alphabet', () {
    for (var i = 0; i < 50; i++) {
      final password = AgentTestDerivations.generatePassword();
      expect(AgentTestDerivations.isValidPassword(password), isTrue);
      final key = AgentTestDerivations.generateExecKey();
      expect(key, matches(RegExp(r'^owl-exec-[a-hjkmnp-z2-9]{24}$')));
    }
  });

  test('expected values appear only for the synthetic Entries', () {
    expect(
      AgentTestDerivations.expectedPhrase(
        url: AgentTestDerivations.loginUrl,
        password: first,
      ),
      'wise-heron-82',
    );
    expect(
      AgentTestDerivations.expectedPhrase(
        url: 'https://palladin.io/tests/login/',
        password: first,
      ),
      isNull,
    );
    expect(
      AgentTestDerivations.expectedPhrase(
        url: AgentTestDerivations.loginUrl,
        password: 'owl-abcdefghjkmnpqrs2345-e00e',
      ),
      isNull,
    );
    expect(
      AgentTestDerivations.expectedExecFingerprint(
        'owl-exec-abcdefghjkmnpqrs23456789',
      ),
      'dd13640e3e66',
    );
    expect(AgentTestDerivations.expectedExecFingerprint('sk-live-1'), isNull);
  });
}
