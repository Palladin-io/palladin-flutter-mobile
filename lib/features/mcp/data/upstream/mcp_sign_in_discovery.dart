import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'mcp_oauth_rules.dart';
import 'mcp_upstream.dart';

const _metadataTimeout = Duration(seconds: 20);
const _maxMetadataBytes = 262144;

/// How a server may be signed in to: the issuer, the exact resource, the
/// checked authorization server and the client this app would use.
class McpSignInOffer {
  const McpSignInOffer({
    required this.resource,
    required this.server,
    required this.client,
    required this.scopes,
  });

  final McpResourceMetadata resource;
  final McpAuthorizationServer server;

  /// Null: the server has no client option this app may use, so the member
  /// is offered an API key instead.
  final McpClientChoice? client;

  /// What the sign-in asks for.
  final List<String> scopes;
}

/// Finds the authorization server of an MCP server from its answer without
/// credentials, by the shared rules. Metadata requests carry no credential.
class McpSignInDiscovery {
  McpSignInDiscovery(this._upstream);

  final McpUpstream _upstream;

  Future<McpSignInOffer> offer(
    String serverUrl,
    String? challenge, {
    required String? clientMetadataUrl,
  }) async {
    final resource = await findResource(serverUrl, challenge);
    final server = await findAuthorizationServer(resource.issuer);
    return McpSignInOffer(
      resource: resource,
      server: server,
      client: mcpChooseClient(server, _document(clientMetadataUrl)),
      scopes: mcpRequestedScopes(
        mcpChallengeParameter(challenge, 'scope'),
        resource.scopes,
        server.scopes,
      ),
    );
  }

  Future<McpResourceMetadata> findResource(
    String serverUrl,
    String? challenge,
  ) async {
    final url = mcpPublicHttpsUrl(serverUrl);
    if (url == null) {
      throw const McpUpstreamException(McpUpstreamCode.invalidUrl);
    }
    var mismatch = false;
    var onlyMissing =
        mcpChallengeParameter(challenge, 'resource_metadata') == null;
    for (final candidate in mcpProtectedResourceMetadataUrls(url, challenge)) {
      // One failing address must not hide the others, but only a plain 404
      // proves that there is no document.
      ({int status, bool redirected, Map<String, dynamic>? document}) answer;
      try {
        answer = await _readMetadata(candidate);
      } on McpUpstreamException {
        answer = (status: 0, redirected: false, document: null);
      }
      if (answer.document case final document?) {
        try {
          final read = mcpReadResourceMetadata(
            serverUrl,
            candidate.toString(),
            document,
          );
          if (read != null) return read;
        } on McpOAuthException {
          mismatch = true;
        }
      }
      if (answer.status != 404 || answer.redirected) onlyMissing = false;
    }
    if (mismatch) {
      throw const McpOAuthException(McpOAuthCode.resourceMismatch);
    }
    if (!onlyMissing) throw const McpOAuthException(McpOAuthCode.unavailable);
    // Without the document only the server's own origin may be the
    // authorization server, and it must say so itself.
    final issuer = core.mcpServerOrigin(url: serverUrl);
    final own = await _readMetadata(
      Uri.parse(mcpAuthorizationServerMetadataUrls(issuer).first),
    );
    final document = own.document;
    if (document == null) {
      throw const McpOAuthException(McpOAuthCode.unavailable);
    }
    if (document['issuer'] != issuer) {
      throw const McpOAuthException(McpOAuthCode.issuerMismatch);
    }
    return (
      issuer: issuer,
      resource: mcpServerResource(serverUrl),
      scopes: null,
    );
  }

  Future<McpAuthorizationServer> findAuthorizationServer(String issuer) async {
    if (mcpPublicHttpsUrl(issuer) == null) {
      throw const McpOAuthException(McpOAuthCode.unavailable);
    }
    Object failure = const McpOAuthException(McpOAuthCode.unavailable);
    for (final url in mcpAuthorizationServerMetadataUrls(issuer)) {
      try {
        final answer = await _readMetadata(Uri.parse(url));
        if (answer.document case final document?) {
          return mcpReadAuthorizationServer(issuer, document);
        }
      } on McpUpstreamException catch (error) {
        failure = error;
      }
    }
    throw failure;
  }

  Future<({int status, bool redirected, Map<String, dynamic>? document})>
  _readMetadata(Uri url) async {
    final response = await _upstream.send(
      url,
      headers: const {'Accept': 'application/json'},
      followRedirects: true,
      timeout: _metadataTimeout,
    );
    if (response.status != 200) {
      response.close();
      return (
        status: response.status,
        redirected: response.redirected,
        document: null,
      );
    }
    return (
      status: 200,
      redirected: response.redirected,
      document: mcpParseObject(
        await response.text(McpByteAllowance(_maxMetadataBytes)),
      ),
    );
  }

  /// The configured client document must be `https:` with a path.
  static String? _document(String? url) {
    final parsed = mcpPublicHttpsUrl(url);
    return parsed == null || parsed.path.isEmpty || parsed.path == '/'
        ? null
        : parsed.toString();
  }
}
