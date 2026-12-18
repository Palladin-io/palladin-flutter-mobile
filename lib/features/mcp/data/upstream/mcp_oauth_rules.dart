import 'dart:convert';

import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:unorm_dart/unorm_dart.dart' as unicode;

import 'mcp_config_input.dart';
import 'mcp_upstream.dart';

/// [unavailable]: the server offers no sign-in this client may use. The
/// others name a rule the answers break.
enum McpOAuthCode {
  unavailable,
  resourceMismatch,
  issuerMismatch,
  pkceUnsupported,
  scopeExceeded,
  cancelled,
  accessDenied,
  invalidGrant,
  providerError,
}

class McpOAuthException implements Exception {
  const McpOAuthException(this.code);
  final McpOAuthCode code;

  @override
  String toString() => 'McpOAuthException(${code.name})';
}

const _resourcePath = '/.well-known/oauth-protected-resource';

List<String>? _strings(Object? value) =>
    value is List && value.every((item) => item is String)
    ? value.cast<String>()
    : null;

/// One parameter of the Bearer challenge, quoted or not.
String? mcpChallengeParameter(String? challenge, String name) {
  final bearer = RegExp(
    r'(?:^|,)\s*Bearer(?:\s+|$)(.*)$',
    caseSensitive: false,
    dotAll: true,
  ).firstMatch(challenge ?? '')?.group(1);
  if (bearer == null || bearer.isEmpty) return null;
  final match = RegExp(
    '(?:^|[\\s,])${RegExp.escape(name)}\\s*=\\s*(?:"((?:[^"\\\\]|\\\\.)*)"|([^\\s",]+))',
    caseSensitive: false,
  ).firstMatch(bearer);
  if (match == null) return null;
  return match
          .group(1)
          ?.replaceAllMapped(
            RegExp(r'\\(.)'),
            (escaped) => escaped.group(1)!,
          ) ??
      match.group(2);
}

/// Where to look for the resource document, in order.
List<Uri> mcpProtectedResourceMetadataUrls(Uri serverUrl, String? challenge) {
  final path = serverUrl.path == '/' ? '' : serverUrl.path;
  // The core's ASCII origin: Dart keeps an international host as typed.
  final origin = core.mcpServerOrigin(url: serverUrl.toString());
  final named = mcpPublicHttpsUrl(
    mcpChallengeParameter(challenge, 'resource_metadata'),
  );
  final urls = [
    ?named,
    Uri.parse('$origin$_resourcePath$path'),
    Uri.parse('$origin$_resourcePath'),
  ];
  final seen = <String>{};
  return [
    for (final url in urls)
      if (seen.add(url.toString())) url,
  ];
}

/// Lower-cases the scheme and host only, and drops the slash of an empty
/// path: both name the same document address.
String _comparableResource(String resource) {
  final match = RegExp(
    r'^([a-z][a-z0-9+.-]*://[^/?#]*)(.*)$',
    caseSensitive: false,
    dotAll: true,
  ).firstMatch(resource);
  if (match == null) return resource;
  final rest = match.group(2)!;
  return match.group(1)!.toLowerCase() + (rest == '/' ? '' : rest);
}

/// `server.url` with the host the core derived, so an address typed in
/// Unicode matches its ASCII form.
String mcpServerResource(String serverUrl) {
  final host = mcpPublicHost(serverUrl)!;
  final replaced = serverUrl.trim().replaceFirstMapped(
    RegExp(r'^([a-z][a-z0-9+.-]*://)([^/?#]*)', caseSensitive: false),
    (match) {
      final port = RegExp(r':\d*$').firstMatch(match.group(2)!)?.group(0) ?? '';
      return '${match.group(1)!.toLowerCase()}$host$port';
    },
  );
  return _comparableResource(replaced);
}

/// What the resource document says: the issuer to use, the exact resource
/// string (`auth.resource` and the `resource` parameter) and its scopes.
typedef McpResourceMetadata = ({
  String issuer,
  String resource,
  List<String>? scopes,
});

/// Null for a document about something else; only the root document of the
/// server may name the bare origin. Throws on a mismatching resource.
McpResourceMetadata? mcpReadResourceMetadata(
  String serverUrl,
  String metadataUrl,
  Object? metadata,
) {
  if (metadata is! Map || metadata['resource'] is! String) return null;
  final resource = metadata['resource'] as String;
  final origin = core.mcpServerOrigin(url: serverUrl);
  final allowed = [
    mcpServerResource(serverUrl),
    if (Uri.parse(metadataUrl).toString() == '$origin$_resourcePath') origin,
  ];
  // The rule every reader of a saved server applies.
  if (!allowed.contains(_comparableResource(resource)) ||
      !core.mcpResourceMatches(
        serverJson: jsonEncode({
          'url': serverUrl,
          'host': origin.substring('https://'.length),
        }),
        resource: resource,
      )) {
    throw const McpOAuthException(McpOAuthCode.resourceMismatch);
  }
  final issuer = _strings(metadata['authorization_servers'])?.firstOrNull;
  return mcpPublicHttpsUrl(issuer) == null
      ? null
      : (
          issuer: issuer!,
          resource: resource,
          scopes: _strings(metadata['scopes_supported']),
        );
}

List<String> mcpAuthorizationServerMetadataUrls(String issuer) {
  final uri = Uri.parse(issuer);
  final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
  return [
    '${uri.origin}/.well-known/oauth-authorization-server$path',
    '${uri.origin}/.well-known/openid-configuration$path',
    if (path.isNotEmpty) '${uri.origin}$path/.well-known/openid-configuration',
  ];
}

/// An authorization server whose metadata passed every rule.
class McpAuthorizationServer {
  const McpAuthorizationServer({
    required this.issuer,
    required this.issAdvertised,
    required this.authorizationEndpoint,
    required this.tokenEndpoint,
    required this.registrationEndpoint,
    required this.revocationEndpoint,
    required this.supportsMetadataDocument,
    required this.scopes,
  });

  final String issuer;

  /// Whether the answer must name its issuer, which stops a provider mix-up.
  final bool issAdvertised;
  final String authorizationEndpoint;
  final String tokenEndpoint;
  final String? registrationEndpoint;

  /// Only at the origin of the issuer.
  final String? revocationEndpoint;
  final bool supportsMetadataDocument;
  final List<String> scopes;
}

/// The issuer must be exactly the expected one, and PKCE with S256 offered.
void mcpAssertIssuerAndPkce(
  String expectedIssuer,
  Map<String, dynamic> metadata,
) {
  if (metadata['issuer'] != expectedIssuer) {
    throw const McpOAuthException(McpOAuthCode.issuerMismatch);
  }
  if (!(_strings(
        metadata['code_challenge_methods_supported'],
      )?.contains('S256') ??
      false)) {
    throw const McpOAuthException(McpOAuthCode.pkceUnsupported);
  }
}

McpAuthorizationServer mcpReadAuthorizationServer(
  String expectedIssuer,
  Map<String, dynamic> metadata,
) {
  mcpAssertIssuerAndPkce(expectedIssuer, metadata);
  final issuerOrigin = Uri.parse(expectedIssuer).origin;
  final authorization = mcpPublicHttpsUrl(metadata['authorization_endpoint']);
  final token = mcpPublicHttpsUrl(metadata['token_endpoint']);
  if (authorization == null || token == null) {
    throw const McpOAuthException(McpOAuthCode.unavailable);
  }
  final issAdvertised =
      metadata['authorization_response_iss_parameter_supported'] == true;
  // Without `iss` a hostile provider could send the member to an honest one
  // and collect the code itself.
  if (!issAdvertised &&
      (authorization.origin != issuerOrigin || token.origin != issuerOrigin)) {
    throw const McpOAuthException(McpOAuthCode.issuerMismatch);
  }
  final revocation = mcpPublicHttpsUrl(metadata['revocation_endpoint']);
  return McpAuthorizationServer(
    issuer: expectedIssuer,
    issAdvertised: issAdvertised,
    authorizationEndpoint: authorization.toString(),
    tokenEndpoint: token.toString(),
    registrationEndpoint: mcpPublicHttpsUrl(
      metadata['registration_endpoint'],
    )?.toString(),
    revocationEndpoint: revocation?.origin == issuerOrigin
        ? revocation.toString()
        : null,
    supportsMetadataDocument:
        metadata['client_id_metadata_document_supported'] == true,
    scopes: _strings(metadata['scopes_supported']) ?? const [],
  );
}

enum McpClientChoice { clientMetadataDocument, dynamicRegistration }

/// The public metadata document is the same for everyone, so a provider that
/// remembers consent for it must also name itself in its answer. Otherwise
/// each sign-in registers its own client.
McpClientChoice? mcpChooseClient(
  McpAuthorizationServer server,
  String? clientMetadataUrl,
) {
  if (clientMetadataUrl != null &&
      server.supportsMetadataDocument &&
      server.issAdvertised) {
    return McpClientChoice.clientMetadataDocument;
  }
  return server.registrationEndpoint == null
      ? null
      : McpClientChoice.dynamicRegistration;
}

void mcpAssertResponseIssuer(McpAuthorizationServer server, String? iss) {
  if (iss == null ? server.issAdvertised : iss != server.issuer) {
    throw const McpOAuthException(McpOAuthCode.issuerMismatch);
  }
}

List<String> _sortedUnique(Iterable<String> scopes) =>
    scopes.toSet().toList()..sort();

List<String> mcpRequestedScopes(
  String? challengeScope,
  List<String>? resourceScopes,
  List<String> serverScopes,
) {
  final wanted =
      challengeScope?.split(RegExp(r'\s+')).where((s) => s.isNotEmpty) ??
      resourceScopes ??
      const <String>[];
  return _sortedUnique([
    ...wanted,
    for (final scope in const ['offline_access', 'openid'])
      if (serverScopes.contains(scope)) scope,
  ]);
}

bool mcpScopesWithin(List<String> granted, List<String> stored) =>
    granted.every(stored.contains);

Map<String, dynamic>? _claims(Object? token) {
  if (token is! String) return null;
  final parts = token.split('.');
  if (parts.length != 3) return null;
  try {
    return mcpParseObject(
      utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
    );
  } on FormatException {
    return null;
  }
}

String? _boundedText(Object? value) {
  if (value is! String) return null;
  final text = unicode.nfc(value);
  return text.isNotEmpty && text.length <= 256 ? text : null;
}

/// Who signed in. The tokens must come directly from the token endpoint.
({String? subject, String? label}) mcpAccountOf(
  Object? idToken,
  String accessToken,
  List<String> scopes,
) {
  final identity = scopes.contains('openid') ? _claims(idToken) : null;
  return (
    subject:
        _boundedText(identity?['sub']) ??
        _boundedText(_claims(accessToken)?['sub']),
    label:
        _boundedText(identity?['email']) ??
        _boundedText(identity?['preferred_username']) ??
        _boundedText(identity?['name']),
  );
}
