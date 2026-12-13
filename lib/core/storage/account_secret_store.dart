import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Signed per-flavor iOS Keychain access groups for the Secret Key.
///
/// [shared] is the dedicated `<team>.<bundle>.secret-key` group that only the
/// app and its Credential Provider are entitled to; it holds nothing but
/// Secret Key items. [legacy] is the app's default group, where releases
/// before CVT-690 stored the item; it is only read for migration and deleted.
final class AccountSecretKeychainGroups {
  const AccountSecretKeychainGroups({
    required this.shared,
    required this.legacy,
  });

  final String shared;
  final String legacy;

  static const _channel = MethodChannel('io.palladin.mobile/autofill');

  /// Reads both groups from the signed Info.plist. A missing or unexpanded
  /// value fails closed rather than falling back to the default group.
  static Future<AccountSecretKeychainGroups> fromNative() async {
    final value = await _channel.invokeMapMethod<String, Object?>(
      'accountSecretKeychainGroups',
    );
    final shared = value?['shared'];
    final legacy = value?['legacy'];
    bool valid(Object? group) =>
        group is String && group.isNotEmpty && !group.contains(r'$(');
    if (!valid(shared) ||
        !valid(legacy) ||
        shared == legacy ||
        !(shared as String).endsWith('.secret-key')) {
      throw StateError('Secret Key Keychain group is not configured');
    }
    return AccountSecretKeychainGroups(
      shared: shared,
      legacy: legacy as String,
    );
  }
}

/// Android keeps the Secret Key in its own encrypted preferences file so bulk
/// session cleanup (`SecureTokenStorage.clearAll` after a 401 or failed
/// refresh) never deletes it. iOS ignores these options.
const accountSecretStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(
    encryptedSharedPreferences: true,
    sharedPreferencesName: 'palladin_account_secret',
  ),
);

/// Trusted-device copy of the Secret Key (`identity-kdf/v3`
/// `deviceAssistance.mobileHardwareWrapper`).
///
/// This is the protocol's explicit exception to the no-persistent-keys rule:
/// the Secret Key alone opens nothing without the master password. It does not
/// extend the separate biometric master-key persistence. iOS keeps it in a
/// this-device-only, non-synchronizable Keychain item in the dedicated
/// Secret Key access group shared only with the Credential Provider; Android
/// in EncryptedSharedPreferences (Keystore AES-256-GCM), which the data
/// extraction rules exclude from backup and device transfer.
class AccountSecretStore {
  AccountSecretStore({
    this._storage = accountSecretStorage,
    Future<AccountSecretKeychainGroups> Function()? iosKeychainGroups,
  }) : _iosKeychainGroups =
           iosKeychainGroups ??
           (defaultTargetPlatform == TargetPlatform.iOS
               ? AccountSecretKeychainGroups.fromNative
               : null);

  final FlutterSecureStorage _storage;
  final Future<AccountSecretKeychainGroups> Function()? _iosKeychainGroups;
  Future<AccountSecretKeychainGroups>? _groups;
  Future<void> _tail = Future.value();

  static const _itemPrefix = 'palladin.account-secret.';

  /// Pre-CVT-690 item options; Android ignores iOS options entirely.
  static const _legacyAccessibility =
      KeychainAccessibility.first_unlock_this_device;
  static const _defaultOptions = IOSOptions(
    accessibility: _legacyAccessibility,
    synchronizable: false,
  );

  static String itemKey(String accountId) =>
      '$_itemPrefix${accountId.toLowerCase()}';

  Future<Uint8List?> read(String accountId) => _serialized(() async {
    final groups = await _resolveGroups();
    final key = itemKey(accountId);
    if (groups == null) {
      return _decode(await _storage.read(key: key, iOptions: _defaultOptions));
    }
    final shared = await _storage.read(key: key, iOptions: _shared(groups));
    if (shared != null) return _decode(shared);
    final legacy = await _storage.read(key: key, iOptions: _legacy(groups));
    if (legacy == null) return null;
    try {
      await _moveLegacy(groups, key, legacy);
    } catch (_) {
      // The verified legacy copy stays in place; the next launch retries.
    }
    return _decode(legacy);
  });

  Future<void> write(String accountId, Uint8List accountSecret) {
    if (accountSecret.length != 32) {
      throw ArgumentError('Secret Key must be 32 bytes');
    }
    final value = base64Url.encode(accountSecret).replaceAll('=', '');
    return _serialized(() async {
      final groups = await _resolveGroups();
      final key = itemKey(accountId);
      if (groups == null) {
        await _storage.write(key: key, value: value, iOptions: _defaultOptions);
        return;
      }
      await _storage.write(key: key, value: value, iOptions: _shared(groups));
      await _storage.delete(key: key, iOptions: _legacy(groups));
    });
  }

  /// Sign-out, forget-this-device, recovery and account deletion.
  Future<void> delete(String accountId) => _serialized(() async {
    final groups = await _resolveGroups();
    final key = itemKey(accountId);
    if (groups == null) {
      await _storage.delete(key: key, iOptions: _defaultOptions);
      return;
    }
    Object? failure;
    StackTrace? trace;
    for (final options in [_shared(groups), _legacy(groups)]) {
      try {
        await _storage.delete(key: key, iOptions: options);
      } catch (error, stackTrace) {
        failure ??= error;
        trace ??= stackTrace;
      }
    }
    if (failure != null) Error.throwWithStackTrace(failure, trace!);
  });

  /// Moves every pre-CVT-690 iOS item into the shared group. Idempotent and
  /// crash-safe: the legacy item is deleted only after the shared copy is
  /// verified, so an interrupted run is completed by the next launch.
  Future<void> migrateLegacyKeychainItems() => _serialized(() async {
    final groups = await _resolveGroups();
    if (groups == null) return;
    final legacyItems = await _storage.readAll(iOptions: _legacy(groups));
    for (final MapEntry(:key, :value) in legacyItems.entries) {
      if (key.startsWith(_itemPrefix)) await _moveLegacy(groups, key, value);
    }
  });

  Future<void> _moveLegacy(
    AccountSecretKeychainGroups groups,
    String key,
    String legacyValue,
  ) async {
    // After the update every write goes to the shared group, so an existing
    // shared item is newer than (or equal to) the legacy copy.
    if (await _storage.read(key: key, iOptions: _shared(groups)) == null) {
      await _storage.write(
        key: key,
        value: legacyValue,
        iOptions: _shared(groups),
      );
      if (await _storage.read(key: key, iOptions: _shared(groups)) !=
          legacyValue) {
        throw StateError('Secret Key migration could not be verified');
      }
    }
    await _storage.delete(key: key, iOptions: _legacy(groups));
  }

  static IOSOptions _shared(AccountSecretKeychainGroups groups) => IOSOptions(
    groupId: groups.shared,
    accessibility: KeychainAccessibility.unlocked_this_device,
    synchronizable: false,
  );

  static IOSOptions _legacy(AccountSecretKeychainGroups groups) => IOSOptions(
    groupId: groups.legacy,
    accessibility: _legacyAccessibility,
    synchronizable: false,
  );

  Future<AccountSecretKeychainGroups?> _resolveGroups() async {
    final resolve = _iosKeychainGroups;
    if (resolve == null) return null;
    final pending = _groups ??= resolve();
    try {
      return await pending;
    } catch (_) {
      _groups = null;
      rethrow;
    }
  }

  /// Keeps read-migrate and write/delete from interleaving, so a migration
  /// can never overwrite a Secret Key written concurrently.
  Future<T> _serialized<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  static Uint8List? _decode(String? value) {
    if (value == null) return null;
    try {
      final bytes = Uint8List.fromList(
        base64Url.decode(base64Url.normalize(value)),
      );
      if (bytes.length == 32) return bytes;
      bytes.fillRange(0, bytes.length, 0);
    } on FormatException {
      // A corrupt item is treated as absent and replaced on next sign-in.
    }
    return null;
  }
}
