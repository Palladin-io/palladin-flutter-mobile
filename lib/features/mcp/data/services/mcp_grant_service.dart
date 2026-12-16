import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/member_key_authority.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../grants/data/datasources/grants_remote_datasource.dart';
import '../../../grants/data/models/grant_model.dart';
import '../../../grants/domain/entities/grant.dart';
import '../../../vault/data/datasources/vault_remote_datasource.dart';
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
    this._crypto = const McpCryptoService(),
  });

  final McpRemoteDatasource _remote;
  final GrantsRemoteDatasource _grants;
  final VaultRemoteDatasource _vaults;
  final VaultRotationCryptoService _keys;
  final McpEntryReader _reader;
  final McpCryptoService _crypto;

  /// Scopes by grant id. A scope that does not open is left out, so it cannot
  /// hide the other grants.
  Future<Map<String, McpGrantScope>> openScopes(List<GrantModel> grants) async {
    final byServer = <(String, String), List<GrantModel>>{};
    for (final grant in grants) {
      final entryId = grant.entryId;
      if (grant.type == GrantScope.mcpAccess &&
          entryId != null &&
          grant.memberScope != null &&
          grant.packageRevision != null) {
        (byServer[(grant.vaultId, entryId)] ??= []).add(grant);
      }
    }
    final scopes = <String, McpGrantScope>{};
    for (final MapEntry(key: (vaultId, entryId), value: items)
        in byServer.entries) {
      try {
        final session = _reader.session();
        final server = _reader.find(vaultId, entryId);
        if (server == null) continue;
        await _reader.withServer(session, server, (material) {
          for (final grant in items) {
            try {
              scopes[grant.id] = _crypto.openGrantScope(
                material,
                grantId: grant.id,
                packageRevision: grant.packageRevision!,
                envelope: grant.memberScope!,
              );
            } on core.PalladinCryptoException {
              AppLogger.w('Mcp', 'A grant scope did not open');
            }
          }
        });
      } on McpException {
        AppLogger.w('Mcp', 'Grant scopes of a server are unavailable');
      }
    }
    return scopes;
  }

  /// Replaces the scope a member saw on [shown] with [scope], for exactly the
  /// [server] they saw.
  Future<void> changeScope(
    McpServer server,
    Grant shown,
    McpGrantScope scope,
  ) async {
    final packageRevision = shown.mcpPackageRevision;
    if (packageRevision == null || !scope.isComplete) {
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
    if (epoch == null ||
        publicKey == null ||
        keySuiteId == null ||
        keyVersion == null) {
      throw const McpException(McpErrorKind.unverified);
    }
    await _withPackages(session, server, (seal) async {
      final change = seal(
        grantId: shown.id,
        packageRevision: packageRevision,
        scope: (_) => scope,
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
  /// as the member sees it. Returns how many grants work again.
  Future<int> repair(McpServer server) async {
    final session = _reader.session();
    final outdated = [
      for (final grant in await _remote.dependentGrants(
        server.entry.vaultId,
        server.entry.id,
      ))
        if (grant.needsRefresh && grant.mcpEntryId == server.entry.id) grant,
    ];
    if (outdated.isEmpty) return 0;
    var repaired = 0;
    await _withPackages(session, server, (seal) async {
      for (final grant in outdated) {
        try {
          final change = seal(
            grantId: grant.grantId,
            packageRevision: grant.packageRevision,
            scope: (material) => _crypto.openGrantScope(
              material,
              grantId: grant.grantId,
              packageRevision: grant.packageRevision,
              envelope: grant.memberScope,
            ),
            recipient: grant.recipient,
          );
          await _send(session, server, grant.grantId, change);
          repaired++;
        } on core.PalladinCryptoException {
          // One grant that does not open must not stop the others.
          AppLogger.w('Mcp', 'A grant could not be sealed again');
        } on DioException catch (error) {
          // 409: another client repaired it first.
          if (error.response == null) rethrow;
          AppLogger.w('Mcp', 'A grant was not repaired');
        }
      }
    });
    return repaired;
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
    final vault = await _vaults.getEncryptedVault(vaultId);
    if (vault['id'] != vaultId ||
        vault['organizationId'] != session.organizationId) {
      throw const McpException(McpErrorKind.unverified);
    }
    core.SecretKeyHandle? vaultKey;
    VaultSigner? signer;
    try {
      vaultKey = await _keys.openMemberVaultKey(
        vault['memberVaultKey'] as Map<String, dynamic>,
        session.memberPrivateKey,
        memberKeyVersion: MemberKeyAuthority.of(
          session.memberPrivateKey,
        ).keyVersion,
        expectedOrganizationId: session.organizationId,
        expectedVaultId: vaultId,
      );
      final signing = signer = await _keys.openVaultSigner(
        vault: vault,
        vaultKey: vaultKey,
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
              required scope,
              required recipient,
            }) {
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
                scope: scope(material),
                recipient: recipient,
                signer: signing,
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
      vaultKey?.dispose();
    }
  }

  Future<void> _withKeySecret(
    McpSession session,
    McpServer server,
    Future<void> Function(McpPackageSecret? key) run,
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
      required McpGrantScope Function(McpServerMaterial material) scope,
      required McpPackageRecipient recipient,
    });
