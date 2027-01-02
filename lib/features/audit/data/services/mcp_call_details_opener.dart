import 'dart:convert';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/member_key_authority.dart';
import '../../../../core/crypto/vault_session_store.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../grants/data/datasources/grants_remote_datasource.dart';
import '../../../grants/data/models/grant_model.dart';
import '../../../vault/data/datasources/vault_remote_datasource.dart';
import '../../../vault/data/services/vault_rotation_crypto_service.dart';
import '../../domain/entities/audit_log_entry.dart';
import '../../domain/entities/mcp_call_details.dart';

/// Opens the Agent-sealed tool and arguments of audited MCP calls.
///
/// Every bound field comes from the audit row, the member's own key and the
/// separately fetched grant, never from the envelope. Plaintext stays in the
/// returned memory-only projection.
final class McpCallDetailsOpener {
  McpCallDetailsOpener({
    required this._vaults,
    required this._grants,
    required this._keys,
    required this._session,
  });

  final VaultRemoteDatasource _vaults;
  final GrantsRemoteDatasource _grants;
  final VaultRotationCryptoService _keys;
  final VaultSessionStore _session;

  static const _callEvents = {
    AuditEventType.mcpToolCalled,
    AuditEventType.mcpToolFailed,
    AuditEventType.mcpToolDenied,
  };

  /// Details of every MCP call row with an envelope, keyed by audit id. A row
  /// outside [scopedVaultId] or one that fails any check is unavailable.
  Future<Map<String, McpCallDetails>> open(
    List<AuditLogEntry> page, {
    String? scopedVaultId,
  }) async {
    final rows = [
      for (final entry in page)
        if (_callEvents.contains(entry.eventType) &&
            entry.encryptedMcpDetails != null)
          entry,
    ];
    if (rows.isEmpty) return const {};
    final generation = _session.memberKeySessionGeneration;
    final output = <String, McpCallDetails>{
      for (final row in rows) row.id: const UnavailableMcpCallDetails(),
    };
    final vaults = <String, Future<_VaultContext>>{};
    final grants = <(String, String), Future<GrantModel>>{};
    try {
      final memberPrivateKey = _session.memberPrivateKey();
      final member = MemberKeyAuthority.of(memberPrivateKey);
      for (final row in rows) {
        final vaultId = row.vaultId;
        final grantId = row.metadata['grantId'];
        if (vaultId == null ||
            grantId == null ||
            (scopedVaultId != null && vaultId != scopedVaultId)) {
          continue;
        }
        try {
          final context = await (vaults[vaultId] ??= _openVault(
            vaultId,
            memberPrivateKey,
            member,
          ));
          final grant = await (grants[(vaultId, grantId)] ??= _grants.getGrant(
            vaultId,
            grantId,
          ));
          output[row.id] = _openRow(row, grant, context, member);
        } catch (error) {
          // Envelopes, ids and crypto messages may carry attacker-controlled
          // data; only the error type is logged.
          AppLogger.w(
            'Audit',
            'MCP call details unavailable (${error.runtimeType})',
          );
        }
      }
    } catch (error) {
      AppLogger.w(
        'Audit',
        'MCP call details unavailable (${error.runtimeType})',
      );
    } finally {
      for (final context in vaults.values) {
        try {
          (await context).vaultKey.dispose();
        } catch (_) {}
      }
    }
    if (_session.memberKeySessionGeneration != generation) return const {};
    return output;
  }

  Future<_VaultContext> _openVault(
    String vaultId,
    core.SecretKeyHandle memberPrivateKey,
    MemberKeyAuthority member,
  ) async {
    final vault = await _vaults.getEncryptedVault(vaultId);
    final memberVaultKey = vault['memberVaultKey'];
    final privateKeys = vault['vaultPrivateKeys'];
    final suite = vault['vaultAgentMessageKeySuiteId'];
    if (memberVaultKey is! Map || privateKeys is! List || suite is! String) {
      throw const FormatException('Malformed encrypted Vault');
    }
    final vaultKey = await _keys.openMemberVaultKey(
      Map<String, dynamic>.from(memberVaultKey),
      memberPrivateKey,
      memberKeyVersion: member.keyVersion,
      expectedOrganizationId: member.organizationId,
      expectedVaultId: vaultId,
    );
    return _VaultContext(
      vaultKey: vaultKey,
      privateKeysJson: jsonEncode(privateKeys),
      messageKeySuiteId: suite,
    );
  }

  OpenedMcpCallDetails _openRow(
    AuditLogEntry row,
    GrantModel grant,
    _VaultContext context,
    MemberKeyAuthority member,
  ) {
    final signingKey = grant.agentSigningKey;
    // The signing key is trusted only as the key of the row's own Agent.
    if (signingKey == null ||
        row.agentId == null ||
        grant.id != row.metadata['grantId'] ||
        grant.vaultId != row.vaultId ||
        grant.agentId != row.agentId) {
      throw const FormatException('MCP call grant mismatch');
    }
    final opened = jsonDecode(
      core.mcpOpenCallDetails(
        envelopeJson: jsonEncode(row.encryptedMcpDetails),
        privateKeysJson: context.privateKeysJson,
        vaultKey: context.vaultKey,
        agentSigningKeyJson: jsonEncode(signingKey.toJson()),
        expectedJson: jsonEncode({
          'organizationId': member.organizationId,
          'vaultId': row.vaultId,
          'entryId': row.entryId,
          'grantId': grant.id,
          'agentId': row.agentId,
          'eventId': row.metadata['eventId'],
          'toolRef': row.metadata['toolRef'],
          'vaultAgentMessageKeySuiteId': context.messageKeySuiteId,
        }),
      ),
    );
    if (opened
        case {
          'tool': final String tool,
          'arguments': final Object? arguments,
          'truncated': final bool truncated,
        }
        when tool.isNotEmpty) {
      return OpenedMcpCallDetails(
        tool: tool,
        arguments: arguments is String
            ? arguments
            : const JsonEncoder.withIndent('  ').convert(arguments),
        truncated: truncated,
      );
    }
    throw const FormatException('Malformed MCP call details');
  }
}

final class _VaultContext {
  const _VaultContext({
    required this.vaultKey,
    required this.privateKeysJson,
    required this.messageKeySuiteId,
  });

  final core.SecretKeyHandle vaultKey;
  final String privateKeysJson;
  final String messageKeySuiteId;
}
