import 'mcp_server.dart';

/// Why adding a server stopped. Holds no address, header or server text.
enum McpAddErrorKind {
  invalidInput,
  localAddress,
  noRemoteServer,
  notAConfiguration,
  placeholder,

  /// The server answers without any sign-in; v1 does not save it.
  authNotRequired,
  unreachable,
  timeout,

  /// The server refused the key or the sign-in.
  rejected,
  tooLarge,
  invalidResponse,

  /// The OAuth answers broke a rule; the member may use an API key.
  oauthRefused,

  /// The member closed the sign-in, refused it, or the provider failed.
  signInNotCompleted,
  locked,
  forbidden,
  unknown,
}

class McpAddException implements Exception {
  const McpAddException(this.kind);
  final McpAddErrorKind kind;

  @override
  String toString() => 'McpAddException(${kind.name})';
}

/// A recognised server before anything was sent: what the member sees.
class McpAddSource {
  const McpAddSource({
    required this.host,
    required this.name,
    required this.extraHeaderNames,
    required this.keyHeaderName,
    required this.hasPastedKey,
    required this.keyHeaderCandidates,
  });

  final String host;
  final String name;
  final List<String> extraHeaderNames;

  /// The header a pasted configuration named for the key, if any.
  final String? keyHeaderName;
  final bool hasPastedKey;

  /// Several usual key headers: the member chooses one before saving.
  final List<String> keyHeaderCandidates;
}

/// How the server signs in, as its answer without credentials shows.
class McpAddDetection {
  const McpAddDetection({required this.authKind, this.signInHost});

  final McpAuthKind authKind;

  /// The authorization server's host, shown before any sign-in.
  final String? signInHost;
}

/// The tools a connection listed, before the server is saved.
class McpAddTools {
  const McpAddTools({
    required this.tools,
    required this.skippedToolCount,
    this.account,
    this.automaticRefresh,
  });

  final List<McpTool> tools;
  final int skippedToolCount;

  /// The signed-in account as the provider names it; nothing confirms it.
  final String? account;

  /// Null for an API key.
  final bool? automaticRefresh;
}
