import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_new_server_secret.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_server_material.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_plaintext_codec.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../support/mcp_fixture.dart';

void main() {
  const tokens = {
    'schema': 'palladin.mcp-token-state.v1',
    'issuer': 'https://auth.example.com',
    'serverOrigin': 'https://mcp.example.com',
    'clientId': 'synthetic-client',
    'clientSecret': null,
    'accessToken': 'synthetic-access-token',
    'accessTokenExpiresAt': '2026-12-16T12:00:00Z',
    'refreshToken': 'synthetic-refresh-token',
    'refreshTokenExpiresAt': null,
    'obtainedAt': '2026-12-16T11:00:00Z',
    'scopes': ['mcp'],
    'subject': 'synthetic-user-1',
  };
  const catalog = {
    'protocolVersion': '2026-07-28',
    'tools': [
      {
        'name': 'query-run',
        'title': null,
        'description': 'Runs a query.',
        'inputSchema': null,
        'outputSchema': null,
        'annotations': {'readOnlyHint': true},
        'reduced': null,
      },
    ],
    'skippedToolCount': 0,
  };
  Map<String, dynamic> content({
    String resource = 'https://mcp.example.com/mcp',
    bool header = false,
  }) => {
    'server': {'url': 'https://mcp.example.com/mcp', 'host': 'mcp.example.com'},
    'auth': header
        ? {'kind': 'header', 'headerName': 'X-Api-Key', 'prefix': ''}
        : {
            'kind': 'oauth',
            'issuer': 'https://auth.example.com',
            'resource': resource,
            'scopes': ['mcp'],
            'preRegisteredClient': null,
            'subject': 'synthetic-user-1',
            'accountLabel': null,
          },
    'extraHeaders': <Object?>[],
  };

  McpServerMaterial open(Map<String, Object?> secret) => McpServerMaterial.open(
    VaultPlaintextCodec.encode(VaultPlaintextKind.memberSecret, secret),
    scope: mcpScope,
  );

  test('a new server has its own keys and opens its first documents', () {
    final first = newMcpServerSecret(
      label: ' Analytics ',
      description: null,
      content: content(),
      iconReference: null,
      keyEntryId: null,
    );
    final second = newMcpServerSecret(
      label: 'Analytics',
      description: null,
      content: content(),
      iconReference: null,
      keyEntryId: null,
    );
    expect(first['memberLabel'], 'Analytics');
    final keys = (first['content']! as Map)['stateKey'];
    expect(keys, isNot((second['content']! as Map)['stateKey']));

    final material = open(first);
    try {
      final sealed = hostMcpCrypto.sealNewObjects(
        material,
        catalog: catalog,
        tokenState: tokens,
      );
      final opened =
          jsonDecode(
                core.mcpOpenObject(
                  kind: 'mcpCatalog',
                  key: material.catalogKey,
                  contextJson: jsonEncode({
                    ...mcpScope,
                    'catalogRevision': '1',
                  }),
                  envelopeJson: jsonEncode(sealed['catalog']),
                ),
              )
              as Map;
      expect(opened['catalogRef'], sealed['catalogRef']);
      expect((opened['tools'] as List).single['toolDigest'], isA<String>());
      final state =
          jsonDecode(
                core.mcpOpenObject(
                  kind: 'mcpTokenState',
                  key: material.stateKey,
                  contextJson: jsonEncode({
                    ...mcpScope,
                    'stateRevision': '1',
                    'stateKeyVersion': 1,
                    'issuer': 'https://auth.example.com',
                    'serverOrigin': 'https://mcp.example.com',
                  }),
                  envelopeJson: jsonEncode(sealed['tokenState']),
                ),
              )
              as Map;
      expect(state['refreshToken'], 'synthetic-refresh-token');
      expect(sealed['policy'], isA<Map>());
    } finally {
      material.dispose();
    }
  });

  test('tokens for another issuer are never saved with the server', () {
    final material = open(
      newMcpServerSecret(
        label: 'Analytics',
        description: null,
        content: content(),
        iconReference: null,
        keyEntryId: null,
      ),
    );
    try {
      expect(
        () => hostMcpCrypto.sealNewObjects(
          material,
          catalog: catalog,
          tokenState: {...tokens, 'issuer': 'https://other.example.com'},
        ),
        throwsA(isA<core.PalladinCryptoException>()),
      );
    } finally {
      material.dispose();
    }
  });

  test('a sign-in for another resource is refused', () {
    expect(
      () => newMcpServerSecret(
        label: 'Analytics',
        description: null,
        content: content(resource: 'https://other.example.com/mcp'),
        iconReference: null,
        keyEntryId: null,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('an API key server names its Key Entry', () {
    expect(
      () => newMcpServerSecret(
        label: 'Analytics',
        description: null,
        content: content(header: true),
        iconReference: null,
        keyEntryId: null,
      ),
      throwsFormatException,
    );
    final secret = newMcpServerSecret(
      label: 'Analytics',
      description: null,
      content: content(header: true),
      iconReference: null,
      keyEntryId: mcpKeyEntryId,
    );
    final material = open(secret);
    expect(material.keyEntryId, mcpKeyEntryId);
    material.dispose();
    // The key reaches Agents only through the server.
    final key = newMcpKeySecret('Analytics API key', 'synthetic-api-key');
    expect(key.discoverable, isFalse);
    VaultPlaintextCodec.encode(VaultPlaintextKind.memberSecret, key.toJson());
  });
}
