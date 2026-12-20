import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../vault/data/services/vault_plaintext_codec.dart';

/// An opened MCP MemberSecret without its key values: they exist only as core
/// handles until [dispose].
final class McpServerMaterial {
  McpServerMaterial._({
    required this.scope,
    required this.stateKeyVersion,
    required this.serverUrl,
    required this.issuer,
    required this.keyEntryId,
    required this.signInEntryId,
    required this.extraHeaderNames,
    required this.description,
    required this.stateKey,
    required this.catalogKey,
    required this.policyKey,
  });

  /// [scope] comes from the authenticated session and the local index.
  factory McpServerMaterial.open(
    Uint8List memberSecret, {
    required Map<String, String> scope,
  }) {
    final secret = VaultPlaintextCodec.parse(
      VaultPlaintextKind.memberSecret,
      memberSecret,
    );
    final handles = <core.SecretKeyHandle>[];
    try {
      if (secret['entryType'] != 'mcp') {
        throw const FormatException('Entry is not an MCP server');
      }
      final content = secret['content'] as Map<String, dynamic>;
      core.SecretKeyHandle take(String field, String kind) {
        final value = (content.remove(field) as Map)['value'] as String;
        final handle = core.mcpKeyFromValue(kind: kind, value: value);
        handles.add(handle);
        return handle;
      }

      final auth = content['auth'] as Map;
      final serverUrl = (content['server'] as Map)['url'] as String;
      // A token for another resource must never be used for this server.
      if (auth['resource'] case final String resource
          when !core.mcpResourceMatches(
            serverJson: jsonEncode({
              'url': serverUrl,
              'host': core
                  .mcpServerOrigin(url: serverUrl)
                  .replaceFirst('https://', ''),
            }),
            resource: resource,
          )) {
        throw const FormatException('mcp-resource-mismatch');
      }
      return McpServerMaterial._(
        scope: scope,
        stateKeyVersion: (content['stateKey'] as Map)['version'] as int,
        serverUrl: serverUrl,
        issuer: auth['issuer'] as String?,
        keyEntryId: auth['keyEntryId'] as String?,
        signInEntryId: content['signInEntryId'] as String?,
        extraHeaderNames: [
          for (final header in content['extraHeaders'] as List? ?? const [])
            (header as Map)['name'] as String,
        ],
        description: secret['description'] as String?,
        stateKey: take('stateKey', 'mcp-state-key'),
        catalogKey: take('catalogKey', 'mcp-catalog-key'),
        policyKey: take('policyKey', 'mcp-policy-key'),
      );
    } catch (_) {
      for (final handle in handles) {
        handle.dispose();
      }
      rethrow;
    } finally {
      secret.clear();
    }
  }

  /// `organizationId`, `vaultId` and `entryId`.
  final Map<String, String> scope;

  /// Version of the state and the policy key, the only source of the expected
  /// `keyVersion` of their envelopes.
  final int stateKeyVersion;
  final String serverUrl;

  /// Null for a server with an API key.
  final String? issuer;

  /// Null for OAuth.
  final String? keyEntryId;
  final String? signInEntryId;

  /// Names only; header values may be secrets and stay in the MemberSecret.
  final List<String> extraHeaderNames;
  final String? description;
  final core.SecretKeyHandle stateKey;
  final core.SecretKeyHandle catalogKey;
  final core.SecretKeyHandle policyKey;

  void dispose() {
    stateKey.dispose();
    catalogKey.dispose();
    policyKey.dispose();
  }
}
