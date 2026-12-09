import 'dart:async';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:dio/dio.dart';

import '../../../../core/crypto/recipient_key_wrapper.dart'
    show KeyMigrationPendingException;

import '../datasources/vault_rotation_remote_datasource.dart';
import '../models/vault_rotation_models.dart';
import 'vault_protocol/vault_protocol_aad.dart';
import 'vault_protocol/vault_protocol_bytes.dart';
import 'vault_protocol/vault_signing_key.dart';
import 'vault_rotation_crypto_service.dart';

final class VaultRotationException implements Exception {
  const VaultRotationException(this.code);
  final String code;
  @override
  String toString() => 'VaultRotationException($code)';
}

final class _RotationSecrets {
  _RotationSecrets({
    required this.organizationId,
    required this.currentVaultKey,
    required this.targetVaultKey,
    required this.currentVdk,
    required this.targetVdk,
    required this.targetMessagePrivateKey,
    required this.targetSigningPrivateKey,
    required this.targetSigner,
    required this.continuitySignature,
    required this.pendingDiscoveryKey,
    required this.pendingPrivateKeys,
  });

  final String organizationId;

  /// [targetVaultKey] and [targetVdk] may be the same handles as the current
  /// ones when that key does not rotate.
  final core.SecretKeyHandle currentVaultKey;
  final core.SecretKeyHandle targetVaultKey;
  final core.SecretKeyHandle currentVdk;
  final core.SecretKeyHandle targetVdk;
  final Uint8List targetMessagePrivateKey;
  final Uint8List targetSigningPrivateKey;

  /// Signs every object prepared for the target epoch: the new hybrid key
  /// when the rotation includes Manifest signing, otherwise the current key.
  final VaultSigner targetSigner;

  /// Proof by the current signing key for a rotated successor.
  final String? continuitySignature;
  final Map<String, dynamic>? pendingDiscoveryKey;
  final List<Map<String, dynamic>> pendingPrivateKeys;

  void dispose() {
    targetSigner.dispose();
    _disposeKeys([currentVaultKey, targetVaultKey, currentVdk, targetVdk]);
    for (final key in [targetMessagePrivateKey, targetSigningPrivateKey]) {
      key.fillRange(0, key.length, 0);
    }
  }
}

void _disposeKeys(Iterable<core.SecretKeyHandle?> keys) {
  for (final key in keys) {
    key?.dispose();
  }
}

final class _RotationLease {
  _RotationLease(this.claim, this.claimedAt);
  VaultRotationClaimModel claim;
  DateTime claimedAt;
  String get token => claim.fencingToken;
}

/// Resumes server-owned pending rotations after unlock without persisting keys
/// or plaintext progress. Cancellation safely pauses at network/batch bounds.
final class VaultRotationService {
  VaultRotationService({
    required this._remote,
    required this._crypto,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const _leaseRenewAfter = Duration(seconds: 55);
  static const _maximumCommitReconciliations = 3;

  final VaultRotationRemoteDatasource _remote;
  final VaultRotationCryptoService _crypto;
  final DateTime Function() _now;
  CancelToken? _activeToken;
  Future<void>? _activeRun;

  bool get isRunning => _activeRun != null;

  /// Starts one process-local worker. Repeated unlock notifications share it.
  Future<void> resumeAfterUnlock({
    required String memberId,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    final current = _activeRun;
    if (current != null) {
      if (_activeToken?.isCancelled != true) return current;
      try {
        await current;
      } on DioException catch (error) {
        if (!CancelToken.isCancel(error)) rethrow;
      }
    }
    return _activeRun ??= _run(memberId, memberPrivateKey).whenComplete(() {
      _activeRun = null;
      _activeToken = null;
    });
  }

  /// Cancels in-flight HTTP work. Service-owned secrets are wiped by finally.
  void pause() => _activeToken?.cancel('Vault rotation paused');

  Future<void> _run(
    String memberId,
    core.SecretKeyHandle memberPrivateKey,
  ) async {
    final token = CancelToken();
    _activeToken = token;
    final rotations = await _remote.listPending(token);
    for (final rotation in rotations) {
      if (token.cancelError case final cancellation?) throw cancellation;
      await _runRotation(rotation, memberId, memberPrivateKey, token);
    }
  }

  Future<void> _runRotation(
    VaultRotationModel listed,
    String memberId,
    core.SecretKeyHandle memberPrivateKey,
    CancelToken token,
  ) async {
    final lease = _RotationLease(
      await _remote.claim(listed.vaultId, listed.id, token),
      _now(),
    );
    if (!listed.samePlan(lease.claim.rotation)) {
      throw const VaultRotationException('rotation-plan-changed');
    }
    final secrets = await _loadSecrets(
      lease.claim,
      memberPrivateKey,
      await _remote.currentManifestSigningPublicKey(
        listed.vaultId,
        listed.id,
        lease.token,
        token,
      ),
    );
    var seedEstablished =
        lease.claim.pendingMemberVaultKey != null ||
        lease.claim.pendingDiscoveryKey != null ||
        lease.claim.pendingVaultPrivateKeys.isNotEmpty;
    try {
      if (listed.rotates('VaultKey')) {
        final self = await _findMember(
          listed,
          lease,
          memberId,
          memberPrivateKey,
          secrets,
          seedEstablished,
          token,
        );
        final envelope = await _sealForCurrentRecipient(
          () => _crypto.sealMemberVaultKey(
            recipient: self,
            organizationId: secrets.organizationId,
            vaultId: listed.vaultId,
            vkVersion: listed.targetKeyEpoch.vaultKeyVersion,
            memberKeyGeneration: listed.targetMemberKeyGeneration,
            vaultKey: secrets.targetVaultKey,
          ),
        );
        await _remote.prepare(listed.vaultId, listed.id, lease.token, {
          'memberVaultKeys': [envelope],
          if (secrets.pendingDiscoveryKey != null)
            'discoveryKey': secrets.pendingDiscoveryKey,
          'vaultPrivateKeys': secrets.pendingPrivateKeys,
        }, token);
      } else if (!seedEstablished) {
        await _remote.prepare(listed.vaultId, listed.id, lease.token, {
          if (secrets.pendingDiscoveryKey != null)
            'discoveryKey': secrets.pendingDiscoveryKey,
          'vaultPrivateKeys': secrets.pendingPrivateKeys,
        }, token);
      }
      if (listed.rotates('AgentMessage') || listed.rotates('ManifestSigning')) {
        final anchors = await _crypto.createPublicTrustAnchors(
          agentMessagePrivateKey: secrets.targetMessagePrivateKey,
          manifestSigner: secrets.targetSigner,
          agentMessageKeyVersion: listed.targetKeyEpoch.agentMessageKeyVersion,
        );
        await _remote.prepare(listed.vaultId, listed.id, lease.token, {
          if (listed.rotates('AgentMessage'))
            'vaultAgentMessagePublicKey': anchors['agentMessage'],
          if (listed.rotates('ManifestSigning')) ...{
            'vaultManifestSigningPublicKey': anchors['manifestSigning'],
            'vaultManifestSigningKeyContinuitySignature':
                secrets.continuitySignature,
          },
        }, token);
      }
      seedEstablished = true;
      for (
        var attempt = 0;
        attempt < _maximumCommitReconciliations;
        attempt += 1
      ) {
        await _prepareAll(
          listed,
          lease,
          memberPrivateKey,
          secrets,
          seedEstablished,
          token,
        );
        await _renew(lease, memberPrivateKey, secrets, seedEstablished, token);
        final committed = await _remote.commit(
          listed.vaultId,
          listed.id,
          lease.token,
          token,
        );
        if (committed.committed) return;
      }
      throw const VaultRotationException('rotation-remained-dirty');
    } finally {
      secrets.dispose();
    }
  }

  Future<_RotationSecrets> _loadSecrets(
    VaultRotationClaimModel claim,
    core.SecretKeyHandle memberPrivateKey,
    Map<String, dynamic> currentSigningAnchor,
  ) async {
    final rotation = claim.rotation;
    final organizationId = claim.organizationId;
    final currentVaultKey = await _crypto.openMemberVaultKey(
      claim.currentMemberVaultKey,
      memberPrivateKey,
      expectedOrganizationId: organizationId,
      expectedVaultId: rotation.vaultId,
      expectedVaultKeyVersion: rotation.baseKeyEpoch.vaultKeyVersion,
      expectedMemberKeyGeneration: rotation.baseMemberKeyGeneration,
    );
    final generated = await _crypto.generateKeys();
    core.SecretKeyHandle? targetVaultKey;
    core.SecretKeyHandle? currentVdk;
    core.SecretKeyHandle? targetVdk;
    Uint8List? targetMessage;
    Uint8List? targetSigning;
    VaultSigner? currentSigner;
    VaultSigner? targetSigner;
    try {
      final targetVk = targetVaultKey = claim.pendingMemberVaultKey != null
          ? await _crypto.openMemberVaultKey(
              claim.pendingMemberVaultKey!,
              memberPrivateKey,
              expectedOrganizationId: organizationId,
              expectedVaultId: rotation.vaultId,
              expectedVaultKeyVersion: rotation.targetKeyEpoch.vaultKeyVersion,
              expectedMemberKeyGeneration: rotation.targetMemberKeyGeneration,
            )
          : rotation.rotates('VaultKey')
          ? generated.vaultKey
          : currentVaultKey;
      currentVdk = await _crypto.openDiscoveryKey(
        claim.currentDiscoveryKey,
        currentVaultKey,
      );
      final targetDiscoveryKey = targetVdk = claim.pendingDiscoveryKey != null
          ? await _crypto.openDiscoveryKey(claim.pendingDiscoveryKey!, targetVk)
          : rotation.rotates('Vdk')
          ? generated.vdk
          : currentVdk;
      final currentPrivate = {
        for (final item in claim.currentVaultPrivateKeys)
          item['privateKeyKind']! as int: item,
      };
      final pendingPrivate = {
        for (final item in claim.pendingVaultPrivateKeys)
          item['privateKeyKind']! as int: item,
      };
      Future<Uint8List> targetPrivate(
        int kind,
        bool rotates,
        Uint8List generatedKey,
      ) async {
        if (pendingPrivate[kind] case final pending?) {
          return _crypto.openPrivateKey(pending, targetVk);
        }
        if (rotates) return Uint8List.fromList(generatedKey);
        final current = currentPrivate[kind];
        if (current == null) {
          throw const VaultRotationException(
            'current-vault-private-key-missing',
          );
        }
        return _crypto.openPrivateKey(current, currentVaultKey);
      }

      targetMessage = await targetPrivate(
        1,
        rotation.rotates('AgentMessage'),
        generated.agentMessagePrivateKey,
      );
      targetSigning = await targetPrivate(
        2,
        rotation.rotates('ManifestSigning'),
        generated.manifestSigningPrivateKey,
      );
      final currentPublication = vaultSigningPublication(
        currentSigningAnchor,
        await _crypto.signatureSuites(),
      );
      if (currentPublication.keyVersion !=
          rotation.baseKeyEpoch.manifestSigningKeyVersion) {
        throw const VaultRotationException('signing-key-anchor-changed');
      }
      String? continuitySignature;
      if (rotation.rotates('ManifestSigning')) {
        // A new generation is always hybrid and proven by the current key.
        targetSigner = await _crypto.openRotationTargetSigner(
          targetSigning,
          keyVersion: rotation.targetKeyEpoch.manifestSigningKeyVersion,
        );
        final current = currentPrivate[2];
        if (current == null) {
          throw const VaultRotationException(
            'current-vault-private-key-missing',
          );
        }
        final currentKey = await _crypto.openPrivateKey(
          current,
          currentVaultKey,
        );
        try {
          currentSigner = VaultSigner.open(
            suites: await _crypto.signatureSuites(),
            publication: currentPublication,
            plaintext: currentKey,
          );
        } finally {
          currentKey.fillRange(0, currentKey.length, 0);
        }
        continuitySignature = currentSigner.signContinuity(
          organizationId: organizationId,
          vaultId: rotation.vaultId,
          next: targetSigner.publication,
        );
      } else {
        // Without Manifest signing in scope the current key keeps signing
        // in its own suite; an Ed25519 Vault keeps the frozen formats until
        // its migration.
        targetSigner = VaultSigner.open(
          suites: await _crypto.signatureSuites(),
          publication: currentPublication,
          plaintext: targetSigning,
        );
      }
      final rewrapAll = rotation.rotates('VaultKey');
      final pendingDiscovery =
          claim.pendingDiscoveryKey ??
          ((rewrapAll || rotation.rotates('Vdk'))
              ? await _crypto.encryptKeyMaterial(
                  source: claim.currentDiscoveryKey,
                  profile: VaultAadProfile.vaultDiscoveryKey,
                  wrappedKey: targetDiscoveryKey,
                  targetVaultKey: targetVk,
                  targetVersion: rotation.targetKeyEpoch.vdkVersion,
                  targetGeneration: rotation.targetMemberKeyGeneration,
                  targetVaultKeyVersion:
                      rotation.targetKeyEpoch.vaultKeyVersion,
                )
              : null);
      final pendingKeys = <Map<String, dynamic>>[];
      for (final kind in [1, 2]) {
        if (pendingPrivate[kind] case final pending?) {
          pendingKeys.add(pending);
          continue;
        }
        final rotates = kind == 1
            ? rotation.rotates('AgentMessage')
            : rotation.rotates('ManifestSigning');
        if (!rewrapAll && !rotates) continue;
        pendingKeys.add(
          await _crypto.encryptKeyMaterial(
            source: currentPrivate[kind]!,
            profile: VaultAadProfile.vaultPrivateKey,
            plaintext: kind == 1 ? targetMessage : targetSigning,
            targetVaultKey: targetVk,
            targetVersion: kind == 1
                ? rotation.targetKeyEpoch.agentMessageKeyVersion
                : rotation.targetKeyEpoch.manifestSigningKeyVersion,
            targetGeneration: rotation.targetMemberKeyGeneration,
            targetVaultKeyVersion: rotation.targetKeyEpoch.vaultKeyVersion,
          ),
        );
      }
      return _RotationSecrets(
        organizationId: organizationId,
        currentVaultKey: currentVaultKey,
        targetVaultKey: targetVk,
        currentVdk: currentVdk,
        targetVdk: targetDiscoveryKey,
        targetMessagePrivateKey: targetMessage,
        targetSigningPrivateKey: targetSigning,
        targetSigner: targetSigner,
        continuitySignature: continuitySignature,
        pendingDiscoveryKey: pendingDiscovery,
        pendingPrivateKeys: pendingKeys,
      );
    } catch (_) {
      targetSigner?.dispose();
      _disposeKeys([currentVaultKey, targetVaultKey, currentVdk, targetVdk]);
      for (final key in [targetMessage, targetSigning]) {
        key?.fillRange(0, key.length, 0);
      }
      rethrow;
    } finally {
      currentSigner?.dispose();
      generated.dispose(adopted: [targetVaultKey, targetVdk]);
    }
  }

  Future<void> _prepareAll(
    VaultRotationModel rotation,
    _RotationLease lease,
    core.SecretKeyHandle memberPrivateKey,
    _RotationSecrets secrets,
    bool seedEstablished,
    CancelToken token,
  ) async {
    if (rotation.rotates('VaultKey')) {
      String? cursor;
      do {
        await _renew(lease, memberPrivateKey, secrets, seedEstablished, token);
        final page = await _remote.members(
          rotation.vaultId,
          rotation.id,
          lease.token,
          cursor,
          token,
        );
        final envelopes = <Map<String, dynamic>>[];
        for (final recipient in page.items) {
          envelopes.add(
            await _sealForCurrentRecipient(
              () => _crypto.sealMemberVaultKey(
                recipient: recipient,
                organizationId: secrets.organizationId,
                vaultId: rotation.vaultId,
                vkVersion: rotation.targetKeyEpoch.vaultKeyVersion,
                memberKeyGeneration: rotation.targetMemberKeyGeneration,
                vaultKey: secrets.targetVaultKey,
              ),
            ),
          );
        }
        if (envelopes.isNotEmpty) {
          await _remote.prepare(rotation.vaultId, rotation.id, lease.token, {
            'memberVaultKeys': envelopes,
          }, token);
        }
        cursor = page.nextAfterId;
      } while (cursor != null);

      final metadata = await _remote.vaultMetadata(rotation.vaultId, token);
      final rotatedMetadata = await _crypto.rotateProjection(
        profile: VaultAadProfile.memberVaultMetadata,
        source: metadata,
        currentBaseKey: secrets.currentVaultKey,
        targetBaseKey: secrets.targetVaultKey,
        targetKeyVersion: rotation.targetKeyEpoch.vaultKeyVersion,
        targetGeneration: rotation.targetMemberKeyGeneration,
      );
      await _remote.prepare(rotation.vaultId, rotation.id, lease.token, {
        'memberVaultMetadata': rotatedMetadata,
      }, token);

      String? afterId;
      int? afterVersion;
      do {
        await _renew(lease, memberPrivateKey, secrets, seedEstablished, token);
        final page = await _remote.entryKeys(
          rotation.vaultId,
          rotation.id,
          lease.token,
          afterId,
          afterVersion,
          token,
        );
        final keys = <Map<String, dynamic>>[];
        for (final source in page.items) {
          keys.add(
            await _crypto.rewrapEntryKey(
              source,
              secrets.currentVaultKey,
              secrets.targetVaultKey,
              rotation.targetMemberKeyGeneration,
              rotation.targetKeyEpoch.vaultKeyVersion,
            ),
          );
        }
        if (keys.isNotEmpty) {
          await _remote.prepare(rotation.vaultId, rotation.id, lease.token, {
            'entryKeys': keys,
          }, token);
        }
        afterId = page.nextAfterId;
        afterVersion = page.nextAfterVersion;
      } while (afterId != null);
    }

    if (rotation.rotates('VaultKey') || rotation.rotates('ManifestSigning')) {
      String? afterGrantId;
      do {
        await _renew(lease, memberPrivateKey, secrets, seedEstablished, token);
        final page = await _remote.fullGrants(
          rotation.vaultId,
          rotation.id,
          lease.token,
          afterGrantId,
          token,
        );
        final wrappers = <Map<String, Object?>>[];
        for (final recipient in page.items) {
          wrappers.add(
            await _sealForCurrentRecipient(
              () => _crypto.sealAgentVaultKey(
                recipient: recipient,
                organizationId: secrets.organizationId,
                vaultId: rotation.vaultId,
                vaultKeyVersion: rotation.targetKeyEpoch.vaultKeyVersion,
                vaultKey: secrets.targetVaultKey,
                signer: secrets.targetSigner,
              ),
            ),
          );
        }
        if (wrappers.isNotEmpty) {
          await _remote.prepare(rotation.vaultId, rotation.id, lease.token, {
            'agentWrappedVaultKeys': wrappers,
          }, token);
        }
        afterGrantId = page.nextAfterId;
      } while (afterGrantId != null);
    }

    if (rotation.rotates('Vdk')) {
      String? cursor;
      do {
        await _renew(lease, memberPrivateKey, secrets, seedEstablished, token);
        final page = await _remote.discoveries(
          rotation.vaultId,
          rotation.id,
          lease.token,
          cursor,
          token,
        );
        final items = <Map<String, dynamic>>[];
        for (final source in page.items) {
          items.add({
            'sourceRevision': source.sourceRevision,
            'envelope': await _crypto.rotateProjection(
              profile: VaultAadProfile.agentDiscovery,
              source: source.envelope,
              currentBaseKey: secrets.currentVdk,
              targetBaseKey: secrets.targetVdk,
              targetKeyVersion: rotation.targetKeyEpoch.vdkVersion,
              targetGeneration: rotation.targetMemberKeyGeneration,
            ),
          });
        }
        if (items.isNotEmpty) {
          await _remote.prepare(rotation.vaultId, rotation.id, lease.token, {
            'entryDiscoveries': items,
          }, token);
        }
        cursor = page.nextAfterId;
      } while (cursor != null);
    }

    if (rotation.rotates('Vdk') ||
        rotation.rotates('AgentMessage') ||
        rotation.rotates('ManifestSigning')) {
      String? cursor;
      do {
        await _renew(lease, memberPrivateKey, secrets, seedEstablished, token);
        final page = await _remote.agents(rotation.vaultId, cursor, token);
        final items = <Map<String, dynamic>>[];
        for (final agent in page.items) {
          try {
            items.add(
              await _crypto.createAgentMaterial(
                agent: agent,
                organizationId: secrets.organizationId,
                vaultId: rotation.vaultId,
                epoch: rotation.targetKeyEpoch,
                vdk: secrets.targetVdk,
                messagePrivateKey: secrets.targetMessagePrivateKey,
                signer: secrets.targetSigner,
              ),
            );
          } on KeyMigrationPendingException {
            // Discovery reconciliation re-provisions the Agent after it
            // rotates its encryption key onto the active suite.
          }
        }
        if (items.isNotEmpty) {
          await _remote.prepare(rotation.vaultId, rotation.id, lease.token, {
            'agentDiscoveries': items,
          }, token);
        }
        cursor = page.nextAfterId;
      } while (cursor != null);
    }
  }

  /// A VK recipient (member or FULL grant) still on a read-only suite blocks
  /// the rotation: the backend accepts no new envelope sealed to it.
  Future<T> _sealForCurrentRecipient<T>(Future<T> Function() seal) async {
    try {
      return await seal();
    } on KeyMigrationPendingException {
      throw const VaultRotationException('key-migration-pending');
    }
  }

  Future<RotationMemberRecipient> _findMember(
    VaultRotationModel rotation,
    _RotationLease lease,
    String memberId,
    core.SecretKeyHandle memberPrivateKey,
    _RotationSecrets secrets,
    bool seedEstablished,
    CancelToken token,
  ) async {
    String? cursor;
    do {
      await _renew(lease, memberPrivateKey, secrets, seedEstablished, token);
      final page = await _remote.members(
        rotation.vaultId,
        rotation.id,
        lease.token,
        cursor,
        token,
      );
      for (final item in page.items) {
        if (item.memberId == memberId) return item;
      }
      cursor = page.nextAfterId;
    } while (cursor != null);
    throw const VaultRotationException('rotation-claimant-not-recipient');
  }

  Future<void> _renew(
    _RotationLease lease,
    core.SecretKeyHandle memberPrivateKey,
    _RotationSecrets secrets,
    bool seedEstablished,
    CancelToken token,
  ) async {
    if (_now().difference(lease.claimedAt) < _leaseRenewAfter) return;
    final renewed = await _remote.claim(
      lease.claim.rotation.vaultId,
      lease.claim.rotation.id,
      token,
    );
    if (!lease.claim.rotation.samePlan(renewed.rotation)) {
      throw const VaultRotationException('rotation-plan-changed');
    }
    if (renewed.organizationId != secrets.organizationId) {
      throw const VaultRotationException('rotation-organization-changed');
    }
    if (seedEstablished && renewed.preparedMaterialReset) {
      throw const VaultRotationException('rotation-seed-reset');
    }
    if (seedEstablished) {
      await _verifySeeds(renewed, memberPrivateKey, secrets);
    }
    lease
      ..claim = renewed
      ..claimedAt = _now();
  }

  Future<void> _verifySeeds(
    VaultRotationClaimModel claim,
    core.SecretKeyHandle memberPrivateKey,
    _RotationSecrets secrets,
  ) async {
    final opened = <Uint8List>[];
    final openedKeys = <core.SecretKeyHandle>[];
    try {
      if (claim.rotation.rotates('VaultKey')) {
        if (claim.pendingMemberVaultKey == null) {
          throw const VaultRotationException('pending-vault-key-missing');
        }
        openedKeys.add(
          await _crypto.openMemberVaultKey(
            claim.pendingMemberVaultKey!,
            memberPrivateKey,
            expectedOrganizationId: secrets.organizationId,
            expectedVaultId: claim.rotation.vaultId,
            expectedVaultKeyVersion:
                claim.rotation.targetKeyEpoch.vaultKeyVersion,
            expectedMemberKeyGeneration:
                claim.rotation.targetMemberKeyGeneration,
          ),
        );
        _assertSameKey(openedKeys.last, secrets.targetVaultKey);
      }
      if (claim.rotation.rotates('VaultKey') || claim.rotation.rotates('Vdk')) {
        if (claim.pendingDiscoveryKey == null) {
          throw const VaultRotationException('pending-vdk-missing');
        }
        openedKeys.add(
          await _crypto.openDiscoveryKey(
            claim.pendingDiscoveryKey!,
            secrets.targetVaultKey,
          ),
        );
        _assertSameKey(openedKeys.last, secrets.targetVdk);
      }
      final pending = {
        for (final item in claim.pendingVaultPrivateKeys)
          item['privateKeyKind']! as int: item,
      };
      for (final kind in [1, 2]) {
        final rotates = kind == 1
            ? claim.rotation.rotates('AgentMessage')
            : claim.rotation.rotates('ManifestSigning');
        if (!claim.rotation.rotates('VaultKey') && !rotates) continue;
        if (pending[kind] case final envelope?) {
          opened.add(
            await _crypto.openPrivateKey(envelope, secrets.targetVaultKey),
          );
          _assertSame(
            opened.last,
            kind == 1
                ? secrets.targetMessagePrivateKey
                : secrets.targetSigningPrivateKey,
          );
        } else {
          throw const VaultRotationException('pending-private-key-missing');
        }
      }
    } finally {
      for (final key in opened) {
        key.fillRange(0, key.length, 0);
      }
      _disposeKeys(openedKeys);
    }
  }

  void _assertSameKey(core.SecretKeyHandle left, core.SecretKeyHandle right) {
    if (!left.matches(other: right)) {
      throw const VaultRotationException('rotation-seed-changed');
    }
  }

  void _assertSame(Uint8List left, Uint8List right) {
    if (!VaultProtocolBytes.constantTimeEquals(left, right)) {
      throw const VaultRotationException('rotation-seed-changed');
    }
  }
}
