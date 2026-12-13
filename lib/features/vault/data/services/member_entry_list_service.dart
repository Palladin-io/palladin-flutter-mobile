import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:dio/dio.dart';

import '../../domain/entities/member_index_entry.dart';
import '../datasources/vault_remote_datasource.dart';
import 'member_sync_service.dart';
import 'member_sync_session_authority_provider.dart';
import 'member_vault_key_context_store.dart';
import 'vault_rotation_crypto_service.dart';
import '../../../../core/crypto/member_key_authority.dart';

abstract interface class MemberEntryListLoader {
  Future<List<MemberIndexEntry>> load({
    required String vaultId,
    required core.SecretKeyHandle memberPrivateKey,
  });

  void lock();
}

/// Loads only after a successful authoritative sync; never from the offline
/// cache. For decisions that would mutate based on what is absent.
abstract interface class OnlineMemberEntryListLoader {
  Future<List<MemberIndexEntry>> loadOnline({
    required String vaultId,
    required core.SecretKeyHandle memberPrivateKey,
  });
}

/// Loads an Entry list exclusively from the locally decrypted MemberIndex.
final class MemberEntryListService
    implements MemberEntryListLoader, OnlineMemberEntryListLoader {
  MemberEntryListService({
    required this._vaults,
    required this._keys,
    required this._sync,
    required this._authorityProvider,
    MemberVaultKeyContextStore? keyContexts,
  }) : _keyContexts = keyContexts ?? MemberVaultKeyContextStore();

  final VaultRemoteDatasource _vaults;
  final VaultRotationCryptoService _keys;
  final MemberSyncCoordinator _sync;
  final MemberSyncSessionAuthorityProvider _authorityProvider;
  final MemberVaultKeyContextStore _keyContexts;
  final Map<String, Future<List<MemberIndexEntry>>> _running = {};
  int _lockGeneration = 0;

  @override
  Future<List<MemberIndexEntry>> load({
    required String vaultId,
    required core.SecretKeyHandle memberPrivateKey,
  }) {
    if (memberPrivateKey.isDisposed) {
      return Future.error(
        const FormatException('Member private key must be 32 bytes'),
      );
    }
    final active = _running[vaultId];
    if (active != null) return active;

    final core = _load(vaultId, memberPrivateKey, allowCached: true);
    late final Future<List<MemberIndexEntry>> operation;
    operation = core.whenComplete(() {
      if (identical(_running[vaultId], operation)) {
        _running.remove(vaultId);
      }
    });
    _running[vaultId] = operation;
    return operation;
  }

  /// Not joined with [load]: a shared run could resolve from the cache.
  /// Per-Vault sync is single-flight in the coordinator.
  @override
  Future<List<MemberIndexEntry>> loadOnline({
    required String vaultId,
    required core.SecretKeyHandle memberPrivateKey,
  }) {
    if (memberPrivateKey.isDisposed) {
      return Future.error(
        const FormatException('Member private key must be 32 bytes'),
      );
    }
    return _load(vaultId, memberPrivateKey, allowCached: false);
  }

  Future<List<MemberIndexEntry>> _load(
    String vaultId,
    core.SecretKeyHandle memberPrivateKey, {
    required bool allowCached,
  }) async {
    final generation = _lockGeneration;
    try {
      final authority = await _authorityProvider.current();
      var currentContext =
          _keyContexts.get(vaultId) ??
          await _refreshKeyContext(vaultId, generation);
      for (var attempt = 0; attempt < 2; attempt += 1) {
        core.SecretKeyHandle? vaultKey;
        try {
          vaultKey = await _keys.openMemberVaultKey(
            currentContext.memberVaultKey,
            memberPrivateKey,
            memberKeyVersion: MemberKeyAuthority.of(
              memberPrivateKey,
            ).keyVersion,
            expectedOrganizationId: authority.organizationId,
            expectedVaultId: vaultId,
          );
          _requireCurrent(generation);
          await _sync.synchronize(
            vaultId: vaultId,
            vaultKey: vaultKey,
            minimumMemberKeyGeneration: currentContext.memberKeyGeneration,
            authority: authority,
            authoritativeMemberVaultKey: currentContext.memberVaultKey,
          );
          _requireCurrent(generation);
          return _sync.entries(vaultId);
        } on MemberVaultKeyContextStaleException catch (error) {
          if (attempt != 0 ||
              error.requiredGeneration <= currentContext.memberKeyGeneration) {
            rethrow;
          }
          currentContext = await _refreshKeyContext(vaultId, generation);
          if (currentContext.memberKeyGeneration < error.requiredGeneration) {
            rethrow;
          }
        } finally {
          vaultKey?.dispose();
        }
      }
      throw StateError('Member key context retry exhausted');
    } on DioException catch (error) {
      if (const {401, 403, 404}.contains(error.response?.statusCode)) {
        await _sync.purgeVault(vaultId);
        rethrow;
      }
      if (!allowCached) rethrow;
      final authority = await _authorityProvider.current();
      await _sync.unlockCached(
        vaultId: vaultId,
        memberPrivateKey: memberPrivateKey,
        authority: authority,
      );
      _requireCurrent(generation);
      return _sync.entries(vaultId);
    }
  }

  @override
  void lock() {
    _lockGeneration++;
    _running.clear();
    _keyContexts.clear();
    _sync.lock();
  }

  void _requireCurrent(int generation) {
    if (generation != _lockGeneration) {
      throw const _MemberEntryListInvalidated();
    }
  }

  Future<MemberVaultKeyContext> _refreshKeyContext(
    String vaultId,
    int generation,
  ) async {
    final remoteContext = await _vaults.getMemberVaultKeyContext(vaultId);
    _requireCurrent(generation);
    _keyContexts.install(
      vaultId: vaultId,
      memberVaultKey: remoteContext['memberVaultKey']! as Map<String, dynamic>,
      memberKeyGeneration: remoteContext['memberKeyGeneration']! as int,
    );
    return _keyContexts.get(vaultId)!;
  }
}

final class _MemberEntryListInvalidated implements Exception {
  const _MemberEntryListInvalidated();
}
