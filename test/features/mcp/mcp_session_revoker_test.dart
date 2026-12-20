import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_session_revoker.dart';

/// Answers by URL; records every request.
class _Adapter implements HttpClientAdapter {
  _Adapter(this.responses);

  final Map<String, (int, Object?)> responses;
  final requests = <(RequestOptions, String?)>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    String? body;
    if (requestStream != null) {
      body = utf8.decode(
        await requestStream.fold<List<int>>(
          [],
          (all, part) => all..addAll(part),
        ),
      );
    }
    requests.add((options, body));
    final (status, data) = responses[options.uri.toString()] ?? (404, null);
    return ResponseBody.fromString(
      data == null ? '' : jsonEncode(data),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  const issuer = 'https://auth.example.com';
  const metadataUrl =
      'https://auth.example.com/.well-known/oauth-authorization-server';
  const tokens = {
    'clientId': 'synthetic-client',
    'refreshToken': 'synthetic-refresh-token',
    'accessToken': 'synthetic-access-token',
  };

  (McpSessionRevoker, _Adapter) revoker(Map<String, (int, Object?)> answers) {
    final adapter = _Adapter(answers);
    final dio = Dio(BaseOptions(validateStatus: (_) => true))
      ..httpClientAdapter = adapter;
    return (McpSessionRevoker(dio: dio), adapter);
  }

  test('revokes the refresh token at the issuer\'s own endpoint', () async {
    final (subject, adapter) = revoker({
      metadataUrl: (
        200,
        {'issuer': issuer, 'revocation_endpoint': '$issuer/revoke'},
      ),
      '$issuer/revoke': (200, null),
    });
    expect(await subject.revoke(issuer: issuer, tokens: tokens), isTrue);
    final (request, body) = adapter.requests.last;
    expect(request.uri.toString(), '$issuer/revoke');
    expect(Uri.splitQueryString(body!), {
      'token': 'synthetic-refresh-token',
      'token_type_hint': 'refresh_token',
      'client_id': 'synthetic-client',
    });
  });

  test('an endpoint on another origin counts as none', () async {
    final (subject, adapter) = revoker({
      metadataUrl: (
        200,
        {
          'issuer': issuer,
          'revocation_endpoint': 'https://evil.example.com/revoke',
        },
      ),
    });
    expect(await subject.revoke(issuer: issuer, tokens: tokens), isFalse);
    expect(adapter.requests, hasLength(1));
  });

  test('metadata of another issuer is not used', () async {
    final (subject, adapter) = revoker({
      metadataUrl: (
        200,
        {
          'issuer': 'https://other.example.com',
          'revocation_endpoint': '$issuer/revoke',
        },
      ),
    });
    expect(await subject.revoke(issuer: issuer, tokens: tokens), isFalse);
    expect(
      adapter.requests.map((request) => request.$1.method),
      everyElement('GET'),
    );
  });

  test('a refusal or a redirect is reported as failed', () async {
    for (final status in [302, 400, 503]) {
      final (subject, _) = revoker({
        metadataUrl: (
          200,
          {'issuer': issuer, 'revocation_endpoint': '$issuer/revoke'},
        ),
        '$issuer/revoke': (status, null),
      });
      expect(await subject.revoke(issuer: issuer, tokens: tokens), isFalse);
    }
  });

  test('a confidential client authenticates with Basic', () async {
    final (subject, adapter) = revoker({
      metadataUrl: (
        200,
        {'issuer': issuer, 'revocation_endpoint': '$issuer/revoke'},
      ),
      '$issuer/revoke': (200, null),
    });
    await subject.revoke(
      issuer: issuer,
      tokens: {...tokens, 'clientSecret': 'synthetic-secret'},
      client: const {'tokenEndpointAuthMethod': 'client_secret_basic'},
    );
    final (request, body) = adapter.requests.last;
    expect(request.headers['Authorization'], startsWith('Basic '));
    expect(Uri.splitQueryString(body!).containsKey('client_secret'), isFalse);
  });
}
