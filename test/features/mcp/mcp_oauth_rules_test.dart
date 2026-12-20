import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/upstream/mcp_oauth_rules.dart';
import 'package:mobile_palladin/features/mcp/data/upstream/mcp_sign_in_discovery.dart';

import '../../support/fake_mcp_provider.dart';
import '../../support/vector_helpers.dart';

void main() {
  final cases = readJsonFixture('test/fixtures/mcp-access-v1/oauth-cases.json');
  List<Map<String, dynamic>> section(String name) =>
      (cases[name] as List).cast<Map<String, dynamic>>();

  const codes = {
    McpOAuthCode.resourceMismatch: 'mcp-resource-mismatch',
    McpOAuthCode.issuerMismatch: 'mcp-issuer-mismatch',
    McpOAuthCode.pkceUnsupported: 'mcp-pkce-unsupported',
    McpOAuthCode.scopeExceeded: 'mcp-scope-exceeded',
  };

  /// `(accepted, code)` of [run], as the shared cases write it.
  (bool, String?) outcome(void Function() run) {
    try {
      run();
      return (true, null);
    } on McpOAuthException catch (error) {
      return (false, codes[error.code]);
    }
  }

  group('resource metadata addresses', () {
    for (final item in section('protectedResourceMetadataUrls')) {
      test(item['name'], () {
        expect(
          mcpProtectedResourceMetadataUrls(
            Uri.parse(item['serverUrl'] as String),
            item['wwwAuthenticate'] as String?,
          ).map((url) => url.toString()),
          item['expected'],
        );
      });
    }
  });

  group('resource metadata', () {
    for (final item in section('protectedResourceMetadata')) {
      test(item['name'], () {
        McpResourceMetadata? read;
        final (accepted, code) = outcome(
          () => read = mcpReadResourceMetadata(
            item['serverUrl'] as String,
            item['metadataUrl'] as String,
            item['metadata'],
          ),
        );
        expect(accepted && read != null, item['accepted']);
        expect(code, item['code']);
        if (item['issuer'] case final issuer?) expect(read!.issuer, issuer);
      });
    }
  });

  group('authorization server', () {
    for (final item in section('authorizationServerMetadataUrls')) {
      test(item['name'], () {
        expect(
          mcpAuthorizationServerMetadataUrls(item['issuer'] as String),
          item['expected'],
        );
      });
    }
    for (final item in section('authorizationServerMetadata')) {
      test(item['name'], () {
        final (accepted, code) = outcome(
          () => mcpAssertIssuerAndPkce(
            item['expectedIssuer'] as String,
            item['metadata'] as Map<String, dynamic>,
          ),
        );
        expect(accepted, item['accepted']);
        expect(code, item['code']);
      });
    }
  });

  group('client', () {
    for (final item in section('clientRegistration')) {
      // A pre-registered client is not used in v1.
      if (item['preRegistered'] == true) continue;
      test(item['name'], () {
        final metadata = item['metadata'] as Map<String, dynamic>;
        final server = McpAuthorizationServer(
          issuer: 'https://auth.example.com',
          issAdvertised:
              metadata['authorization_response_iss_parameter_supported'] ==
              true,
          authorizationEndpoint: 'https://auth.example.com/authorize',
          tokenEndpoint: 'https://auth.example.com/token',
          registrationEndpoint: metadata['registration_endpoint'] as String?,
          revocationEndpoint: null,
          supportsMetadataDocument:
              metadata['client_id_metadata_document_supported'] == true,
          scopes: const [],
        );
        expect(
          mcpChooseClient(server, item['clientMetadataUrl'] as String?)?.name,
          item['expected'],
        );
      });
    }
    for (final item in section('authorizationResponseIssuer')) {
      test(item['name'], () {
        final server = McpAuthorizationServer(
          issuer: item['recordedIssuer'] as String,
          issAdvertised: item['issParameterSupported'] == true,
          authorizationEndpoint: '',
          tokenEndpoint: '',
          registrationEndpoint: null,
          revocationEndpoint: null,
          supportsMetadataDocument: false,
          scopes: const [],
        );
        final (accepted, code) = outcome(
          () => mcpAssertResponseIssuer(server, item['iss'] as String?),
        );
        expect(accepted, item['accepted']);
        expect(code, item['code']);
      });
    }
  });

  group('scopes and account', () {
    for (final item in section('requestedScopes')) {
      test(item['name'], () {
        expect(
          mcpRequestedScopes(
            item['challengeScope'] as String?,
            (item['resourceScopes'] as List?)?.cast<String>(),
            (item['authorizationServerScopes'] as List?)?.cast<String>() ??
                const [],
          ),
          item['expected'],
        );
      });
    }
    for (final item in section('grantedScopes')) {
      test(item['name'], () {
        expect(
          mcpScopesWithin(
            (item['granted'] as List).cast<String>(),
            (item['stored'] as List).cast<String>(),
          ),
          item['accepted'],
        );
      });
    }
    String? jwt(Object? claims) => claims == null
        ? null
        : 'e30.${base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '')}.c2ln';
    for (final item in section('subject')) {
      test(item['name'], () {
        expect(
          mcpAccountOf(
            jwt(item['idTokenClaims']),
            jwt(item['accessTokenClaims']) ?? 'opaque',
            (item['scopes'] as List).cast<String>(),
          ).subject,
          item['expected'],
        );
      });
    }
  });

  group('discovery flows', () {
    for (final item in section('discoveryFlows')) {
      test(item['name'], () async {
        final provider = FakeMcpProvider();
        for (final MapEntry(:key, :value)
            in (item['documents'] as Map<String, dynamic>).entries) {
          final document = value as Map<String, dynamic>;
          provider.documents[key] = document['body'] == null
              ? FakeAnswer(document['status'] as int)
              : FakeAnswer.json(
                  document['body'] as Object,
                  status: document['status'] as int,
                );
        }
        McpSignInOffer? offer;
        String? code;
        try {
          offer = await McpSignInDiscovery(provider.upstream()).offer(
            item['serverUrl'] as String,
            item['wwwAuthenticate'] as String?,
            clientMetadataUrl: item['clientMetadataUrl'] as String?,
          );
        } on McpOAuthException catch (error) {
          code = codes[error.code];
        }
        expect(offer != null, item['accepted']);
        expect(code, item['code']);
        if (offer == null) return;
        expect(offer.resource.issuer, item['issuer']);
        expect(offer.resource.resource, item['resource']);
        expect(offer.client?.name, item['registration']);
        expect(offer.scopes, item['scopes']);
        expect(offer.server.issAdvertised, item['issRequired']);
        // Metadata requests carry no credential.
        expect(
          provider.requests.every(
            (request) => !request.headers.containsKey('Authorization'),
          ),
          isTrue,
        );
      });
    }
  });
}
