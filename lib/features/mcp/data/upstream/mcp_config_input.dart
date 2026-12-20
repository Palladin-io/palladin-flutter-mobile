import 'dart:convert';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

/// One header of a pasted configuration; its value can be a secret.
typedef McpHeader = ({String name, String value});

/// A key header recognised in a pasted configuration. A null [secret] is a
/// placeholder the member has to replace.
typedef McpPastedKey = ({String headerName, String prefix, String? secret});

/// One remote server of a pasted address or configuration.
class McpSourceServer {
  const McpSourceServer({
    required this.name,
    required this.url,
    required this.host,
    required this.auth,
    required this.extraHeaders,
    required this.keyHeaderCandidates,
    required this.droppedHeaders,
  });

  final String? name;
  final String url;

  /// The lower-case ASCII host the core derives.
  final String host;

  /// Null means that the client detects the authentication.
  final McpPastedKey? auth;
  final List<McpHeader> extraHeaders;

  /// Several usual key headers: the member chooses, nothing is saved before.
  final List<String> keyHeaderCandidates;
  final List<({String name, McpDroppedHeader reason})> droppedHeaders;
}

enum McpDroppedHeader { placeholder, forbidden }

enum McpSourceRejection {
  stdio,
  placeholder,
  invalidUrl,
  localUrl,
  notAConfiguration,
}

class McpSource {
  const McpSource({required this.servers, required this.rejected});

  final List<McpSourceServer> servers;
  final List<({String? name, McpSourceRejection reason})> rejected;
}

const _keyHeaders = {
  'x-api-key',
  'api-key',
  'x-auth-token',
  'x-access-token',
  'private-token',
  'x-goog-api-key',
};
// Set by the transport, never by a configuration.
final _forbiddenHeader = RegExp(
  r'^(host|accept|cookie|connection|transfer-encoding|origin|content-.*|mcp-.*)$',
  caseSensitive: false,
);
final _headerName = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]{1,128}$");
final _placeholder = RegExp(r'\$\{[^}]*\}');
const maxMcpExtraHeaders = 16;

bool isMcpHeaderName(String name) =>
    _headerName.hasMatch(name) && !_forbiddenHeader.hasMatch(name);

/// The host of a public `https:` server address as the core reads it, or
/// null. The core decides, as it does for every stored `server.url`.
String? mcpPublicHost(String text) {
  if (!text.startsWith('https://') || text.contains(r'\')) return null;
  try {
    final origin = core.mcpServerOrigin(url: text);
    final authority = origin.substring('https://'.length);
    final port = RegExp(r':\d+$').firstMatch(authority);
    return port == null ? authority : authority.substring(0, port.start);
  } on core.PalladinCryptoException {
    return null;
  }
}

/// Reads a typed address or a pasted `mcpServers` / `servers` configuration.
/// Local only: nothing of it is sent or logged here.
McpSource readMcpSource(String text) {
  final value = text.trim();
  if (!value.startsWith('{')) {
    return _collect([
      (null, <String, Object?>{'url': value}),
    ]);
  }
  Object? servers;
  try {
    final configuration = jsonDecode(value);
    if (configuration is Map) {
      servers = configuration['mcpServers'] ?? configuration['servers'];
    }
  } on FormatException {
    // Reported below.
  }
  if (servers is! Map) {
    return const McpSource(
      servers: [],
      rejected: [(name: null, reason: McpSourceRejection.notAConfiguration)],
    );
  }
  return _collect([
    for (final MapEntry(:key, :value) in servers.entries)
      (key as String, value is Map ? value.cast<String, Object?>() : null),
  ]);
}

McpSource _collect(List<(String?, Map<String, Object?>?)> entries) {
  final servers = <McpSourceServer>[];
  final rejected = <({String? name, McpSourceRejection reason})>[];
  for (final (name, entry) in entries) {
    switch (_readServer(name, entry ?? const {})) {
      case final McpSourceServer server:
        servers.add(server);
      case final McpSourceRejection reason:
        rejected.add((name: name, reason: reason));
    }
  }
  return McpSource(servers: servers, rejected: rejected);
}

Object _readServer(String? name, Map<String, Object?> entry) {
  final url = entry['url'] ?? entry['serverUrl'];
  if (url is! String) {
    return entry['command'] is String || entry['type'] == 'stdio'
        ? McpSourceRejection.stdio
        : McpSourceRejection.invalidUrl;
  }
  if (_placeholder.hasMatch(url)) return McpSourceRejection.placeholder;
  final host = mcpPublicHost(url);
  if (host == null) {
    return _isLocalAddress(url)
        ? McpSourceRejection.localUrl
        : McpSourceRejection.invalidUrl;
  }
  final rawHeaders = entry['headers'];
  final headers = <McpHeader>[];
  final dropped = <({String name, McpDroppedHeader reason})>[];
  final key = _keyHeader(rawHeaders);
  if (rawHeaders is Map) {
    for (final MapEntry(key: name, :value) in rawHeaders.entries) {
      if (name is! String || name == key?.name || value is! String) continue;
      if (!isMcpHeaderName(name)) {
        dropped.add((name: name, reason: McpDroppedHeader.forbidden));
      } else if (_placeholder.hasMatch(value)) {
        dropped.add((name: name, reason: McpDroppedHeader.placeholder));
      } else {
        headers.add((name: name, value: value.trim()));
      }
    }
  }
  return McpSourceServer(
    name: name,
    url: url,
    host: host,
    auth: key == null ? null : mcpKeyAuth(key),
    extraHeaders: headers.take(maxMcpExtraHeaders).toList(),
    keyHeaderCandidates: key != null
        ? const []
        : [
            for (final header in headers)
              if (_keyHeaders.contains(header.name.toLowerCase())) header.name,
          ],
    droppedHeaders: dropped,
  );
}

/// `Authorization` first; otherwise the only header with a usual key name.
McpHeader? _keyHeader(Object? value) {
  if (value is! Map) return null;
  final headers = [
    for (final MapEntry(:key, value: header) in value.entries)
      if (key is String && header is String) (name: key, value: header.trim()),
  ];
  for (final header in headers) {
    if (header.name.toLowerCase() == 'authorization') return header;
  }
  final known = [
    for (final header in headers)
      if (_keyHeaders.contains(header.name.toLowerCase())) header,
  ];
  return known.length == 1 ? known.single : null;
}

/// `Bearer abc` is sent as a prefix plus the value of the Key Entry.
McpPastedKey mcpKeyAuth(McpHeader header) {
  final scheme = header.name.toLowerCase() == 'authorization'
      ? RegExp(
          r'^(Bearer|Basic) +',
          caseSensitive: false,
        ).firstMatch(header.value)
      : null;
  final secret = scheme == null
      ? header.value
      : header.value.substring(scheme.end);
  return (
    headerName: header.name,
    prefix: scheme == null ? '' : '${scheme.group(1)} ',
    secret: secret.isEmpty || _placeholder.hasMatch(secret) ? null : secret,
  );
}

/// An address that can only be reached from one machine or network.
bool _isLocalAddress(String text) {
  final uri = Uri.tryParse(text);
  if (uri == null || uri.scheme != 'https') return false;
  final authority = text
      .substring('https://'.length)
      .split(RegExp('[/?#]'))
      .first;
  final host = uri.host.replaceFirst(RegExp(r'\.$'), '').toLowerCase();
  return RegExp(r'^(\d+\.){3}\d+$').hasMatch(host) ||
      authority.startsWith('[') ||
      RegExp(r'(^|\.)(localhost|local|internal)$').hasMatch(host);
}
