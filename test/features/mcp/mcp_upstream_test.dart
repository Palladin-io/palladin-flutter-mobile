import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/upstream/mcp_upstream.dart';

import '../../support/fake_mcp_provider.dart';
import '../../support/mcp_fixture.dart';

void main() {
  setUpAll(() => hostMcpCrypto);
  const start = 'https://mcp.example.com/.well-known/oauth-protected-resource';
  FakeAnswer moved(String to) => FakeAnswer(302, headers: {'location': to});

  Future<McpUpstreamResponse> metadata(FakeMcpProvider provider) =>
      provider.upstream().send(
        Uri.parse(start),
        followRedirects: true,
        timeout: const Duration(seconds: 5),
      );

  Future<McpUpstreamCode?> code(Future<Object?> run) => run.then(
    (_) => null,
    onError: (Object error) => (error as McpUpstreamException).code,
  );

  test('metadata follows a public redirect and says so', () async {
    final provider = FakeMcpProvider()
      ..documents.addAll({
        start: moved('/meta.json'),
        'https://mcp.example.com/meta.json': FakeAnswer.json({'ok': true}),
      });
    final response = await metadata(provider);
    expect(response.status, 200);
    expect(response.redirected, isTrue);
    response.close();
  });

  test(
    'a redirect to a private or plain-http address is never requested',
    () async {
      for (final to in [
        'http://mcp.example.com/meta.json',
        'https://127.0.0.1/meta.json',
        'https://10.0.0.8/meta.json',
      ]) {
        final provider = FakeMcpProvider()..documents[start] = moved(to);
        expect(await code(metadata(provider)), McpUpstreamCode.invalidUrl);
        expect(provider.requests, hasLength(1), reason: to);
      }
    },
  );

  test('stops after three redirects', () async {
    final provider = FakeMcpProvider()..documents[start] = moved(start);
    expect(await code(metadata(provider)), McpUpstreamCode.invalidUrl);
    expect(provider.requests, hasLength(4));
  });

  test('other requests never follow a redirect', () async {
    final provider = FakeMcpProvider()..documents[start] = moved('/meta.json');
    final response = await provider.upstream().send(
      Uri.parse(start),
      timeout: const Duration(seconds: 5),
    );
    expect(response.status, 302);
    response.close();
    expect(provider.requests, hasLength(1));
  });

  test('a private address is refused before any request', () async {
    final provider = FakeMcpProvider();
    expect(
      await code(
        provider.upstream().send(
          Uri.parse('https://192.168.1.4/mcp'),
          timeout: const Duration(seconds: 5),
        ),
      ),
      McpUpstreamCode.invalidUrl,
    );
    expect(provider.requests, isEmpty);
  });
}
