import 'dart:convert';

import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:unorm_dart/unorm_dart.dart' as unicode;

import '../../../vault/domain/entities/vault_plaintext.dart';

/// A new MCP MemberSecret with fresh state, catalog and policy keys for a
/// server whose [content] the core verified. A server with an API key names
/// its Key Entry [keyEntryId]. The keys exist in the returned map only until
/// the caller seals and clears it.
Map<String, Object?> newMcpServerSecret({
  required String label,
  required String? description,
  required Map<String, dynamic> content,
  required String? iconReference,
  required String? keyEntryId,
}) {
  final server = content['server'] as Map<String, dynamic>;
  final auth = Map<String, Object?>.from(content['auth'] as Map);
  // A token issued for another service would reach this server.
  if (auth['resource'] case final String resource
      when !core.mcpResourceMatches(
        serverJson: jsonEncode(server),
        resource: resource,
      )) {
    throw const FormatException('mcp-resource-mismatch');
  }
  if (auth['kind'] == 'header') {
    if (keyEntryId == null) throw const FormatException('No Key Entry');
    auth['keyEntryId'] = keyEntryId;
  }
  final name = unicode.nfc(label.trim());
  return {
    'schema': MemberSecret.schema,
    'entryType': 'mcp',
    'memberLabel': name,
    'agentLabel': name,
    'discoverable': true,
    'description': description == null ? null : unicode.nfc(description),
    'icon': VaultPlaintextIcon.fromReference(iconReference)?.toJson(),
    'color': null,
    'agentFieldAccess': const {
      'memberLabel': 'never',
      'agentLabel': 'discovery',
      'description': 'never',
      'icon': 'never',
      'color': 'never',
      'entryType': 'discovery',
      'notes': 'never',
      'mcp.host': 'discovery',
      'mcp.authKind': 'discovery',
      'mcp.catalogKey': 'discovery',
      'mcp.connection': 'onGrantRuntime',
    },
    'content': {
      'server': server,
      'auth': auth,
      'extraHeaders': content['extraHeaders'],
      ...jsonDecode(core.mcpGenerateKeys()) as Map<String, dynamic>,
      'signInEntryId': null,
      'notes': null,
      'customFields': const <Object?>[],
    },
  };
}

/// The Key Entry of an MCP server's API key. Agents reach the key only
/// through the server, so it is not discoverable.
MemberSecret newMcpKeySecret(String label, String value) {
  final content = KeySecretContent(
    value: value,
    notes: null,
    customFields: const [],
  );
  return MemberSecret(
    entryType: VaultEntryType.key,
    memberLabel: unicode.nfc(label.trim()),
    agentLabel: null,
    description: null,
    icon: null,
    color: null,
    discoverable: false,
    content: content,
    agentFieldAccess: {
      for (final field in [
        'memberLabel',
        'agentLabel',
        'description',
        'icon',
        'color',
        'entryType',
        ...content.fieldValues().keys,
      ])
        field: AgentFieldAccess.never,
    },
  );
}
