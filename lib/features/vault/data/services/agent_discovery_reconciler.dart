import 'package:dio/dio.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/envelope/envelope_contract.dart';
import '../../../../core/crypto/recipient_key_wrapper.dart';
import '../../../../core/utils/app_logger.dart';
import '../datasources/agent_discovery_remote_datasource.dart';
import '../datasources/vault_remote_datasource.dart';
import 'vault_crypto_service.dart';
import 'vault_protocol/vault_signing_key.dart';
import 'vault_rotation_crypto_service.dart';
import 'vault_signing_key_migration_service.dart';
import '../../../../core/crypto/member_key_authority.dart';

/// Provisions organization-wide Agent Discovery while the Vault is unlocked.
/// The server supplies only public Agent keys; every VDK wrapper and manifest
/// signature is produced on device, and secret key material is wiped after
/// each Vault. A Vault still on an Ed25519 signing key is migrated to the
/// hybrid suite before anything is signed. Mirrors the web panel's
/// `reconcileAgentDiscovery`.
final class AgentDiscoveryReconciler {
  AgentDiscoveryReconciler({
    required this._vaults,
    required this._discovery,
    required this._vaultCrypto,
    required this._crypto,
    required this._signingKeyMigration,
    required this._organizationId,
  });

  final VaultRemoteDatasource _vaults;
  final AgentDiscoveryRemoteDatasource _discovery;
  final VaultCryptoService _vaultCrypto;
  final VaultRotationCryptoService _crypto;
  final VaultSigningKeyMigrationService _signingKeyMigration;
  final Future<String?> Function() _organizationId;

  // Same bounded Vault budget as the mobile Vault list.
  static const _maximumVaults = 2000;

  Future<bool>? _active;
  int _generation = 0;
  bool _suspended = false;

  /// Runs one complete pass after any in-flight pass, so an Agent activated
  /// during an older snapshot is not missed. Returns whether every pending
  /// Agent in every Vault was provisioned; failures are logged without values
  /// and retried by the next pass.
  Future<bool> reconcile(core.SecretKeyHandle memberPrivateKey) async {
    // Checked with the generation in one step: nothing starts in background or
    // after a lock; the resume/unlock repair runs the pass instead.
    if (_suspended) return false;
    // Captured before waiting: a lock while queued must abandon this call.
    final generation = _generation;
    for (var active = _active; active != null; active = _active) {
      await active;
    }
    if (generation != _generation) return false;
    final pass = _pass(memberPrivateKey, generation);
    _active = pass;
    try {
      return await pass;
    } finally {
      if (identical(_active, pass)) _active = null;
    }
  }

  /// Stops the running pass at its next step and refuses new passes until
  /// [resume] (backgrounding, vault lock or logout).
  void suspend() {
    _suspended = true;
    _generation++;
  }

  /// Allows passes again once the app is in the foreground and unlocked.
  void resume() => _suspended = false;

  Future<bool> _pass(
    core.SecretKeyHandle memberPrivateKey,
    int generation,
  ) async {
    try {
      // Independent authority for every Vault binding: the session token.
      final organizationId = await _organizationId();
      if (organizationId == null) return false;
      var complete = true;
      var offset = 0;
      var total = 1;
      while (offset < total) {
        _ensureCurrent(generation);
        final page = await _vaults.listEncryptedVaults(offset: offset);
        total = page.total;
        if (total > _maximumVaults) {
          throw StateError('Vault list exceeds the mobile memory budget');
        }
        if (page.vaults.isEmpty) break;
        for (final vault in page.vaults) {
          _ensureCurrent(generation);
          try {
            complete &= await _reconcileVault(
              vaultId: vault.id,
              organizationId: organizationId,
              memberPrivateKey: memberPrivateKey,
              generation: generation,
            );
          } on _Cancelled {
            rethrow;
          } catch (error) {
            complete = false;
            AppLogger.w(
              'AgentDiscovery',
              'Vault Discovery provisioning deferred: ${error.runtimeType}',
            );
          }
        }
        offset += page.vaults.length;
      }
      return complete;
    } on _Cancelled {
      return false;
    } catch (error) {
      AppLogger.w(
        'AgentDiscovery',
        'Discovery reconciliation deferred: ${error.runtimeType}',
      );
      return false;
    }
  }

  Future<bool> _reconcileVault({
    required String vaultId,
    required String organizationId,
    required core.SecretKeyHandle memberPrivateKey,
    required int generation,
  }) async {
    final pending = (await _discovery.list(
      vaultId,
    )).where((agent) => !agent.isCurrent).toList(growable: false);
    if (pending.isEmpty) return true;
    _ensureCurrent(generation);
    final loaded = await _vaults.getEncryptedVault(vaultId);
    if (loaded['organizationId'] != organizationId || loaded['id'] != vaultId) {
      throw const FormatException('Vault binding mismatch');
    }
    final json = await _signingKeyMigration.requireHybridSigningKey(
      organizationId: organizationId,
      vaultId: vaultId,
      memberPrivateKey: memberPrivateKey,
      vault: loaded,
    );
    _ensureCurrent(generation);
    final messageKeySuite =
        WrapperSuite.tryParse(json['vaultAgentMessageKeySuiteId']) ??
        (throw const FormatException('Unknown Vault message key suite'));
    OpenedVaultProjection? opened;
    core.SecretKeyHandle? messageKey;
    VaultSigner? signer;
    try {
      opened = await _vaultCrypto.openVaultProjection(
        json: json,
        memberPrivateKey: memberPrivateKey,
        memberKeyVersion: MemberKeyAuthority.of(memberPrivateKey).keyVersion,
        organizationId: MemberKeyAuthority.of(memberPrivateKey).organizationId,
        vaultId: vaultId,
      );
      final epoch = opened.epoch;
      final vdk = opened.vaultDiscoveryKey;
      final discoveryDescriptor = _descriptor(json['discoveryKey']);
      if (opened.organizationId != organizationId ||
          opened.vaultId != vaultId ||
          vdk == null ||
          discoveryDescriptor['keyVersion'] != epoch.vdkVersion) {
        throw const FormatException('Vault Discovery key binding mismatch');
      }
      _requireScope(discoveryDescriptor, organizationId, vaultId);
      final openedMessageKey = messageKey = await _crypto
          .openCanonicalAgentMessagePrivateKey(
            _privateKey(
              json,
              EnvelopePurpose.agentMessagePrivateByVk,
              organizationId,
              vaultId,
            ),
            opened.vaultKey,
            organizationId: organizationId,
            vaultId: vaultId,
            expectedKeyVersion: epoch.agentMessageKeyVersion,
          );
      signer = await _crypto.openVaultSigner(
        vault: json,
        vaultKey: opened.vaultKey,
      );
      var complete = true;
      for (final agent in pending) {
        _ensureCurrent(generation);
        try {
          final material = await _crypto.createAgentDiscoveryMaterial(
            agent: agent,
            organizationId: organizationId,
            vaultId: vaultId,
            vdkVersion: epoch.vdkVersion,
            agentMessageKeyVersion: epoch.agentMessageKeyVersion,
            vdk: vdk,
            agentMessageKeySuite: messageKeySuite,
            agentMessagePrivateKey: openedMessageKey,
            signer: signer,
          );
          // Never upload after a lock that happened while material was built;
          // the guard also stops dispatch or a token-refresh retry later on.
          _ensureCurrent(generation);
          await _discovery.provision(
            vaultId,
            agent.agentId,
            envelope: material['envelope']!,
            manifest: material['manifest']!,
            isSessionCurrent: () => generation == _generation,
          );
        } on _Cancelled {
          rethrow;
        } on KeyMigrationPendingException {
          // Retried once the Agent and Vault message keys are on an active suite.
          continue;
        } catch (error) {
          // The Vault is not visible to this Agent (CVT-940); nothing to do.
          if (error is DioException && error.response?.statusCode == 409) {
            continue;
          }
          complete = false;
          AppLogger.w(
            'AgentDiscovery',
            'Agent Discovery provisioning deferred: ${error.runtimeType}',
          );
        }
      }
      return complete;
    } finally {
      signer?.dispose();
      opened?.dispose();
      messageKey?.dispose();
    }
  }

  Map<String, dynamic> _privateKey(
    Map<String, dynamic> vault,
    EnvelopePurpose purpose,
    String organizationId,
    String vaultId,
  ) {
    final envelopes = vault['vaultPrivateKeys'];
    if (envelopes is! List) {
      throw const FormatException('Malformed Vault private-key directory');
    }
    final matches = envelopes
        .whereType<Map>()
        .map(Map<String, dynamic>.from)
        .where(
          (envelope) =>
              EnvelopePurpose.parseWire(_descriptor(envelope)['purpose']) ==
              purpose,
        )
        .toList(growable: false);
    if (matches.length != 1) {
      throw const FormatException('Vault private key is unavailable');
    }
    _requireScope(_descriptor(matches.single), organizationId, vaultId);
    return matches.single;
  }

  static Map<String, dynamic> _descriptor(Object? envelope) {
    if (envelope is! Map || envelope['descriptor'] is! Map) {
      throw const FormatException('Malformed Vault key envelope');
    }
    return Map<String, dynamic>.from(envelope['descriptor'] as Map);
  }

  static void _requireScope(
    Map<String, dynamic> descriptor,
    String organizationId,
    String vaultId,
  ) {
    final scope = descriptor['scope'];
    if (scope is! Map ||
        scope['organizationId'] != organizationId ||
        scope['vaultId'] != vaultId) {
      throw const FormatException('Vault key scope mismatch');
    }
  }

  void _ensureCurrent(int generation) {
    if (generation != _generation) throw const _Cancelled();
  }
}

final class _Cancelled implements Exception {
  const _Cancelled();
}
