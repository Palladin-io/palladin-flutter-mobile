import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../../vault/data/services/canonical_entry_detail_service.dart';
import '../../../vault/data/services/entry_revision_floors.dart';
import '../../domain/entities/mcp_server.dart';
import '../../domain/exceptions/mcp_exceptions.dart';
import '../datasources/mcp_remote_datasource.dart';
import 'mcp_crypto_service.dart';
import 'mcp_entry_reader.dart';
import 'mcp_grant_service.dart';
import 'mcp_server_material.dart';

/// Changes the state and policy keys of a server after an access ended, so a
/// former Agent can read neither later states nor the policy. One commit
/// carries the new MemberSecret, the same policy and tokens under the new keys
/// and fresh packages for every remaining grant.
class McpStateKeyRotation {
  McpStateKeyRotation({
    required this._remote,
    required this._reader,
    required this._grants,
    required this._canonical,
    required this._floors,
    required this._revoked,
    this._crypto = const McpCryptoService(),
  });

  final McpRemoteDatasource _remote;
  final McpEntryReader _reader;
  final McpGrantService _grants;
  final CanonicalEntryDetailService _canonical;
  final EntryRevisionFloors _floors;
  final RevokedMcpGrants _revoked;
  final McpCryptoService _crypto;

  /// Rotates [server] once, leaving out every grant revoked on this device;
  /// they leave the stored list only after this commit.
  Future<void> rotate(McpServer server) async {
    if (server.behind) throw const McpException(McpErrorKind.behind);
    final entry = server.entry;
    final session = _reader.session();
    final excluded = await _revoked.revokedOn(entry.vaultId, entry.id);
    // The verified revision being replaced; the core seals every package
    // only for exactly the next keys of it.
    await _reader.withSecret(session, entry, (previousSecret) async {
      final previous = McpServerMaterial.open(
        previousSecret,
        scope: {
          'organizationId': session.organizationId,
          'vaultId': entry.vaultId,
          'entryId': entry.id,
        },
      );
      try {
        await _rotate(server, session, previous, previousSecret, excluded);
      } finally {
        previous.dispose();
      }
    });
  }

  Future<void> _rotate(
    McpServer server,
    McpSession session,
    McpServerMaterial previous,
    Uint8List previousSecret,
    Set<String> excluded,
  ) async {
    final shown = server.shown as McpShownDocuments;
    final entry = server.entry;
    final lease = previous.issuer == null
        ? null
        : await _lease(entry.vaultId, entry.id);
    if (lease != null && lease['stateKeyVersion'] != previous.stateKeyVersion) {
      throw const McpException(McpErrorKind.changed);
    }
    final prepared = await _canonical.prepareMcpUpdate(
      expected: entry,
      memberPrivateKey: session.memberPrivateKey,
      next: McpCryptoService.rotatedMemberSecret,
    );
    McpServerMaterial? next;
    try {
      next = McpServerMaterial.open(
        Uint8List.fromList(prepared.secret),
        scope: previous.scope,
      );
      // The head the new keys were added to must be the server shown here.
      if (next.stateKeyVersion != previous.stateKeyVersion + 1) {
        throw const McpException(McpErrorKind.changed);
      }
      final stateRevision = lease?['stateRevision'] as String?;
      final tokenState = lease?['tokenState'] as Map<String, dynamic>?;
      final rotatedState = stateRevision == null || tokenState == null
          ? null
          : _crypto.rotateTokenState(
              previous,
              next,
              stateRevision: stateRevision,
              tokenState: tokenState,
            );
      final packages = await _grants.sealRotatedPackages(
        session,
        server,
        previous: previous,
        previousSecret: previousSecret,
        nextSecret: prepared.secret,
        nextRevision: prepared.revision,
        excluded: excluded,
      );
      session.requireCurrent();
      await _remote.rotateStateKey(entry.vaultId, entry.id, {
        'update': {...prepared.body, 'mcpGrantPackages': packages},
        'newStateKeyVersion': next.stateKeyVersion,
        'expectedPolicyRevision': shown.policyRevision,
        'policy': _crypto.sealNextPolicy(
          next,
          shown.policyRevision,
          shown.policy,
        ),
        if (rotatedState != null) ...{
          'leaseToken': lease!['leaseToken'],
          'expectedStateRevision': stateRevision,
          'tokenState': rotatedState,
        },
      });
    } finally {
      next?.dispose();
      prepared.secret.fillRange(0, prepared.secret.length, 0);
    }
    await _floors.raise(entry.vaultId, {entry.id: prepared.revision});
    for (final grantId in excluded) {
      await _revoked.removeRevoked(entry.vaultId, entry.id, grantId);
    }
  }

  /// Null when no token state can be leased: a server that must reconnect has
  /// no tokens worth sealing again.
  Future<Map<String, dynamic>?> _lease(String vaultId, String entryId) async {
    try {
      return await _remote.takeLease(vaultId, entryId);
    } on DioException catch (error) {
      if (mcpErrorCode(error) == 'mcp-reconnect-required') return null;
      rethrow;
    }
  }
}

/// The domain code of a refused MCP request, or null.
String? mcpErrorCode(DioException error) => switch (error.response?.data) {
  {'code': final String code} => code,
  _ => null,
};
