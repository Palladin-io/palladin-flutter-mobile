import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/storage/account_secret_store.dart';
import 'package:mobile_palladin/core/storage/device_secure_storage.dart';

typedef _Item = ({String value, Map<String, String> options});

/// Models Keychain items per explicit access group (`null` = no group,
/// i.e. the Android backend or the iOS default-group query).
class _Keychain extends Fake implements FlutterSecureStorage {
  final items = <(String?, String), _Item>{};
  final failDeleteInGroups = <String>{};
  final dropWritesInGroups = <String>{};

  static Map<String, String> _options(IOSOptions? options) =>
      options?.toMap() ?? const {};

  static String? _group(IOSOptions? options) => _options(options)['groupId'];

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => items[(_group(iOptions), key)]?.value;

  @override
  Future<Map<String, String>> readAll({
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final group = _group(iOptions);
    return {
      for (final entry in items.entries)
        if (entry.key.$1 == group) entry.key.$2: entry.value.value,
    };
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final group = _group(iOptions);
    if (dropWritesInGroups.contains(group)) return;
    items[(group, key)] = (value: value!, options: _options(iOptions));
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final group = _group(iOptions);
    if (failDeleteInGroups.contains(group)) {
      throw PlatformException(code: 'Unexpected security result code');
    }
    items.remove((group, key));
  }
}

void main() {
  const accountId = '00112233-4455-4677-8899-AABBCCDDEEFF';
  const groups = AccountSecretKeychainGroups(
    shared: 'TEAM.io.palladin.mobile.local.secret-key',
    legacy: 'TEAM.io.palladin.mobile.local',
  );
  final key = AccountSecretStore.itemKey(accountId);
  final secret = Uint8List.fromList(List.generate(32, (i) => i + 1));
  final older = Uint8List.fromList(List.filled(32, 7));
  String encode(Uint8List bytes) => base64Url.encode(bytes).replaceAll('=', '');

  late _Keychain keychain;
  AccountSecretStore iosStore() => AccountSecretStore(
    storage: keychain,
    iosKeychainGroups: () async => groups,
  );
  void seedLegacy(String itemKey, String value) =>
      keychain.items[(groups.legacy, itemKey)] = (
        value: value,
        options: const {'accessibility': 'first_unlock_this_device'},
      );

  setUp(() => keychain = _Keychain());

  group('iOS dedicated Secret Key access group', () {
    test(
      'writes only into the shared group as a this-device-only item',
      () async {
        await iosStore().write(accountId, secret);

        expect(keychain.items.keys, [(groups.shared, key)]);
        final options = keychain.items[(groups.shared, key)]!.options;
        expect(options['groupId'], groups.shared);
        expect(options['accessibility'], 'unlocked_this_device');
        expect(options['synchronizable'], 'false');
        expect(await iosStore().read(accountId), secret);
      },
    );

    test('write replaces a stale legacy copy', () async {
      seedLegacy(key, encode(older));

      await iosStore().write(accountId, secret);

      expect(keychain.items.containsKey((groups.legacy, key)), isFalse);
      expect(await iosStore().read(accountId), secret);
    });

    test('delete removes the shared and the legacy item', () async {
      seedLegacy(key, encode(older));
      keychain.items[(groups.shared, key)] = (
        value: encode(secret),
        options: const {},
      );

      await iosStore().delete(accountId);

      expect(keychain.items, isEmpty);
    });

    test(
      'delete still removes the shared item when legacy cleanup fails',
      () async {
        seedLegacy(key, encode(older));
        keychain.items[(groups.shared, key)] = (
          value: encode(secret),
          options: const {},
        );
        keychain.failDeleteInGroups.add(groups.legacy);

        await expectLater(
          iosStore().delete(accountId),
          throwsA(isA<PlatformException>()),
        );

        expect(keychain.items.containsKey((groups.shared, key)), isFalse);
      },
    );

    test(
      'an unresolved access group fails closed instead of using defaults',
      () async {
        final store = AccountSecretStore(
          storage: keychain,
          iosKeychainGroups: () async =>
              throw StateError('missing keychain group'),
        );
        await expectLater(store.read(accountId), throwsStateError);
        await expectLater(store.write(accountId, secret), throwsStateError);
        expect(keychain.items, isEmpty);
      },
    );
  });

  group('legacy Keychain migration', () {
    test(
      'moves only Secret Key items into the shared group, then deletes them',
      () async {
        seedLegacy(key, encode(secret));
        seedLegacy('palladin.refresh-token', 'unrelated');

        await iosStore().migrateLegacyKeychainItems();

        expect(keychain.items[(groups.shared, key)]!.value, encode(secret));
        expect(
          keychain.items[(groups.shared, key)]!.options['accessibility'],
          'unlocked_this_device',
        );
        expect(keychain.items.containsKey((groups.legacy, key)), isFalse);
        expect(
          keychain.items[(groups.legacy, 'palladin.refresh-token')]!.value,
          'unrelated',
        );
        expect(
          keychain.items.containsKey((groups.shared, 'palladin.refresh-token')),
          isFalse,
        );
      },
    );

    test('a crash between the shared write and the legacy delete is repaired on the next launch', () async {
      seedLegacy(key, encode(secret));
      keychain.failDeleteInGroups.add(groups.legacy);

      await expectLater(
        iosStore().migrateLegacyKeychainItems(),
        throwsA(isA<PlatformException>()),
      );
      expect(keychain.items[(groups.shared, key)]!.value, encode(secret));
      expect(keychain.items[(groups.legacy, key)]!.value, encode(secret));

      keychain.failDeleteInGroups.clear();
      await iosStore().migrateLegacyKeychainItems();

      expect(keychain.items.keys, [(groups.shared, key)]);
      expect(await iosStore().read(accountId), secret);
    });

    test('a shared item written after the update wins over legacy', () async {
      seedLegacy(key, encode(older));
      keychain.items[(groups.shared, key)] = (
        value: encode(secret),
        options: const {},
      );

      await iosStore().migrateLegacyKeychainItems();

      expect(keychain.items.keys, [(groups.shared, key)]);
      expect(await iosStore().read(accountId), secret);
    });

    test('an unverified shared write keeps the legacy item', () async {
      seedLegacy(key, encode(secret));
      keychain.dropWritesInGroups.add(groups.shared);

      await expectLater(
        iosStore().migrateLegacyKeychainItems(),
        throwsStateError,
      );

      expect(keychain.items.keys, [(groups.legacy, key)]);
    });

    test('read migrates a legacy item that startup did not reach', () async {
      seedLegacy(key, encode(secret));

      expect(await iosStore().read(accountId), secret);

      expect(keychain.items.keys, [(groups.shared, key)]);
    });
  });

  test('Android keeps the single default-backend item', () async {
    final store = AccountSecretStore(storage: keychain);

    await store.write(accountId, secret);
    await store.migrateLegacyKeychainItems();

    expect(keychain.items.keys, [(null, key)]);
    expect(await store.read(accountId), secret);
    await store.delete(accountId);
    expect(keychain.items, isEmpty);
  });

  group('native access group resolution', () {
    const channel = MethodChannel('io.palladin.mobile/autofill');
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    void answer(Map<String, Object?> value) =>
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'accountSecretKeychainGroups');
          return value;
        });

    test('reads the signed per-flavor groups', () async {
      answer({'shared': groups.shared, 'legacy': groups.legacy});

      final resolved = await AccountSecretKeychainGroups.fromNative();

      expect(resolved.shared, groups.shared);
      expect(resolved.legacy, groups.legacy);
    });

    for (final (name, value) in [
      ('missing', {'legacy': groups.legacy}),
      (
        'unexpanded',
        {
          'shared': r'$(AppIdentifierPrefix)x.secret-key',
          'legacy': groups.legacy,
        },
      ),
      ('general app group', {'shared': groups.legacy, 'legacy': groups.legacy}),
      (
        'not a Secret Key group',
        {'shared': 'TEAM.io.palladin.mobile', 'legacy': groups.legacy},
      ),
    ]) {
      test('rejects a $name shared group', () async {
        answer(value);
        await expectLater(
          AccountSecretKeychainGroups.fromNative(),
          throwsStateError,
        );
      });
    }
  });

  test('Android keeps the Secret Key outside the session token file', () {
    // SecureTokenStorage.clearAll deletes every item in deviceSecureStorage.
    expect(
      accountSecretStorage.aOptions.toMap()['sharedPreferencesName'],
      isNot(deviceSecureStorage.aOptions.toMap()['sharedPreferencesName']),
    );
  });
}
