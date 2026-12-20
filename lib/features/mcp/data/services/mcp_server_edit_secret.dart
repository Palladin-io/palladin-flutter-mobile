import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:unorm_dart/unorm_dart.dart' as unicode;

import '../../../vault/domain/entities/vault_plaintext.dart';
import '../../domain/entities/mcp_server.dart';
import '../../domain/exceptions/mcp_exceptions.dart';

/// The connection of an opened MCP MemberSecret, as its edit form shows it.
McpServerConnection mcpServerConnection(Map<String, dynamic> secret) {
  final content = secret['content'] as Map<String, dynamic>;
  final auth = content['auth'] as Map<String, dynamic>;
  return McpServerConnection(
    url: (content['server'] as Map)['url'] as String,
    authKind: auth['kind'] == 'header' ? McpAuthKind.apiKey : McpAuthKind.oauth,
    headerName: auth['headerName'] as String?,
    keyEntryId: auth['keyEntryId'] as String?,
    extraHeaderNames: [
      for (final header in content['extraHeaders'] as List)
        (header as Map)['name'] as String,
    ],
  );
}

/// [current] after [edit], with the same state, catalog and policy keys.
/// Extra headers never move to another origin without the member's choice.
/// [oauth] is the `auth` of the new sign-in at [McpServerEdit.oauthUrl].
Map<String, dynamic> editedMcpServerSecret(
  Map<String, dynamic> current,
  McpServerEdit edit, {
  Map<String, Object?>? oauth,
}) {
  final name = unicode.nfc(edit.name.trim());
  if (name.isEmpty) throw const FormatException('Empty name');
  final description = unicode.nfc(edit.description.trim());
  final content = Map<String, dynamic>.of(
    current['content'] as Map<String, dynamic>,
  );
  final url = edit.keyConnection?.url ?? edit.oauthUrl;
  if (edit.oauthUrl != null && oauth == null) {
    throw const McpException(McpErrorKind.signInNotCompleted);
  }
  if (url != null) {
    final server = content['server'] as Map<String, dynamic>;
    final origin = core.mcpServerOrigin(url: url);
    final movesOrigin =
        origin != core.mcpServerOrigin(url: server['url'] as String);
    if (movesOrigin && (content['extraHeaders'] as List).isNotEmpty) {
      switch (edit.extraHeaders) {
        case null:
          throw const McpException(McpErrorKind.extraHeadersUndecided);
        case McpExtraHeadersChoice.remove:
          content['extraHeaders'] = const <Object?>[];
        case McpExtraHeadersChoice.keep:
          break;
      }
    }
    content['server'] = {
      'url': url,
      'host': origin.replaceFirst('https://', ''),
    };
    content['auth'] = switch (edit.keyConnection) {
      final connection? => _keyAuth(
        content['auth'] as Map<String, dynamic>,
        connection,
      ),
      null => oauth,
    };
  }
  return {
    ...current,
    'memberLabel': name,
    if (current['discoverable'] == true) 'agentLabel': name,
    'description': description.isEmpty ? null : description,
    if (edit.icon case final icon?) ...{
      'icon': VaultPlaintextIcon.fromReference(icon.reference)?.toJson(),
      'color': null,
    },
    'content': content,
  };
}

Map<String, Object?> _keyAuth(
  Map<String, dynamic> auth,
  McpKeyConnection connection,
) {
  // A scheme such as `Bearer ` belongs to the header it was entered for.
  final sameHeader =
      auth['kind'] == 'header' &&
      (auth['headerName'] as String).toLowerCase() ==
          connection.headerName.toLowerCase();
  return {
    'kind': 'header',
    'headerName': connection.headerName,
    'prefix': sameHeader ? auth['prefix'] : '',
    'keyEntryId': connection.keyEntryId,
  };
}

/// Whether [after] needs the stored connection to be reset: the tokens or the
/// key would otherwise reach another server.
bool mcpConnectionChanged(
  McpServerConnection before,
  McpServerConnection after,
) =>
    before.url != after.url ||
    before.authKind != after.authKind ||
    before.headerName != after.headerName ||
    before.keyEntryId != after.keyEntryId;
