import 'dart:async';
import 'dart:convert';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'mcp_oauth_callbacks.dart';
import 'mcp_oauth_rules.dart';
import 'mcp_sign_in_discovery.dart';
import 'mcp_upstream.dart';

const _tokenTimeout = Duration(seconds: 20);
const _maxTokenBytes = 65536;
const _signInTimeout = Duration(minutes: 5);
final _token = RegExp(r'^[\x21-\x7e]+$');

/// A finished sign-in: the token state to seal, and the account the member
/// sees. Held in memory only, by the add or edit flow.
class McpSignedIn {
  const McpSignedIn({
    required this.tokenState,
    required this.accountLabel,
    required this.issuer,
    required this.resource,
  });

  /// `palladin.mcp-token-state.v1`; the caller clears it.
  final Map<String, Object?> tokenState;
  final String? accountLabel;
  final String issuer;
  final String resource;

  String? get subject => tokenState['subject'] as String?;
  List<String> get scopes => (tokenState['scopes']! as List).cast<String>();
  bool get refreshes => tokenState['refreshToken'] != null;
}

/// Signs in at an MCP server's authorization server in the system browser
/// (RFC 8252) and exchanges the code: PKCE S256, a fresh `state`, the
/// `resource` parameter and the `iss` check, with a client from the
/// metadata document or a fresh registration.
class McpOAuthClient {
  McpOAuthClient({
    required this._upstream,
    required this._callbacks,
    required this._launch,
    required this.clientName,
    this._now = DateTime.now,
  });

  final McpUpstream _upstream;
  final McpOAuthCallbacks _callbacks;
  final Future<bool> Function(Uri url) _launch;
  final String clientName;
  final DateTime Function() _now;

  /// Null where this app has no callback address.
  Uri? get redirectUri => _callbacks.redirectUri;

  Future<McpSignedIn> signIn(
    McpSignInOffer offer, {
    required String serverUrl,
    required String? clientMetadataUrl,
  }) async {
    final redirect = redirectUri;
    final choice = offer.client;
    if (redirect == null || choice == null) {
      throw const McpOAuthException(McpOAuthCode.unavailable);
    }
    final server = offer.server;
    final clientId = switch (choice) {
      McpClientChoice.clientMetadataDocument => clientMetadataUrl!,
      McpClientChoice.dynamicRegistration => await _register(server, redirect),
    };
    final verifier = _random();
    final state = _random();
    final authorization = Uri.parse(server.authorizationEndpoint);
    final url = authorization.replace(
      queryParameters: {
        ...authorization.queryParameters,
        'response_type': 'code',
        'client_id': clientId,
        'redirect_uri': redirect.toString(),
        'state': state,
        'resource': offer.resource.resource,
        'code_challenge': _base64Url(core.sha256(input: utf8.encode(verifier))),
        'code_challenge_method': 'S256',
        if (offer.scopes.isNotEmpty) 'scope': offer.scopes.join(' '),
      },
    );
    final answer = _callbacks.expect(state, timeout: _signInTimeout);
    final Uri callback;
    try {
      if (!await _launch(url)) {
        _callbacks.cancel();
        throw const McpOAuthException(McpOAuthCode.unavailable);
      }
      callback = await answer;
    } on McpSignInCancelled {
      throw const McpOAuthException(McpOAuthCode.cancelled);
    } on TimeoutException {
      throw const McpOAuthException(McpOAuthCode.cancelled);
    }
    final code = _readCode(callback, redirect, state, server);
    final grant = await _exchange(server.tokenEndpoint, {
      'grant_type': 'authorization_code',
      'code': code,
      'redirect_uri': redirect.toString(),
      'client_id': clientId,
      'code_verifier': verifier,
      'resource': offer.resource.resource,
    });
    final account = mcpAccountOf(
      grant['id_token'],
      grant['access_token'] as String,
      _grantedScopes(grant) ?? offer.scopes,
    );
    final now = _now().toUtc();
    String? after(Object? seconds) =>
        seconds is int ? _instant(now.add(Duration(seconds: seconds))) : null;
    return McpSignedIn(
      issuer: server.issuer,
      resource: offer.resource.resource,
      accountLabel: account.label,
      tokenState: {
        'schema': 'palladin.mcp-token-state.v1',
        'issuer': server.issuer,
        'serverOrigin': core.mcpServerOrigin(url: serverUrl),
        'clientId': clientId,
        'clientSecret': null,
        'accessToken': grant['access_token'],
        'accessTokenExpiresAt': after(grant['expires_in']),
        'refreshToken': grant['refresh_token'],
        'refreshTokenExpiresAt': after(grant['refresh_token_expires_in']),
        'obtainedAt': _instant(now),
        'scopes': _grantedScopes(grant) ?? offer.scopes,
        'subject': account.subject,
      },
    );
  }

  /// Ends the pending sign-in, at a lock or when the member gives up.
  void cancel() => _callbacks.cancel();

  /// The answer is checked in order: our address, our `state`, the issuer,
  /// and only then the result.
  String _readCode(
    Uri answer,
    Uri redirect,
    String state,
    McpAuthorizationServer server,
  ) {
    String? one(String name) {
      final values = answer.queryParametersAll[name];
      if (values != null && values.length > 1) {
        throw const McpOAuthException(McpOAuthCode.providerError);
      }
      return values?.single;
    }

    if (answer.origin != redirect.origin ||
        answer.path != redirect.path ||
        one('state') != state) {
      throw const McpOAuthException(McpOAuthCode.providerError);
    }
    mcpAssertResponseIssuer(server, one('iss'));
    final error = one('error');
    if (error != null) {
      throw McpOAuthException(
        error == 'access_denied'
            ? McpOAuthCode.accessDenied
            : McpOAuthCode.providerError,
      );
    }
    final code = one('code');
    if (code == null || code.isEmpty) {
      throw const McpOAuthException(McpOAuthCode.providerError);
    }
    return code;
  }

  /// Each sign-in registers its own public client for exactly its address.
  Future<String> _register(McpAuthorizationServer server, Uri redirect) async {
    final response = await _upstream.send(
      Uri.parse(server.registrationEndpoint!),
      method: 'POST',
      timeout: _tokenTimeout,
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: jsonEncode({
        'client_name': clientName,
        'redirect_uris': [redirect.toString()],
        'application_type': 'native',
        'token_endpoint_auth_method': 'none',
        'grant_types': ['authorization_code', 'refresh_token'],
        'response_types': ['code'],
      }),
    );
    final client = mcpParseObject(
      await response.text(McpByteAllowance(_maxTokenBytes)),
    );
    final method = client?['token_endpoint_auth_method'];
    final isPublic =
        method == 'none' ||
        (method == null && client?['client_secret'] == null);
    final id = client?['client_id'];
    if (response.status < 200 ||
        response.status >= 300 ||
        !isPublic ||
        id is! String ||
        !RegExp(r'^[\x20-\x7e]{1,2048}$').hasMatch(id)) {
      throw const McpOAuthException(McpOAuthCode.unavailable);
    }
    return id;
  }

  Future<Map<String, dynamic>> _exchange(
    String endpoint,
    Map<String, String> form,
  ) async {
    final response = await _upstream.send(
      Uri.parse(endpoint),
      method: 'POST',
      timeout: _tokenTimeout,
      headers: const {
        'Content-Type': 'application/x-www-form-urlencoded',
        'Accept': 'application/json',
      },
      body: Uri(queryParameters: form).query,
    );
    final status = response.status;
    final body =
        mcpParseObject(await response.text(McpByteAllowance(_maxTokenBytes))) ??
        const <String, dynamic>{};
    // Some providers report an OAuth error with status 200.
    if (body['error'] is String) {
      throw McpOAuthException(
        body['error'] == 'invalid_grant'
            ? McpOAuthCode.invalidGrant
            : McpOAuthCode.providerError,
      );
    }
    final access = body['access_token'];
    final refresh = body['refresh_token'];
    bool token(Object? value) => value is String && _token.hasMatch(value);
    bool seconds(Object? value) =>
        value == null || (value is int && value >= 0);
    if (status < 200 ||
        status >= 300 ||
        !token(access) ||
        '${body['token_type']}'.toLowerCase() != 'bearer' ||
        (refresh != null && !token(refresh)) ||
        !seconds(body['expires_in']) ||
        !seconds(body['refresh_token_expires_in'])) {
      throw const McpOAuthException(McpOAuthCode.providerError);
    }
    return body;
  }

  static List<String>? _grantedScopes(Map<String, dynamic> grant) {
    final scope = grant['scope'];
    if (scope is! String) return null;
    return (scope
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort());
  }

  static String _random() => _base64Url(core.randomBytes(length: 32));

  static String _base64Url(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static String _instant(DateTime time) =>
      '${time.toUtc().toIso8601String().split('.').first.replaceAll('Z', '')}Z';
}
