import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/member_key_authority.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../grants/data/datasources/grants_remote_datasource.dart';
import '../../../grants/data/models/grant_model.dart';
import '../../../grants/domain/entities/grant.dart';
import '../../../vault/data/datasources/agent_discovery_remote_datasource.dart';
import '../../../vault/data/datasources/vault_remote_datasource.dart';
import '../../../vault/data/services/entry_revision_floors.dart';
import '../../../vault/data/services/vault_protocol/vault_signing_key.dart';
import '../../../vault/data/services/vault_rotation_crypto_service.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../domain/entities/mcp_server.dart';
import '../../domain/exceptions/mcp_exceptions.dart';
import '../datasources/mcp_remote_datasource.dart';
import '../models/mcp_server_model.dart';
import 'mcp_crypto_service.dart';
import 'mcp_entry_reader.dart';
import 'mcp_server_material.dart';

/// Opens the tool scopes of `McpAccess` grants and seals their next packages.
///
/// A package joins the server's address with its current key under the Vault's
/// signature, so both Entries come only from [McpEntryReader]: at the revision
/// the member saw, never from an endpoint.
class McpGrantService {
  const McpGrantService({
    required this._remote,
    required this._grants,
    required this._vaults,
    required this._keys,
    required this._reader,
    required this._discovery,
    required this._revoked,
    this._crypto = const McpCryptoService(),
    this._now = DateTime.now,
  });

  final McpRemoteDatasource _remote;
  final GrantsRemoteDatasource _grants;
  final VaultRemoteDatasource _vaults;
  final VaultRotationCryptoService _keys;
  final McpEntryReader _reader;
  final AgentDiscoveryRemote _discovery;
  final RevokedMcpGrants _revoked;

  /// Called before a revoke goes out, so an unknown result still counts.
  Future<void> noteRevoked(String vaultId, String entryId, String grantId) =>
      _revoked.addRevoked(vaultId, entryId, grantId);

  /// Only for a revoke the server refused.
  Future<void> forgetRevoked(String vaultId, String entryId, String grantId) =>
      _revoked.removeRevoked(vaultId, entryId, grantId);
  final McpCryptoService _crypto;
  final DateTime Function() _now;

  /// Scopes by grant id. A scope that does not open is left out, so it cannot
  /// hide the other grants.
  Future<Map<String, McpGrantScope>> openScopes(List<GrantModel> grants) async {
    final byVault = <String, Map<String, List<GrantModel>>>{};
    for (final grant in grants) {
      final entryId = grant.entryId;
      if (grant.type == GrantScope.mcpAccess &&
          entryId != null &&
          grant.memberScope != null &&
          grant.packageRevision != null) {
        ((byVault[grant.vaultId] ??= {})[entryId] ??= []).add(grant);
      }
    }
    final scopes = <String, McpGrantScope>{};
    for (final MapEntry(key: vaultId, value: servers) in byVault.entries) {
      try {
        final session = _reader.session();
        await _withVaultKey(session, vaultId, (_, vaultKey) async {
          for (final MapEntry(key: entryId, value: items) in servers.entries) {
            await _openServerScopes(session, vaultKey, entryId, items, scopes);
          }
        });
      } catch (_) {
        AppLogger.w('Mcp', 'Grant scopes of a Vault are unavailable');
      }
    }
    return scopes;
  }

  Future<void> _openServerScopes(
    McpSession session,
    McpVaultKey vaultKey,
    String entryId,
    List<GrantModel> grants,
    Map<String, McpGrantScope> scopes,
  ) async {
    try {
      final server = _reader.find(grants.first.vaultId, entryId);
      if (server == null) return;
      await _reader.withServer(session, server, readOnly: true, (material) {
        for (final grant in grants) {
          try {
            scopes[grant.id] = _crypto.openGrantScope(
              material,
              vaultKey: vaultKey,
              grantId: grant.id,
              packageRevision: grant.packageRevision!,
              envelope: grant.memberScope!,
            );
          } catch (_) {
            AppLogger.w('Mcp', 'A grant scope did not open');
          }
        }
      });
    } catch (_) {
      AppLogger.w('Mcp', 'Grant scopes of a server are unavailable');
    }
  }

  /// Replaces the scope a member saw on [shown] with [scope], for exactly the
  /// [server] they saw.
  Future<void> changeScope(
    McpServer server,
    Grant shown,
    McpGrantScope scope,
  ) async {
    final packageRevision = shown.mcpPackageRevision;
    if (packageRevision == null ||
        !scope.isComplete ||
        (await _revoked.revokedOn(
          server.entry.vaultId,
          server.entry.id,
        )).contains(shown.id)) {
      throw const McpException(McpErrorKind.changed);
    }
    final session = _reader.session();
    final grant = await _grants.getGrant(server.entry.vaultId, shown.id);
    final epoch = grant.agentAccessEpoch;
    final publicKey = grant.agentPublicKey;
    final keySuiteId = grant.agentKeySuiteId;
    final keyVersion = grant.recipientAgentKeyVersion;
    if (grant.id != shown.id ||
        grant.type != GrantScope.mcpAccess ||
        grant.entryId != server.entry.id ||
        grant.agentId == null ||
        grant.agentId != shown.agentId ||
        grant.packageRevision != packageRevision) {
      throw const McpException(McpErrorKind.changed);
    }
    final memberScope = grant.memberScope;
    if (epoch == null ||
        publicKey == null ||
        keySuiteId == null ||
        keyVersion == null ||
        memberScope == null) {
      throw const McpException(McpErrorKind.unverified);
    }
    await _withPackages(session, server, (seal) async {
      final change = seal(
        grantId: shown.id,
        packageRevision: packageRevision,
        memberScope: memberScope,
        scope: scope,
        recipient: McpPackageRecipient(
          agentId: grant.agentId!,
          accessEpoch: epoch,
          publicKey: publicKey,
          keySuiteId: keySuiteId,
          keyVersion: keyVersion,
        ),
      );
      await _send(session, server, shown.id, change);
    });
  }

  /// Seals again, with unchanged scopes, the packages an Agent cannot use any
  /// more, for example after the server was restored. It seals only [server]
  /// as the member sees it, and only for the Agent key the member approved.
  Future<McpRepair> repair(McpServer server) async {
    final session = _reader.session();
    // A grant revoked here stays out whatever the server lists.
    final revoked = await _revoked.revokedOn(
      server.entry.vaultId,
      server.entry.id,
    );
    final outdated = [
      for (final grant in await _remote.dependentGrants(
        server.entry.vaultId,
        server.entry.id,
      ))
        if (grant.needsRefresh &&
            grant.mcpEntryId == server.entry.id &&
            !revoked.contains(grant.grantId))
          grant,
    ];
    final repaired = <String>{};
    final keyChanged = <String>{};
    if (outdated.isEmpty) return const McpRepair();
    await _withPackages(session, server, (seal) async {
      for (final grant in outdated) {
        try {
          final change = seal(
            grantId: grant.grantId,
            packageRevision: grant.packageRevision,
            memberScope: grant.memberScope,
            recipient: grant.recipient,
          );
          await _send(session, server, grant.grantId, change);
          repaired.add(grant.grantId);
        } on core.PalladinCryptoException catch (error) {
          // The core refuses an Agent key the member did not approve; only a
          // revoke and a new grant change it. One failure stops no other grant.
          if (error.message == 'mcp-recipient-changed') {
            keyChanged.add(grant.grantId);
          }
          AppLogger.w('Mcp', 'A grant was not sealed again');
        } on DioException catch (error) {
          // 409: another client repaired it first.
          if (error.response == null) rethrow;
          AppLogger.w('Mcp', 'A grant was not repaired');
        }
      }
    });
    return McpRepair(repaired: repaired, keyChanged: keyChanged);
  }

  /// Opens a pending access request for [server]: the Agent's reason and the
  /// scope it asked for, verified by the core against this route.
  Future<McpOpenedRequest> openRequest(McpServer server, String grantId) async {
    final session = _reader.session();
    final vaultId = server.entry.vaultId;
    final raw = await _remote.grant(vaultId, grantId);
    final agentId = raw['agentId'];
    if (raw['id'] != grantId ||
        raw['vaultId'] != vaultId ||
        raw['type'] != 'mcpAccess' ||
        raw['status'] != 'pending' ||
        raw['mcpEntryId'] != server.entry.id ||
        agentId is! String) {
      throw const McpException(McpErrorKind.changed);
    }
    final current = (await _discovery.list(
      vaultId,
    )).where((agent) => agent.agentId == agentId && agent.isCurrent).length;
    if (current != 1) throw const McpException(McpErrorKind.unverified);
    late ({String reason, McpGrantScope scope}) opened;
    await _withVaultKey(session, vaultId, (vault, vaultKey) async {
      opened = _crypto.openAccessReason(
        envelope: raw['encryptedReason'] as Map<String, dynamic>,
        vaultPrivateKeys: vault['vaultPrivateKeys'] as List,
        vaultKey: vaultKey,
        agentSigningKey: raw['agentSigningKey'] as Map<String, dynamic>,
        expected: {
          'organizationId': session.organizationId,
          'vaultId': vaultId,
          'entryId': server.entry.id,
          'grantId': grantId,
          'agentId': agentId,
          'vaultAgentMessageKeySuiteId': vault['vaultAgentMessageKeySuiteId'],
        },
      );
    });
    session.requireCurrent();
    return McpOpenedRequest(
      grantId: grantId,
      agentId: agentId,
      agentName: raw['agentName'] as String?,
      reason: opened.reason,
      scope: opened.scope,
      recipient: McpPackageRecipient(
        agentId: agentId,
        accessEpoch: raw['agentAccessEpoch'] as int,
        publicKey: raw['agentPublicKey'] as String,
        keySuiteId: raw['agentKeySuiteId'] as String,
        keyVersion: raw['recipientAgentKeyVersion'] as int,
      ),
    );
  }

  /// Approves [request] for exactly [server] with the member's [scope]: the
  /// first package names the Agent key the member approved now.
  Future<void> approveRequest(
    McpServer server,
    McpOpenedRequest request,
    McpGrantScope scope, {
    DateTime? expiresAt,
    int? queryLimit,
  }) async {
    if (!scope.isComplete) throw const McpException(McpErrorKind.changed);
    // A former Agent could otherwise keep reading states sealed for it.
    if (server.stateKeyRotationRequired) {
      throw const McpException(McpErrorKind.rotationPending);
    }
    final session = _reader.session();
    await _withPackages(session, server, (seal) async {
      final sealed = seal(
        grantId: request.grantId,
        packageRevision: '0',
        memberScope: null,
        recipient: request.recipient,
        scope: scope,
        expiresAt: expiresAt,
      );
      session.requireCurrent();
      await _remote.approveGrant(
        server.entry.vaultId,
        server.entry.id,
        request.grantId,
        {
          'package': sealed['package'],
          'memberScope': sealed['memberScope'],
          'expiresAt': expiresAt == null
              ? null
              : McpCryptoService.instant(expiresAt),
          'queryLimit': queryLimit,
        },
      );
    });
  }

  /// The first package of a new server's grant, sealed from the server and
  /// Key Entry this device is about to create. [recipient] is the Agent key
  /// the member approves now.
  Future<Map<String, Object?>> sealNewServerGrant({
    required String vaultId,
    required String grantId,
    required McpPackageSecret server,
    required McpPackageSecret? key,
    required McpPackageRecipient recipient,
    required McpGrantScope scope,
    DateTime? expiresAt,
  }) async {
    if (!scope.isComplete) throw const McpException(McpErrorKind.changed);
    final session = _reader.session();
    late Map<String, Object?> sealed;
    await _withVaultKey(session, vaultId, (vault, vaultKey) async {
      final signer = await _keys.openVaultSigner(
        vault: vault,
        vaultKey: vaultKey.handle,
      );
      McpServerMaterial? material;
      try {
        material = McpServerMaterial.open(
          server.bytes,
          scope: {
            'organizationId': session.organizationId,
            'vaultId': vaultId,
            'entryId': server.entryId,
          },
        );
        if (material.keyEntryId != key?.entryId) {
          throw const McpException(McpErrorKind.changed);
        }
        final package = _crypto.sealNextPackage(
          material,
          server: server,
          key: key,
          grantId: grantId,
          packageRevision: '0',
          scope: scope,
          recipient: recipient,
          signer: signer,
          vaultKey: vaultKey,
          expiresAt: expiresAt,
          now: _now(),
        );
        sealed = {
          'grantId': grantId,
          'package': package.package,
          'memberScope': package.memberScope,
        };
      } finally {
        material?.dispose();
        signer.dispose();
      }
    });
    session.requireCurrent();
    return sealed;
  }

  /// Fresh packages for a state key rotation: every grant of [server] except
  /// [excluded], sealed with the new MemberSecret [nextSecret]. The core
  /// opens each encrypted copy at the version of [previousSecret], the
  /// verified revision being replaced, keeps its recipient and refuses another.
  Future<List<Map<String, Object?>>> sealRotatedPackages(
    McpSession session,
    McpServer server, {
    required McpServerMaterial previous,
    required Uint8List previousSecret,
    required Uint8List nextSecret,
    required String nextRevision,
    required Set<String> excluded,
  }) => _withKeySecret(
    session,
    server,
    (key) => sealNextRevisionPackages(
      session,
      server,
      current: previous,
      nextSecret: nextSecret,
      nextRevision: nextRevision,
      key: key,
      excluded: excluded,
      replaced: previousSecret,
    ),
  );

  /// Fresh packages of every grant of [server] except [excluded] for its next
  /// revision [nextSecret] with the Key Entry [key]. Each scope stays as the
  /// encrypted copy at [current] names it. [replaced] is set only in a state
  /// key rotation.
  Future<List<Map<String, Object?>>> sealNextRevisionPackages(
    McpSession session,
    McpServer server, {
    required McpServerMaterial current,
    required Uint8List nextSecret,
    required String nextRevision,
    required McpPackageSecret? key,
    required Set<String> excluded,
    Uint8List? replaced,
  }) async {
    final vaultId = server.entry.vaultId;
    final grants = [
      for (final grant in await _remote.dependentGrants(
        vaultId,
        server.entry.id,
      ))
        if (grant.mcpEntryId == server.entry.id &&
            !excluded.contains(grant.grantId))
          grant,
    ];
    if (grants.isEmpty) return const [];
    final next = McpServerMaterial.open(
      Uint8List.fromList(nextSecret),
      scope: current.scope,
    );
    final packages = <Map<String, Object?>>[];
    try {
      await _withVaultKey(session, vaultId, (vault, vaultKey) async {
        final signer = await _keys.openVaultSigner(
          vault: vault,
          vaultKey: vaultKey.handle,
        );
        try {
          for (final grant in grants) {
            final scope = _crypto.openGrantScope(
              current,
              vaultKey: vaultKey,
              grantId: grant.grantId,
              packageRevision: grant.packageRevision,
              envelope: grant.memberScope,
            );
            final sealed = _crypto.sealNextPackage(
              next,
              server: McpPackageSecret(
                entryId: server.entry.id,
                revision: nextRevision,
                bytes: nextSecret,
              ),
              key: key,
              grantId: grant.grantId,
              packageRevision: grant.packageRevision,
              scope: scope,
              recipient: grant.recipient,
              signer: signer,
              vaultKey: vaultKey,
              copy: grant.memberScope,
              previous: replaced,
              now: _now(),
            );
            packages.add({
              'package': sealed.package,
              'memberScope': sealed.memberScope,
            });
          }
        } finally {
          signer.dispose();
        }
      });
    } finally {
      next.dispose();
    }
    return packages;
  }

  Future<void> _send(
    McpSession session,
    McpServer server,
    String grantId,
    Map<String, Object?> change,
  ) {
    session.requireCurrent();
    return _remote.changeGrantScope(
      server.entry.vaultId,
      server.entry.id,
      grantId,
      change,
    );
  }

  /// Opens the server, its Key Entry and the Vault's signing key for [run] and
  /// frees them afterwards.
  Future<void> _withPackages(
    McpSession session,
    McpServer server,
    Future<void> Function(_PackageSealer seal) run,
  ) async {
    final vaultId = server.entry.vaultId;
    await _withVaultKey(session, vaultId, (vault, vaultKey) async {
      VaultSigner? signer;
      try {
        final signing = signer = await _keys.openVaultSigner(
          vault: vault,
          vaultKey: vaultKey.handle,
        );
        await _withKeySecret(
          session,
          server,
          (key) => _reader.withSecret(session, server.entry, (bytes) async {
            final material = McpServerMaterial.open(
              bytes,
              scope: {
                'organizationId': session.organizationId,
                'vaultId': vaultId,
                'entryId': server.entry.id,
              },
            );
            try {
              if (material.keyEntryId != key?.entryId) {
                throw const McpException(McpErrorKind.changed);
              }
              await run(({
                required grantId,
                required packageRevision,
                required memberScope,
                required recipient,
                scope,
                expiresAt,
              }) {
                final opened = memberScope == null
                    ? null
                    : _crypto.openGrantScope(
                        material,
                        vaultKey: vaultKey,
                        grantId: grantId,
                        packageRevision: packageRevision,
                        envelope: memberScope,
                      );
                final chosen = scope ?? opened;
                if (chosen == null) {
                  throw const McpException(McpErrorKind.changed);
                }
                final sealed = _crypto.sealNextPackage(
                  material,
                  server: McpPackageSecret(
                    entryId: server.entry.id,
                    revision: server.entry.currentRevision,
                    bytes: bytes,
                  ),
                  key: key,
                  grantId: grantId,
                  packageRevision: packageRevision,
                  scope: chosen,
                  recipient: recipient,
                  signer: signing,
                  vaultKey: vaultKey,
                  copy: memberScope,
                  expiresAt: expiresAt,
                  now: _now(),
                );
                return {
                  'expectedPackageRevision': packageRevision,
                  'package': sealed.package,
                  'memberScope': sealed.memberScope,
                };
              });
            } finally {
              material.dispose();
            }
          }),
        );
      } finally {
        signer?.dispose();
      }
    });
  }

  /// Opens the member's own Vault key; its version comes from the opened key
  /// envelope, never from a response field.
  Future<void> _withVaultKey(
    McpSession session,
    String vaultId,
    Future<void> Function(Map<String, dynamic> vault, McpVaultKey key) run,
  ) async {
    final vault = await _vaults.getEncryptedVault(vaultId);
    final envelope = vault['memberVaultKey'];
    if (vault['id'] != vaultId ||
        vault['organizationId'] != session.organizationId ||
        envelope is! Map<String, dynamic>) {
      throw const McpException(McpErrorKind.unverified);
    }
    final handle = await _keys.openMemberVaultKey(
      envelope,
      session.memberPrivateKey,
      memberKeyVersion: MemberKeyAuthority.of(
        session.memberPrivateKey,
      ).keyVersion,
      expectedOrganizationId: session.organizationId,
      expectedVaultId: vaultId,
    );
    try {
      final version =
          ((envelope['wrappedVaultKey'] as Map)['descriptor']
              as Map)['wrappedKeyVersion'];
      if (version is! int) throw const McpException(McpErrorKind.unverified);
      await run(vault, McpVaultKey(handle, version));
    } finally {
      handle.dispose();
    }
  }

  Future<T> _withKeySecret<T>(
    McpSession session,
    McpServer server,
    Future<T> Function(McpPackageSecret? key) run,
  ) {
    final linked = server.keyEntry;
    if (linked == null) return run(null);
    final EntryEntity? entry = linked.entry;
    if (entry == null) throw const McpException(McpErrorKind.notFound);
    return _reader.withSecret(
      session,
      entry,
      (Uint8List bytes) => run(
        McpPackageSecret(
          entryId: entry.id,
          revision: entry.currentRevision,
          bytes: bytes,
        ),
      ),
    );
  }
}

/// Builds the body of one scope change from the opened server.
typedef _PackageSealer =
    Map<String, Object?> Function({
      required String grantId,
      required String packageRevision,

      /// Null for a member's new decision.
      required Map<String, dynamic>? memberScope,
      required McpPackageRecipient recipient,

      /// Null keeps the scope of the opened copy.
      McpGrantScope? scope,

      /// Only for a new decision, which has no copy yet.
      DateTime? expiresAt,
    });

/// A pending access request opened by the member, with the Agent key the
/// first package will name.
final class McpOpenedRequest {
  const McpOpenedRequest({
    required this.grantId,
    required this.agentId,
    required this.agentName,
    required this.reason,
    required this.scope,
    required this.recipient,
  });

  final String grantId;
  final String agentId;
  final String? agentName;
  final String reason;
  final McpGrantScope scope;
  final McpPackageRecipient recipient;
}
