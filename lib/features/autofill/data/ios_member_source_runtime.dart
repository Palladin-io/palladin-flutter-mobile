import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../core/crypto/member_key_authority.dart';
import '../../grants/data/datasources/grants_remote_datasource.dart';
import '../../unlock/data/services/identity_kdf_service.dart';
import '../../unlock/data/services/unlock_crypto_service.dart';
import '../../vault/data/datasources/entry_remote_datasource.dart';
import '../../vault/data/datasources/member_sync_remote_datasource.dart';
import '../../vault/data/datasources/vault_remote_datasource.dart';
import '../../vault/data/models/member_sync_models.dart';
import '../../vault/data/services/canonical_entry_detail_service.dart';
import '../../vault/data/services/entry_v2_crypto_service.dart';
import '../../vault/data/services/local_current_entry_service.dart';
import '../../vault/data/services/member_sync_cache.dart';
import '../../vault/data/services/member_sync_service.dart';
import '../../vault/data/services/member_sync_session_authority_provider.dart';
import '../../vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import '../../vault/data/services/vault_rotation_crypto_service.dart';
import '../../vault/domain/entities/vault_performance_budget.dart';
import 'autofill_credential_source.dart';
import 'autofill_extension_session.dart';
import 'autofill_mutation_notifier.dart';
import 'autofill_request_controller.dart';
import 'passkey_credential_source.dart';
import 'credential_provider_client.dart';
import 'passkey_extension_session.dart';
import 'passkey_registration_extension_session.dart';

enum IosMemberSourceFailure { unavailable, invalidated, networkDisabled }

final class IosMemberSourceException implements Exception {
  const IosMemberSourceException(this.kind);
  final IosMemberSourceFailure kind;
}

/// A read-only canonical-source session for one native credential request.
/// No app bootstrap, account storage, analytics or network client is started.
final class IosMemberSourceRuntime {
  IosMemberSourceRuntime._(this._database, this._memberSync, this._offlineDio);

  final Database _database;
  final MemberSyncService _memberSync;
  final Dio _offlineDio;
  late final AutoFillExtensionSession session;
  PasskeyExtensionSession? _passkeySession;
  PasskeyRegistrationExtensionSession? _registrationSession;

  /// The session of a `PASSKEY_REGISTRATION` request.
  PasskeyRegistrationExtensionSession get registrationSession =>
      _registrationSession ??
      (throw const IosMemberSourceException(
        IosMemberSourceFailure.invalidated,
      ));

  /// The passkey session of a `PASSKEY` request; credential requests have none.
  PasskeyExtensionSession get passkeySession =>
      _passkeySession ??
      (throw const IosMemberSourceException(
        IosMemberSourceFailure.invalidated,
      ));

  Future<List<Map<String, Object?>>> candidates() =>
      _registrationSession?.candidates() ??
      _passkeySession?.candidates() ??
      session.candidates();
  // Owned here; the session and the Member index only borrow it.
  core.SecretKeyHandle? _memberPrivateKey;
  bool _closed = false;
  int _revision = 0;

  static Future<IosMemberSourceRuntime> open({
    required Map<dynamic, dynamic> arguments,
    required Future<bool> Function() validateNative,
    required Future<void> Function(Map<String, Object?>) completeNative,

    /// Native read of this account's Secret Key from the dedicated shared
    /// Keychain group; used only by the password path.
    required Future<Uint8List?> Function() readAccountSecret,

    /// The unlocked account's device key binding and its native signer; used
    /// only by a passkey registration.
    Future<ProviderDeviceKeyBinding?> Function()? readProviderKey,
    Future<Uint8List> Function(Uint8List message)? signWithProviderKey,
    EntryV2CryptoService? entryCrypto,
  }) async {
    final incomingKey = arguments.remove('masterKey');
    final password = arguments.remove('masterPassword');
    Uint8List? accountSecret;
    Database? database;
    IosMemberSourceRuntime? runtime;
    UnlockResult? unlocked;
    Dio? offlineDio;
    try {
      if (!await validateNative()) {
        throw const IosMemberSourceException(
          IosMemberSourceFailure.invalidated,
        );
      }
      final databasePath = arguments['databasePath'];
      if (databasePath is! String ||
          !path.isAbsolute(databasePath) ||
          path.basename(databasePath) != 'vault_member_sync.db' ||
          await FileSystemEntity.type(databasePath, followLinks: false) !=
              FileSystemEntityType.file) {
        throw const IosMemberSourceException(
          IosMemberSourceFailure.unavailable,
        );
      }
      database = await openDatabase(
        databasePath,
        readOnly: true,
        singleInstance: false,
      );
      if (await database.getVersion() != 2) {
        throw const IosMemberSourceException(
          IosMemberSourceFailure.unavailable,
        );
      }
      final rawRequest = arguments['request'] as Map;
      final passkeyRequest = rawRequest['mode'] == 'PASSKEY'
          ? PasskeyProviderRequest.parse(rawRequest)
          : null;
      final registrationRequest = rawRequest['mode'] == 'PASSKEY_REGISTRATION'
          ? PasskeyRegistrationProviderRequest.parse(rawRequest)
          : null;
      final request = passkeyRequest == null && registrationRequest == null
          ? AutoFillRequest.parse(rawRequest)
          : null;
      final rawClaims = arguments['claims'] as Map;
      final claims = MemberSyncSessionAuthority(
        principalId: rawClaims['principalId'] as String,
        organizationId: rawClaims['organizationId'] as String,
        organizationMembershipGeneration:
            rawClaims['organizationMembershipGeneration'] as String,
        offlinePolicy: rawClaims['offlinePolicy'] as String,
        offlinePolicyVersion: rawClaims['offlinePolicyVersion'] as int,
      );
      // A passkey save needs the device key of exactly this account; check
      // before any key is derived.
      final binding = registrationRequest == null
          ? null
          : await readProviderKey?.call();
      final sign = signWithProviderKey;
      if (registrationRequest != null &&
          (binding == null ||
              sign == null ||
              binding.userId.toLowerCase() !=
                  claims.principalId.toLowerCase() ||
              binding.organizationId.toLowerCase() !=
                  claims.organizationId.toLowerCase())) {
        throw const IosMemberSourceException(
          IosMemberSourceFailure.unavailable,
        );
      }
      final account = arguments['accountUnlock'] as Map;
      // The authenticated account projection is the only Member key version
      // authority here; a record without it fails closed before any key is
      // derived, until an online unlock rewrites it.
      final memberKeyVersion = account['memberKeyVersion'];
      if (memberKeyVersion is! int || memberKeyVersion < 1) {
        throw const IosMemberSourceException(
          IosMemberSourceFailure.unavailable,
        );
      }
      if (account['accountId'] != claims.principalId ||
          ((incomingKey is Uint8List) == (password is String))) {
        throw const IosMemberSourceException(
          IosMemberSourceFailure.unavailable,
        );
      }
      final unlock = UnlockCryptoService();
      if (incomingKey is Uint8List) {
        if (incomingKey.length != 32) {
          throw const IosMemberSourceException(
            IosMemberSourceFailure.unavailable,
          );
        }
        // The natively opened device envelope becomes a Rust-held key.
        final masterKey = core.SecretKeyHandle.importFromDeviceEnvelope(
          bytes: incomingKey,
        );
        incomingKey.fillRange(0, incomingKey.length, 0);
        try {
          unlocked = await unlock.decryptWithMasterKey(
            masterKey: masterKey,
            encryptedPrivateKeyBase64: account['encryptedPrivateKey'] as String,
          );
        } catch (_) {
          masterKey.dispose();
          rethrow;
        }
      } else {
        final kdf = IdentityKdfMetadata.fromJson(
          Map<String, dynamic>.from(account['kdf'] as Map),
        );
        unlock.assertSupported(kdf);
        accountSecret = await readAccountSecret();
        if (accountSecret == null || accountSecret.length != 32) {
          throw const IosMemberSourceException(
            IosMemberSourceFailure.unavailable,
          );
        }
        unlocked = await unlock.deriveAndDecrypt(
          masterPassword: password as String,
          accountId: account['accountId'] as String,
          kdf: kdf,
          encryptedPrivateKeyBase64: account['encryptedPrivateKey'] as String,
          accountSecret: accountSecret,
        );
      }
      MemberKeyAuthority.bind(
        unlocked.privateKey,
        organizationId: claims.organizationId,
        keyVersion: memberKeyVersion,
      );
      final crypto = entryCrypto ?? EntryV2CryptoService();
      final vaultKeys = VaultRotationCryptoService();
      final cache = SqliteMemberSyncCache(
        readOnly: true,
        databaseLoader: () async => database!,
      );
      final sync = MemberSyncService(
        remote: const _OfflineMemberRemote(),
        cache: cache,
        entryCrypto: crypto,
        vaultKeys: vaultKeys,
      );
      offlineDio = Dio()..httpClientAdapter = _OfflineHttpAdapter();
      runtime = IosMemberSourceRuntime._(database, sync, offlineDio)
        .._memberPrivateKey = unlocked.privateKey;
      final owner = runtime;
      Future<bool> validate() async {
        if (owner._closed || !await validateNative() || owner._closed) {
          owner._invalidate();
          return false;
        }
        return true;
      }

      final authority = MemberSyncSessionAuthorityProvider.independent(
        readClaims: () async {
          if (!await validate()) {
            throw const IosMemberSourceException(
              IosMemberSourceFailure.invalidated,
            );
          }
          return claims;
        },
        sessionRevision: () => owner._revision,
      );
      final localEntries = LocalCurrentEntryService(
        reader: sync,
        authorityProvider: authority,
        vaultKeys: vaultKeys,
        entryCrypto: crypto,
        canonicalAdapter: CanonicalEntryDetailService(
          entries: EntryRemoteDatasource(offlineDio),
          vaults: VaultRemoteDatasource(offlineDio),
          keys: vaultKeys,
          envelopes: VaultProtocolEnvelopeService(),
          grants: GrantsRemoteDatasource(offlineDio),
          entryV2: crypto,
          autoFillMutationNotifier: AutoFillMutationNotifier(),
        ),
      );
      final vaultIds = await sync.unlockAllCached(
        memberPrivateKey: unlocked.privateKey,
        authority: await authority.current(),
      );
      if (!await validate()) {
        throw const IosMemberSourceException(
          IosMemberSourceFailure.invalidated,
        );
      }
      if (registrationRequest != null && binding != null && sign != null) {
        owner._registrationSession = PasskeyRegistrationExtensionSession(
          request: registrationRequest,
          memberIndex: sync,
          passkeys: PasskeyCredentialSource(
            memberIndex: sync,
            localEntries: localEntries,
          ),
          client: CredentialProviderClient(
            binding: binding,
            sign: sign,
            principalId: claims.principalId,
            organizationId: claims.organizationId,
          ),
          vaultIds: vaultIds,
          privateKey: unlocked.privateKey,
          validateNative: validate,
          completeNative: completeNative,
          clearRuntime: owner._invalidate,
          entryCrypto: crypto,
        );
        return owner;
      }
      if (passkeyRequest != null) {
        owner._passkeySession = PasskeyExtensionSession(
          request: passkeyRequest,
          source: PasskeyCredentialSource(
            memberIndex: sync,
            localEntries: localEntries,
          ),
          vaultIds: vaultIds,
          privateKey: unlocked.privateKey,
          validateNative: validate,
          completeNative: completeNative,
          clearRuntime: owner._invalidate,
        );
        return owner;
      }
      owner.session = AutoFillExtensionSession(
        request: request!,
        source: AutoFillCredentialSource(
          memberIndex: sync,
          localEntries: localEntries,
        ),
        vaultIds: vaultIds,
        memberPrivateKey: unlocked.privateKey,
        validateNative: validate,
        completeNative: completeNative,
        clearRuntime: owner._invalidate,
      );
      return owner;
    } catch (_) {
      runtime?._invalidate();
      await database?.close();
      offlineDio?.close(force: true);
      throw const IosMemberSourceException(IosMemberSourceFailure.unavailable);
    } finally {
      if (incomingKey is Uint8List) {
        incomingKey.fillRange(0, incomingKey.length, 0);
      }
      accountSecret?.fillRange(0, accountSecret.length, 0);
      unlocked?.masterKey.dispose();
      if (!identical(runtime?._memberPrivateKey, unlocked?.privateKey)) {
        unlocked?.privateKey.dispose();
      }
    }
  }

  void _invalidate() {
    if (_closed) return;
    _closed = true;
    _revision++;
    _memberSync.lock();
    _memberPrivateKey?.dispose();
  }

  Future<void> close() async {
    final passkey = _passkeySession;
    final registration = _registrationSession;
    if (registration != null) {
      registration.close();
    } else if (passkey != null) {
      passkey.close();
    } else {
      session.close();
    }
    _invalidate();
    await _database.close();
    _offlineDio.close(force: true);
  }
}

final class _OfflineMemberRemote implements MemberSyncRemote {
  const _OfflineMemberRemote();
  @override
  Future<MemberSnapshotPage> snapshot({
    required String vaultId,
    String? cursor,
    int pageSize = VaultPerformanceBudget.memberSyncPageItems,
  }) async => throw const IosMemberSourceException(
    IosMemberSourceFailure.networkDisabled,
  );
  @override
  Future<MemberDeltaResult> delta({
    required String vaultId,
    String? afterSequence,
    String? continuationCursor,
    int pageSize = VaultPerformanceBudget.memberSyncPageItems,
  }) async => throw const IosMemberSourceException(
    IosMemberSourceFailure.networkDisabled,
  );
}

final class _OfflineHttpAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => throw const IosMemberSourceException(
    IosMemberSourceFailure.networkDisabled,
  );
}
