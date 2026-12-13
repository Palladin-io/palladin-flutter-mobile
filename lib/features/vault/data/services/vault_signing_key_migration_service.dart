import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/envelope/envelope_contract.dart';
import '../../../../core/crypto/key_wrapper/key_wrapper.dart';
import '../../../../core/crypto/recipient_key_wrapper.dart' show WrapperPurpose;
import '../../../../core/crypto/signature/signature_suite.dart';
import '../datasources/vault_remote_datasource.dart';
import '../datasources/vault_signing_key_remote_datasource.dart';
import '../models/vault_signing_key_migration.dart';
import 'vault_crypto_service.dart';
import 'vault_protocol/vault_signing_key.dart';
import 'vault_rotation_crypto_service.dart';
import '../../../../core/crypto/member_key_authority.dart';

/// Rebuilds a Vault's Script execution packages for a new signing key as
/// in-place refreshes; implemented by the canonical Entry service, which
/// owns Script and referenced-field plaintext.
abstract interface class VaultScriptPackageRebuilder {
  Future<List<Map<String, Object?>>> rebuildScriptPackagesForSigningKey({
    required String organizationId,
    required String vaultId,
    required List<VaultSigningKeyMigrationScriptGrant> grants,
    required VaultSigner signer,
    required core.SecretKeyHandle memberPrivateKey,
  });
}

/// Moves a Vault signing key from `palladin-ed25519-v1` to the hybrid suite
/// (client-signing-keys v1, ADR decision D1) before the next Vault-key
/// signing operation. One atomic request publishes keyVersion + 1 with a
/// continuity proof by the current key, the new private-key envelope and
/// every Discovery manifest (stored wrapped VDK reused), FULL grant wrapper
/// and Script package re-signed with the new key. Agents reject a mixed state, so nothing is sent
/// partially.
class VaultSigningKeyMigrationService {
  VaultSigningKeyMigrationService({
    required this._vaults,
    required this._remote,
    required this._vaultCrypto,
    required this._keys,
    required this._scriptPackages,
  });

  final VaultRemoteDatasource _vaults;
  final VaultSigningKeyRemoteDatasource _remote;
  final VaultCryptoService _vaultCrypto;
  final VaultRotationCryptoService _keys;
  final VaultScriptPackageRebuilder Function() _scriptPackages;

  /// Returns the authenticated Vault response whose signing key is hybrid,
  /// migrating an Ed25519 key first. [vault] is a response the caller has
  /// already loaded. A lost compare-and-swap reloads and retries once.
  Future<Map<String, dynamic>> requireHybridSigningKey({
    required String organizationId,
    required String vaultId,
    required core.SecretKeyHandle memberPrivateKey,
    Map<String, dynamic>? vault,
  }) async {
    final suites = await _keys.signatureSuites();
    var current = vault ?? await _vaults.getEncryptedVault(vaultId);
    for (var attempt = 0; ; attempt++) {
      if (current['organizationId'] != organizationId ||
          current['id'] != vaultId) {
        throw const FormatException('Vault binding mismatch');
      }
      final publication = vaultSigningPublication(
        current['vaultManifestSigningPublicKey'],
        suites,
      );
      if (publication.signatureSuiteId != SignatureSuiteIds.ed25519) {
        return current;
      }
      if (attempt == 2) {
        throw const VaultSigningKeyMigrationException(
          VaultSigningKeyMigrationErrorKind.changed,
        );
      }
      try {
        await _migrate(
          organizationId: organizationId,
          vaultId: vaultId,
          vault: current,
          memberPrivateKey: memberPrivateKey,
        );
      } on VaultSigningKeyMigrationException catch (error) {
        if (error.kind != VaultSigningKeyMigrationErrorKind.changed ||
            attempt > 0) {
          rethrow;
        }
      }
      current = await _vaults.getEncryptedVault(vaultId);
    }
  }

  Future<void> _migrate({
    required String organizationId,
    required String vaultId,
    required Map<String, dynamic> vault,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    final source = await _remote.migrationSource(vaultId);
    // A Script package is sealed to the Agent's current key; a read-only
    // suite has no fallback, so nothing is built or sent.
    if (source.scriptGrants.any(
      (grant) => WrapperSuite.tryParse(grant.keySuiteId)?.canSeal != true,
    )) {
      throw const VaultSigningKeyMigrationException(
        VaultSigningKeyMigrationErrorKind.agentKeyPending,
      );
    }
    final suites = await _keys.signatureSuites();
    OpenedVaultProjection? opened;
    VaultSigner? current;
    VaultSigner? next;
    core.SecretKeyHandle? messageKey;
    try {
      opened = await _vaultCrypto.openVaultProjection(
        json: vault,
        memberPrivateKey: memberPrivateKey,
        memberKeyVersion: MemberKeyAuthority.of(memberPrivateKey).keyVersion,
        organizationId: MemberKeyAuthority.of(memberPrivateKey).organizationId,
        vaultId: vaultId,
      );
      if (opened.organizationId != organizationId ||
          opened.vaultId != vaultId) {
        throw const FormatException('Vault binding mismatch');
      }
      final epoch = opened.epoch;
      current = await _keys.openVaultSigner(
        vault: vault,
        vaultKey: opened.vaultKey,
      );
      if (source.signatureSuiteId != current.signatureSuiteId ||
          source.manifestSigningKeyVersion != current.keyVersion) {
        throw const VaultSigningKeyMigrationException(
          VaultSigningKeyMigrationErrorKind.changed,
        );
      }
      next = VaultSigner.generate(
        suites: suites,
        keyVersion: current.keyVersion + 1,
      );
      final continuitySignature = current.signContinuity(
        organizationId: organizationId,
        vaultId: vaultId,
        next: next.publication,
      );
      final privateKeyEnvelope = await _vaultCrypto
          .sealManifestSigningPrivateKey(
            organizationId: organizationId,
            vaultId: vaultId,
            vaultKey: opened.vaultKey,
            vaultKeyVersion: epoch.vaultKeyVersion,
            memberKeyGeneration: opened.memberKeyGeneration,
            resourceRevision: _nextEnvelopeRevision(vault),
            signer: next,
          );

      final discovery = <Map<String, Object?>>[];
      if (source.discoveryAgents.isNotEmpty) {
        final messageKeySuite =
            WrapperSuite.tryParse(vault['vaultAgentMessageKeySuiteId']) ??
            (throw const FormatException('Unknown Vault message key suite'));
        final openedMessageKey = messageKey = await _keys
            .openCanonicalAgentMessagePrivateKey(
              VaultRotationCryptoService.canonicalPrivateKeyEnvelope(
                vault,
                EnvelopePurpose.agentMessagePrivateByVk,
              ),
              opened.vaultKey,
              organizationId: organizationId,
              vaultId: vaultId,
              expectedKeyVersion: epoch.agentMessageKeyVersion,
            );
        for (final item in source.discoveryAgents) {
          final material = await _keys.resignAgentDiscoveryMaterial(
            agent: item.agent,
            envelope: item.envelope,
            manifest: item.manifest,
            organizationId: organizationId,
            vaultId: vaultId,
            vdkVersion: epoch.vdkVersion,
            agentMessageKeyVersion: epoch.agentMessageKeyVersion,
            agentMessageKeySuite: messageKeySuite,
            agentMessagePrivateKey: openedMessageKey,
            current: current,
            next: next,
          );
          discovery.add({
            'agentId': item.agent.agentId,
            'envelope': material['envelope'],
            'manifest': material['manifest'],
          });
        }
      }

      final wrappers = [
        for (final grant in source.fullGrants)
          {
            'grantId': grant.grantId,
            'agentWrappedVaultKey': _resignAgentWrappedVaultKey(
              grant,
              organizationId: organizationId,
              vaultId: vaultId,
              vaultKeyVersion: epoch.vaultKeyVersion,
              suites: suites,
              current: current,
              next: next,
            ),
          },
      ];

      final packages = source.scriptGrants.isEmpty
          ? const <Map<String, Object?>>[]
          : await _scriptPackages().rebuildScriptPackagesForSigningKey(
              organizationId: organizationId,
              vaultId: vaultId,
              grants: source.scriptGrants,
              signer: next,
              memberPrivateKey: memberPrivateKey,
            );

      await _remote.migrate(vaultId, {
        'vaultId': vaultId,
        'expectedManifestSigningKeyVersion': current.keyVersion,
        'vaultManifestSigningPublicKey': next.publicKeyContract(),
        'continuitySignature': continuitySignature,
        'manifestSigningPrivateKey': privateKeyEnvelope,
        'agentDiscoveryEnvelopes': discovery,
        'agentWrappedVaultKeys': wrappers,
        'scriptExecutionPackages': [
          for (final (index, grant) in source.scriptGrants.indexed)
            {
              'grantId': grant.grantId,
              'scriptExecutionPackage': packages[index],
            },
        ],
      });
    } finally {
      current?.dispose();
      next?.dispose();
      messageKey?.dispose();
      opened?.dispose();
    }
  }

  /// Re-signs a FULL grant wrapper with the new key, reusing its sealed Vault
  /// key verbatim. The existing producer signature is first verified with
  /// the current key and the wrapper's scope with the source item, so a
  /// substituted wrapper is never endorsed by the new key.
  Map<String, Object?> _resignAgentWrappedVaultKey(
    VaultSigningKeyMigrationFullGrant grant, {
    required String organizationId,
    required String vaultId,
    required int vaultKeyVersion,
    required SignatureSuiteService suites,
    required VaultSigner current,
    required VaultSigner next,
  }) {
    final existing = _withoutNulls(grant.agentWrappedVaultKey);
    verifyVaultProducerSignature(
      suites: suites,
      pinned: current.publication,
      context: VaultSignatureContexts.agentWrappedVaultKey,
      object: existing,
    );
    final wrapped = existing['wrappedVaultKey'];
    final descriptor = wrapped is Map ? wrapped['descriptor'] : null;
    final scope = descriptor is Map ? descriptor['scope'] : null;
    if (descriptor is! Map ||
        scope is! Map ||
        WrapperPurpose.parseWire(descriptor['purpose']) !=
            WrapperPurpose.agentVaultKey ||
        scope['organizationId'] != organizationId ||
        scope['vaultId'] != vaultId ||
        scope['grantOrRequestId'] != grant.grantId ||
        scope['agentId'] != grant.agentId ||
        descriptor['wrappedKeyVersion'] != vaultKeyVersion) {
      throw const FormatException('FULL grant wrapper binding mismatch');
    }
    final unsigned = <String, Object?>{
      'signatureSuiteId': ?next.producerSignatureSuiteId,
      'vaultSigningKeyFingerprint': next.fingerprint,
      'vaultSigningKeyVersion': next.keyVersion,
      'wrappedVaultKey': wrapped,
    };
    return {
      ...unsigned,
      'producerSignature': next.signProducer(
        VaultSignatureContexts.agentWrappedVaultKey,
        unsigned,
      ),
    };
  }

  static int _nextEnvelopeRevision(Map<String, dynamic> vault) {
    final envelope = VaultRotationCryptoService.canonicalPrivateKeyEnvelope(
      vault,
      EnvelopePurpose.manifestPrivateByVk,
    );
    final revision = (envelope['descriptor'] as Map)['resourceRevision'];
    if (revision is! String) {
      throw const FormatException('Malformed Vault signing key revision');
    }
    return int.parse(revision) + 1;
  }

  /// key-wrapper/v1 omits absent descriptor fields inside signed objects;
  /// an explicit null from transport deserialization is dropped.
  static Map<String, Object?> _withoutNulls(Map<String, dynamic> value) => {
    for (final entry in value.entries)
      if (entry.value != null)
        entry.key: entry.value is Map
            ? _withoutNulls(Map<String, dynamic>.from(entry.value as Map))
            : entry.value,
  };
}
