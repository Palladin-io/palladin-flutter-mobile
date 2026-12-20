import 'package:dio/dio.dart';

import '../../../../core/utils/app_logger.dart';
import '../../../vault/data/services/member_sync_service.dart';
import '../../../vault/data/services/vault_plaintext_codec.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../../vault/domain/entities/member_index_entry.dart';
import '../../domain/entities/mcp_dependencies.dart';
import '../datasources/mcp_remote_datasource.dart';
import 'mcp_entry_reader.dart';

/// Finds the MCP servers that stop working, or whose Agents can no longer
/// sign in, when a Key or Credential goes away. It only warns; nothing blocks.
class McpDependencyService {
  const McpDependencyService({
    required this._remote,
    required this._reader,
    required this._index,
  });

  final McpRemoteDatasource _remote;
  final McpEntryReader _reader;
  final MemberIndexReader _index;

  /// Null for an Entry no server can depend on.
  Future<McpDependencies?> of(EntryEntity entry) => switch (entry.type) {
    EntryType.key => _keyUsers(entry),
    EntryType.credential => _signInUsers(entry),
    _ => Future.value(),
  };

  // The backend knows which servers name a Key in plaintext metadata.
  Future<McpDependencies> _keyUsers(EntryEntity key) async {
    try {
      final ids = await _remote.dependentServers(key.vaultId, key.id);
      final servers = {
        for (final row in _index.entries(key.vaultId)) row.entryId: row,
      };
      return McpDependencies(
        serverNames: [
          for (final id in ids)
            servers[id]?.memberLabel ??
                '${id.substring(0, 8)}…${id.substring(id.length - 6)}',
        ],
      );
    } on DioException {
      return const McpDependencies(serverNames: [], unchecked: true);
    }
  }

  // The sign-in Credential is named only inside each server's MemberSecret,
  // so every server of the Vault is opened from the local cache.
  Future<McpDependencies> _signInUsers(EntryEntity credential) async {
    final names = <String>[];
    var unchecked = false;
    for (final row in _index.entries(credential.vaultId)) {
      if (row.type != EntryType.mcp || row.state == MemberEntryState.deleted) {
        continue;
      }
      final server = _reader.find(credential.vaultId, row.entryId);
      if (server == null) {
        unchecked = true;
        continue;
      }
      try {
        final uses = await _reader.withSecret(
          _reader.session(),
          server,
          readOnly: true,
          (bytes) {
            final secret = VaultPlaintextCodec.parse(
              VaultPlaintextKind.memberSecret,
              bytes,
            );
            try {
              final content = secret['content'] as Map;
              return content['signInEntryId'] == credential.id;
            } finally {
              secret.clear();
            }
          },
        );
        if (uses) names.add(row.memberLabel);
      } catch (_) {
        AppLogger.w('Mcp', 'A server could not be checked for its sign-in');
        unchecked = true;
      }
    }
    return McpDependencies(serverNames: names, unchecked: unchecked);
  }
}
