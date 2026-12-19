import '../upstream/mcp_oauth_client.dart';
import 'dart:convert';

import 'package:dio/dio.dart';

/// Ends an OAuth session at the issuer that created it (RFC 7009). Used only
/// after a saved change has removed the session from Palladin, with the tokens
/// of the previous state: they never reach a new server or a new issuer.
/// Ends the tokens of a sign-in nobody in Palladin keeps, at the issuer that
/// issued them; their only copy in memory is cleared first.
Future<void> discardMcpSignIn(
  McpSessionRevoker revoker,
  McpSignedIn signedIn,
) async {
  final tokens = Map<String, dynamic>.of(signedIn.tokenState);
  signedIn.tokenState.clear();
  if (tokens.isEmpty) return;
  try {
    await revoker.revoke(issuer: signedIn.issuer, tokens: tokens);
  } finally {
    tokens.clear();
  }
}

class McpSessionRevoker {
  McpSessionRevoker({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: _timeout,
              sendTimeout: _timeout,
              receiveTimeout: _timeout,
              followRedirects: false,
              validateStatus: (_) => true,
            ),
          );

  static const _timeout = Duration(seconds: 10);

  // A separate client: Palladin credentials must never reach an issuer.
  final Dio _dio;

  /// One attempt; false when the issuer has no usable revocation endpoint or
  /// does not answer 200. A 200 also answers an unknown token, so even true
  /// does not prove that the session ended.
  Future<bool> revoke({
    required String issuer,
    required Map<String, dynamic> tokens,
    Map<String, dynamic>? client,
  }) async {
    final refreshToken = tokens['refreshToken'] as String?;
    final token = refreshToken ?? tokens['accessToken'] as String?;
    final clientId = tokens['clientId'] as String?;
    if (token == null || clientId == null) return false;
    try {
      final endpoint = await _revocationEndpoint(issuer);
      if (endpoint == null) return false;
      final secret = tokens['clientSecret'] as String?;
      final basic =
          secret != null &&
          client?['tokenEndpointAuthMethod'] == 'client_secret_basic';
      final response = await _dio.postUri<void>(
        endpoint,
        data: {
          'token': token,
          'token_type_hint': refreshToken == null
              ? 'access_token'
              : 'refresh_token',
          if (!basic) 'client_id': clientId,
          if (secret != null && !basic) 'client_secret': secret,
        },
        options: Options(
          followRedirects: false,
          validateStatus: (_) => true,
          contentType: Headers.formUrlEncodedContentType,
          headers: {
            if (basic)
              'Authorization':
                  'Basic ${base64Encode(utf8.encode('${Uri.encodeQueryComponent(clientId)}:${Uri.encodeQueryComponent(secret)}'))}',
          },
        ),
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// From the issuer's own metadata (RFC 8414, then OpenID Connect); an
  /// endpoint on another origin counts as none.
  Future<Uri?> _revocationEndpoint(String issuer) async {
    final base = Uri.parse(issuer);
    if (base.scheme != 'https') return null;
    final path = base.path == '/' ? '' : base.path;
    for (final candidate in [
      base.replace(path: '/.well-known/oauth-authorization-server$path'),
      base.replace(path: '/.well-known/openid-configuration$path'),
      base.replace(path: '$path/.well-known/openid-configuration'),
    ]) {
      final response = await _dio.getUri<Object?>(
        candidate,
        options: Options(
          followRedirects: false,
          validateStatus: (_) => true,
          responseType: ResponseType.json,
        ),
      );
      final metadata = response.data;
      if (response.statusCode != 200 ||
          metadata is! Map ||
          metadata['issuer'] != issuer) {
        continue;
      }
      final endpoint = Uri.tryParse(
        metadata['revocation_endpoint'] as String? ?? '',
      );
      if (endpoint == null ||
          endpoint.scheme != 'https' ||
          endpoint.origin != base.origin) {
        return null;
      }
      return endpoint;
    }
    return null;
  }
}
