import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant_method.dart';

void main() {
  group('parseGrantMethods', () {
    test('parses a combined-flags string', () {
      expect(parseGrantMethods('get, exec'), [GrantMethod.get, GrantMethod.exec]);
    });

    test('is case- and whitespace-insensitive and canonically ordered', () {
      expect(parseGrantMethods('Inject,  GET'), [GrantMethod.get, GrantMethod.inject]);
    });

    test('skips unknown tokens', () {
      expect(parseGrantMethods('get, frobnicate'), [GrantMethod.get]);
    });

    test('de-duplicates', () {
      expect(parseGrantMethods('exec, exec'), [GrantMethod.exec]);
    });

    test('returns [] for null/empty', () {
      expect(parseGrantMethods(null), isEmpty);
      expect(parseGrantMethods(''), isEmpty);
      expect(parseGrantMethods('   '), isEmpty);
    });
  });

  group('serializeGrantMethods', () {
    test('serializes to PascalCase combined flags in canonical order', () {
      expect(serializeGrantMethods([GrantMethod.exec, GrantMethod.get]), 'Get, Exec');
      expect(serializeGrantMethods([GrantMethod.inject]), 'Inject');
      expect(
        serializeGrantMethods([GrantMethod.get, GrantMethod.exec, GrantMethod.inject]),
        'Get, Exec, Inject',
      );
    });

    test('keeps protocol order for the new channels regardless of display order', () {
      expect(
        serializeGrantMethods(kGrantMethodsDisplayOrder),
        'Get, Exec, Inject, Hermes, Playwright',
      );
      expect(parseGrantMethods('playwright, hermes'), [
        GrantMethod.hermes,
        GrantMethod.playwright,
      ]);
    });

    test('round-trips with parseGrantMethods', () {
      const methods = [GrantMethod.exec, GrantMethod.inject];
      expect(
        parseGrantMethods(serializeGrantMethods(methods).toLowerCase()),
        methods,
      );
    });
  });

  test('grantMethodsMask uses the protocol flag bits', () {
    expect(grantMethodsMask(const [GrantMethod.get, GrantMethod.hermes]), 17);
    expect(
      grantMethodsMask(const [
        GrantMethod.get,
        GrantMethod.inject,
        GrantMethod.hermes,
      ]),
      21,
    );
    expect(
      grantMethodsMask(const [GrantMethod.hermes, GrantMethod.playwright]),
      48,
    );
    expect(grantMethodsMask(kGrantMethodsDisplayOrder), 0x37);
  });

  test('MCP Call (bit 8) is not a delivery channel and is skipped', () {
    final methods = parseGrantMethods('Get, Exec, Inject, Call, Hermes');
    expect(methods, [
      GrantMethod.get,
      GrantMethod.exec,
      GrantMethod.inject,
      GrantMethod.hermes,
    ]);
    expect(grantMethodsMask(methods) & 8, 0);
    expect(serializeGrantMethods(methods), 'Get, Exec, Inject, Hermes');
  });
}
