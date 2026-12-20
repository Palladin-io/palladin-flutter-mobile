import 'dart:async';

import 'package:dio/dio.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/envelope/envelope_contract.dart';
import '../../../grants/domain/entities/grant.dart';
import '../../../vault/data/services/vault_protocol/vault_signing_key.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../domain/entities/mcp_server.dart';
import '../../domain/exceptions/mcp_exceptions.dart';
import '../../domain/repositories/mcp_repository.dart';
import '../datasources/mcp_remote_datasource.dart';
import '../mcp_address.dart';
import '../models/mcp_server_model.dart';
import '../services/mcp_crypto_service.dart';
import '../services/mcp_entry_reader.dart';
import '../services/mcp_grant_service.dart';
import '../services/mcp_server_material.dart';
import '../services/mcp_server_editing.dart';
import '../services/mcp_state_key_rotation.dart';
import '../../../vault/data/services/canonical_entry_detail_service.dart';
import '../../../vault/data/services/entry_revision_floors.dart';

class McpRepositoryImpl implements McpRepository {
  McpRepositoryImpl({
    required this._remote,
    required this._reader,
    required this._grants,
    required this._canRepairGrants,
    required this._rotation,
    required this._revoked,
    required this._editing,
    this._crypto = const McpCryptoService(),
    this._now = DateTime.now,
  });

  final McpServerEditing _editing;

  final McpRemoteDatasource _remote;
  final McpEntryReader _reader;
  final McpGrantService _grants;
  final Future<bool> Function() _canRepairGrants;
  final McpStateKeyRotation _rotation;
  final RevokedMcpGrants _revoked;

  static const _lostRace = {
    'mcp-policy-stale',
    'mcp-state-stale',
    'mcp-package-stale',
    'mcp-lease-lost',
    'stale-revision',
  };
  static const _maximumAttempts = 5;
  final McpCryptoService _crypto;
  final DateTime Function() _now;

  @override
  List<EntryEntity> keyEntries(String vaultId) => _reader.keyEntries(vaultId);

  @override
  Future<McpServerConnection> connection(EntryEntity entry) =>
      _guard(() => _editing.connection(entry));

  @override
  Future<McpPreviousSession> updateServer(
    McpServer server,
    McpServerEdit edit,
  ) => _guard(() => _editing.save(server, edit));

  @override
  Future<McpSignInAccount> signInForEdit(McpServer server, String url) =>
      _guard(() => _editing.signIn.signIn(server.entry.id, url));

  @override
  void cancelEditSignIn() => _editing.signIn.clear();

  @override
  Future<Map<String, String>> toolNames(String vaultId, String entryId) async {
    try {
      final session = _reader.session();
      final entry = _reader.find(vaultId, entryId);
      if (entry == null || entry.type != EntryType.mcp) return const {};
      // Nothing read with an earlier unlock stays in memory.
      _toolNames.removeWhere(
        (_, cached) => !identical(cached.key, session.memberPrivateKey),
      );
      final cached = _toolNames[entryId];
      if (cached != null &&
          identical(cached.key, session.memberPrivateKey) &&
          cached.revision == entry.currentRevision &&
          _now().difference(cached.at) < _toolNamesFresh) {
        return cached.names;
      }
      final model = await _remote.server(vaultId, entryId);
      final names = await _reader.withServer(session, entry, readOnly: true, (
        material,
      ) async {
        final catalog = (await _crypto.openDocuments(
          session,
          material,
          model,
        )).catalog;
        return catalog == null
            ? const <String, String>{}
            : await _crypto.toolNames(material, catalog);
      });
      session.requireCurrent();
      _toolNames[entryId] = (
        key: session.memberPrivateKey,
        revision: entry.currentRevision,
        at: _now(),
        names: names,
      );
      return names;
    } catch (_) {
      // A log row falls back to the shortened reference.
      return const {};
    }
  }

  static const _toolNamesFresh = Duration(seconds: 30);

  /// Per server, valid only for the unlocked key and Entry revision it was
  /// read with.
  final _toolNames =
      <
        String,
        ({Object key, String revision, DateTime at, Map<String, String> names})
      >{};

  @override
  Future<Map<String, McpServerAttention>> attention() => _guard(() async {
    final attention = <String, McpServerAttention>{};
    ({String vaultId, String entryId})? after;
    while (true) {
      final page = await _remote.servers(after: after);
      for (final item in page.items) {
        final entryId = item['entryId'] as String;
        if (item['connectionState'] == 'reconnectRequired') {
          attention[entryId] = McpServerAttention.reconnectRequired;
        } else if (item['pendingCatalogChange'] == true) {
          attention[entryId] = McpServerAttention.catalogChange;
        }
      }
      if (!page.hasMore || page.items.isEmpty) return attention;
      final last = page.items.last;
      after = (
        vaultId: last['vaultId'] as String,
        entryId: last['entryId'] as String,
      );
    }
  });

  @override
  Future<McpServer> server(String vaultId, String entryId) => _guard(() async {
    final session = _reader.session();
    final entry = _reader.find(vaultId, entryId);
    if (entry == null || entry.type != EntryType.mcp) {
      throw const McpException(McpErrorKind.notFound);
    }
    final model = await _remote.server(vaultId, entryId);
    _reader.requireFreshDocuments(
      entry,
      stateRevision: model.stateRevision,
      policyRevision: model.policyRevision,
      catalogRevision: model.catalogRevision,
    );
    final (:opened, :details) = await _reader.withServer(
      session,
      entry,
      readOnly: true,
      (material) async => (
        opened: await _crypto.openDocuments(session, material, model),
        details: _details(vaultId, material, model),
      ),
    );
    final (shown, tools, catalogChange) = await _crypto.shownDocuments(
      model,
      opened,
      now: _now(),
    );
    final keyEntry = details.keyEntry;
    final keyBehind = switch (keyEntry?.entry) {
      null => false,
      final key => await _reader.isBehind(key),
    };
    session.requireCurrent();
    return McpServer(
      entry: entry,
      behind: keyBehind || await _reader.isBehind(entry),
      address: details.address,
      extraHeaderNames: details.extraHeaderNames,
      signInHost: details.signInHost,
      description: details.description,
      authKind: keyEntry == null ? McpAuthKind.oauth : McpAuthKind.apiKey,
      keyEntry: keyEntry,
      signInEntry: details.signInEntry,
      // A state this release does not know is only not shown.
      status: McpConnectionStatus.values.asNameMap()[model.connectionState],
      lastRefreshedAt: switch (model.lastRefreshedAt) {
        null => null,
        final at => DateTime.parse(at).toLocal(),
      },
      autoRefresh: details.autoRefresh,
      // The stricter of the server's and the sealed value applies, as in the
      // Agent runtime.
      agentsCanReconnect:
          model.agentsCanReconnect &&
          shown.policy['agentsCanReconnect'] == true,
      autoApproveToolChanges:
          model.autoApproveToolChanges &&
          shown.policy['autoApproveToolChanges'] == true,
      tools: tools,
      catalogChange: catalogChange,
      stateKeyRotationRequired: model.stateKeyRotationRequired,
      skippedToolCount: shown.catalog?['skippedToolCount'] as int? ?? 0,
      shown: shown,
    );
  });

  /// Everything shown from the MemberSecret itself; no key or header value.
  ({
    String address,
    List<String> extraHeaderNames,
    String? signInHost,
    String description,
    McpLinkedEntry? keyEntry,
    McpLinkedEntry? signInEntry,
    bool? autoRefresh,
  })
  _details(String vaultId, McpServerMaterial material, McpServerModel model) {
    final signInHost = switch (material.issuer) {
      null => null,
      final issuer => _crypto.host(issuer),
    };
    return (
      address: maskedMcpAddress(material.serverUrl),
      extraHeaderNames: material.extraHeaderNames,
      signInHost: signInHost == _crypto.host(material.serverUrl)
          ? null
          : signInHost,
      description: material.description ?? '',
      keyEntry: _linked(vaultId, material.keyEntryId),
      signInEntry: _linked(vaultId, material.signInEntryId),
      autoRefresh: _crypto.hasRefreshToken(material, model),
    );
  }

  McpLinkedEntry? _linked(String vaultId, String? entryId) => entryId == null
      ? null
      : McpLinkedEntry(entryId: entryId, entry: _reader.find(vaultId, entryId));

  @override
  Future<void> setAgentsCanReconnect(
    McpServer server, {
    required bool enabled,
  }) => _updatePolicy(
    server,
    (_, shown) => shown.policyWithAgentReconnect(enabled),
  );

  @override
  Future<void> setAutoApproveToolChanges(
    McpServer server, {
    required bool enabled,
  }) {
    if (!enabled) {
      return _updatePolicy(
        server,
        (_, shown) {
          final catalog = shown.catalog;
          if (catalog == null || server.tools == null) {
            throw const McpException(McpErrorKind.unverified);
          }
          return shown.policyWithApproval(
            approvedToolsDigest: _crypto.approvedToolsDigest(catalog),
          );
        },
        extra: (_, shown) => {'expectedCatalogRevision': shown.catalogRevision},
      );
    }
    return _guard(() async {
      final session = _reader.session();
      final shown = server.shown as McpShownDocuments;
      final (:update, :publication) = await _reader.withServer(
        session,
        server.entry,
        (material) {
          final catalog = shown.catalog;
          final proposal = shown.proposal;
          return (
            update: _policyUpdate(material, shown, shown.policyWithApproval()),
            // Sealed first, because saving the policy deletes the proposal. One
            // made for another catalog is left to the Agent runtime.
            publication:
                catalog != null &&
                    proposal != null &&
                    proposal.baseCatalogRevision == shown.catalogRevision
                ? _proposalAsCatalog(material, catalog, shown)
                : null,
          );
        },
      );
      session.requireCurrent();
      await _remote.updatePolicy(server.entry.vaultId, server.entry.id, update);
      if (publication == null) return;
      session.requireCurrent();
      try {
        await _remote.publishCatalog(
          server.entry.vaultId,
          server.entry.id,
          publication,
        );
      } on DioException {
        // The setting is saved. An Agent may have been faster, and otherwise
        // the Agent runtime publishes the same tools.
      }
    });
  }

  /// Null when the proposal does not verify; it must not block the setting.
  Map<String, Object?>? _proposalAsCatalog(
    McpServerMaterial material,
    Map<String, dynamic> catalog,
    McpShownDocuments shown,
  ) {
    try {
      return _crypto.sealProposalAsCatalog(material, catalog, shown.proposal!);
    } on core.PalladinCryptoException {
      return null;
    }
  }

  @override
  Future<void> classifyTool(
    McpServer server,
    McpTool tool,
    McpToolClassification? classification,
  ) {
    final to = classification?.access ?? tool.serverAccess;
    return _updatePolicy(
      server,
      (_, shown) =>
          shown.policyWithClassification(tool.name, classification?.name),
      // The same class set by hand changes nothing the audit log compares.
      extra: (material, _) => to == tool.access
          ? const {}
          : {
              'classificationChange': {
                'toolRef': _crypto.toolRef(material, tool.name),
                'from': tool.access.name,
                'to': to.name,
              },
            },
    );
  }

  @override
  Future<void> changeGrantScope(
    McpServer server,
    Grant grant,
    McpGrantScope scope,
  ) => _guard(() => _grants.changeScope(server, grant, scope));

  @override
  Future<McpRepair> repairGrants(McpServer server) async =>
      await _canRepairGrants()
      ? await _guard(() => _grants.repair(server))
      : const McpRepair();

  @override
  Future<void> decideCatalogChange(McpServer server, {required bool approve}) =>
      _guard(() async {
        final change = server.catalogChange;
        final shown = server.shown as McpShownDocuments;
        final proposal = shown.proposalDocument;
        if (change == null || proposal == null) {
          throw const McpException(McpErrorKind.changed);
        }
        final session = _reader.session();
        final vaultId = server.entry.vaultId;
        if (!approve) {
          // Rejecting seals nothing, but still only what the member saw.
          await _reader.withServer(session, server.entry, (_) {});
          session.requireCurrent();
          await _remote.rejectCatalogChange(
            vaultId,
            server.entry.id,
            change.changeId,
          );
          return;
        }
        final decision = await _reader.withServer(
          session,
          server.entry,
          (material) => _crypto.sealApprovedChange(material, shown, proposal),
        );
        session.requireCurrent();
        await _remote.approveCatalogChange(
          vaultId,
          server.entry.id,
          change.changeId,
          decision,
        );
      });

  @override
  Future<void> rotateStateKey(String vaultId, String entryId) async {
    if (!await _canRepairGrants()) return;
    for (var attempt = 1; ; attempt++) {
      try {
        // Read again each time: a rotation by another client proves nothing.
        await _rotation.rotate(await server(vaultId, entryId));
        return;
      } on DioException catch (error) {
        final code = mcpErrorCode(error);
        if (code == 'mcp-grant-refresh-incomplete') {
          throw const McpException(McpErrorKind.accessNotEnded);
        }
        if (!_lostRace.contains(code) || attempt >= _maximumAttempts) {
          throw const McpException(McpErrorKind.accessNotEnded);
        }
      } on core.PalladinCryptoException {
        // Includes `mcp-keys-changed`: nothing was sent.
        throw const McpException(McpErrorKind.accessNotEnded);
      } on McpException catch (error) {
        if (error.kind == McpErrorKind.locked) rethrow;
        if (error.kind != McpErrorKind.changed || attempt >= _maximumAttempts) {
          throw const McpException(McpErrorKind.accessNotEnded);
        }
      }
      await _reader.waitForCurrent(vaultId);
      await Future<void>.delayed(Duration(milliseconds: 250 * attempt));
    }
  }

  @override
  Future<void> resumeRotations() async {
    if (!await _canRepairGrants()) return;
    for (final (vaultId, entryId) in await _revoked.pendingServers()) {
      try {
        await rotateStateKey(vaultId, entryId);
      } on McpException {
        // The next unlock or opening of the server tries again.
      }
    }
  }

  @override
  Future<void> noteRevoked(String vaultId, String entryId, String grantId) =>
      _grants.noteRevoked(vaultId, entryId, grantId);

  @override
  Future<void> forgetRevoked(String vaultId, String entryId, String grantId) =>
      _grants.forgetRevoked(vaultId, entryId, grantId);

  @override
  Future<McpAccessRequest> accessRequest(
    String vaultId,
    String entryId,
    String grantId,
  ) async {
    final shown = await server(vaultId, entryId);
    return _guard(() async {
      final opened = await _grants.openRequest(shown, grantId);
      return McpAccessRequest(
        grantId: grantId,
        agentId: opened.agentId,
        agentName: opened.agentName,
        reason: opened.reason,
        requestedScope: opened.scope,
        server: shown,
        approval: opened,
      );
    });
  }

  @override
  Future<void> approveAccess(
    McpAccessRequest request,
    McpGrantScope scope, {
    DateTime? expiresAt,
    int? queryLimit,
  }) => _guard(
    () => _grants.approveRequest(
      request.server,
      request.approval as McpOpenedRequest,
      scope,
      expiresAt: expiresAt,
      queryLimit: queryLimit,
    ),
  );

  Future<void> _updatePolicy(
    McpServer server,
    Map<String, dynamic> Function(
      McpServerMaterial material,
      McpShownDocuments shown,
    )
    next, {
    Map<String, Object?> Function(
      McpServerMaterial material,
      McpShownDocuments shown,
    )?
    extra,
  }) => _guard(() async {
    final session = _reader.session();
    final shown = server.shown as McpShownDocuments;
    final update = await _reader.withServer(
      session,
      server.entry,
      (material) => {
        ..._policyUpdate(material, shown, next(material, shown)),
        ...?extra?.call(material, shown),
      },
    );
    session.requireCurrent();
    await _remote.updatePolicy(server.entry.vaultId, server.entry.id, update);
  });

  Map<String, Object?> _policyUpdate(
    McpServerMaterial material,
    McpShownDocuments shown,
    Map<String, dynamic> policy,
  ) => {
    'expectedPolicyRevision': shown.policyRevision,
    'policy': _crypto.sealNextPolicy(material, shown.policyRevision, policy),
    'autoApproveToolChanges': policy['autoApproveToolChanges'],
    'agentsCanReconnect': policy['agentsCanReconnect'],
  };

  Future<T> _guard<T>(Future<T> Function() operation) async {
    try {
      return await operation();
    } on DioException catch (error) {
      throw McpException(switch (error.response?.statusCode) {
        null => McpErrorKind.networkError,
        403 => McpErrorKind.forbidden,
        404 => McpErrorKind.notFound,
        409 => McpErrorKind.changed,
        _ => McpErrorKind.unknown,
      });
    } on core.PalladinCryptoException catch (error) {
      throw McpException(switch (error.message) {
        'mcp-recipient-changed' => McpErrorKind.recipientChanged,
        'mcp-grant-expired' => McpErrorKind.expired,
        _ => McpErrorKind.unverified,
      });
    } on EnvelopeException {
      throw const McpException(McpErrorKind.unverified);
    } on CanonicalEntryDetailException catch (error) {
      throw McpException(switch (error.kind) {
        CanonicalEntryDetailError.behind => McpErrorKind.behind,
        CanonicalEntryDetailError.conflict => McpErrorKind.changed,
        CanonicalEntryDetailError.forbidden => McpErrorKind.forbidden,
        CanonicalEntryDetailError.notFound => McpErrorKind.notFound,
        CanonicalEntryDetailError.network => McpErrorKind.networkError,
        _ => McpErrorKind.unverified,
      });
    } on ClientSigningKeyException {
      throw const McpException(McpErrorKind.unverified);
    } on FormatException {
      throw const McpException(McpErrorKind.unverified);
    }
  }
}
