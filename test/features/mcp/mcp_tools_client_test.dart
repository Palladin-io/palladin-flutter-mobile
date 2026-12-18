import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/upstream/mcp_tools_client.dart';
import 'package:mobile_palladin/features/mcp/data/upstream/mcp_upstream.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../support/fake_mcp_provider.dart';
import '../../support/mcp_fixture.dart';

void main() {
  setUpAll(() => hostMcpCrypto);
  final url = Uri.parse(fakeMcpUrl);
  const key = {'X-Api-Key': 'synthetic-api-key'};

  (FakeMcpProvider, McpToolsClient) setup() {
    final provider = FakeMcpProvider()
      ..tools = [
        for (final name in ['a', 'b', 'c'])
          {'name': name, 'description': 'Tool $name'},
      ];
    return (provider, McpToolsClient(provider.upstream()));
  }

  Future<McpUpstreamCode?> code(Future<Object?> run) => run.then(
    (_) => null,
    onError: (Object error) => (error as McpUpstreamException).code,
  );

  for (final legacy in [false, true]) {
    test('reads every page (older era: $legacy)', () async {
      final (provider, client) = setup();
      provider.legacy = legacy;
      final pages = await client.list(url, key);
      expect(pages.protocolVersion, legacy ? '2025-06-18' : '2026-07-28');
      final listed =
          jsonDecode(core.mcpListTools(messages: pages.messages)) as Map;
      expect(
        [for (final tool in listed['tools'] as List) tool['name']],
        ['a', 'b', 'c'],
      );
    });
  }

  test('hands every answer on exactly as the server wrote it', () async {
    final (provider, client) = setup();
    const text =
        '{ "jsonrpc":"2.0", "id":1, "result":{"tools":[{"name":"a","name":"b"}]} }';
    provider.once['POST /mcp'] = [
      FakeAnswer(
        200,
        headers: const {'content-type': 'application/json'},
        chunks: const [text],
      ),
    ];
    expect((await client.list(url, key)).messages, [text]);
  });

  test('finds the answer behind notifications in an event stream', () async {
    final (provider, client) = setup();
    provider.once['POST /mcp'] = [
      FakeAnswer(
        200,
        headers: const {'content-type': 'text/event-stream; charset=utf-8'},
        chunks: const [
          ': hi\n\ndata: {"jsonrpc":"2.0","method":"x"}\n\nda',
          'ta: {"jsonrpc":"2.0","id":9,"result":{}}\r\n\r\ndata: {"jsonrpc":"2.0","id":1,',
          '"result":{"tools":[]}}\n\n',
        ],
      ),
    ];
    expect((await client.list(url, key)).messages, [
      '{"jsonrpc":"2.0","id":1,"result":{"tools":[]}}',
    ]);
  });

  test('a redirect is not followed with the key', () async {
    final (provider, client) = setup();
    provider.once['POST /mcp'] = [
      FakeAnswer(
        307,
        headers: const {'location': 'https://other.example.com/mcp'},
      ),
    ];
    expect(await code(client.list(url, key)), isNotNull);
    expect(provider.requests, hasLength(1));
  });

  test('stops at 100 pages', () async {
    final (provider, client) = setup();
    provider
      ..pageSize = 1
      ..tools = [
        for (var i = 0; i < 202; i++) {'name': 't$i'},
      ];
    expect(await code(client.list(url, key)), McpUpstreamCode.tooLarge);
    expect(provider.requests, hasLength(100));
  });

  test('stops at the size limit', () async {
    final (provider, client) = setup();
    provider.once['POST /mcp'] = [
      FakeAnswer(
        200,
        headers: const {'content-type': 'application/json'},
        stream: Stream.periodic(Duration.zero, (_) => List.filled(1048576, 32)),
      ),
    ];
    expect(await code(client.list(url, key)), McpUpstreamCode.tooLarge);
  });

  for (final (name, answer, expected) in [
    (
      'another media type',
      FakeAnswer(
        200,
        headers: const {'content-type': 'text/html'},
        chunks: const ['{}'],
      ),
      McpUpstreamCode.invalidResponse,
    ),
    (
      'an answer to another request',
      FakeAnswer.json({
        'jsonrpc': '2.0',
        'id': 7,
        'result': {'tools': []},
      }),
      McpUpstreamCode.invalidResponse,
    ),
    (
      'an error',
      FakeAnswer.json({
        'jsonrpc': '2.0',
        'id': 1,
        'error': {'code': -1, 'message': 'synthetic-api-key'},
      }),
      McpUpstreamCode.rejected,
    ),
    ('a refused key', FakeAnswer(403), McpUpstreamCode.unauthorized),
    (
      'an error only a newer server sends',
      FakeAnswer.json({
        'jsonrpc': '2.0',
        'id': 1,
        'error': {'code': -32020},
      }, status: 400),
      McpUpstreamCode.rejected,
    ),
  ]) {
    test('fails on $name without server text', () async {
      final (provider, client) = setup();
      provider.once['POST /mcp'] = [answer];
      final error = await client
          .list(url, key)
          .then<Object?>((_) => null, onError: (Object error) => error);
      expect((error! as McpUpstreamException).code, expected);
      expect(error.toString(), isNot(contains('synthetic-api-key')));
    });
  }

  test('the probe sends no credential and reads the challenge', () async {
    final (provider, client) = setup();
    final probe = await client.probe(url);
    expect(probe.status, 401);
    expect(probe.challenge, contains('resource_metadata'));
    expect(provider.requests.single.headers.containsKey('X-Api-Key'), isFalse);
  });
}
