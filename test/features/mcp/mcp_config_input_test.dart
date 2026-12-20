import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/upstream/mcp_config_input.dart';

import '../../support/vector_helpers.dart';

void main() {
  final cases =
      (readJsonFixture(
                'test/fixtures/mcp-access-v1/config-inputs.json',
              )['cases']
              as List)
          .cast<Map<String, dynamic>>();

  String reason(McpSourceRejection value) => switch (value) {
    McpSourceRejection.stdio => 'stdio',
    McpSourceRejection.placeholder => 'placeholder',
    // The shared cases do not tell a local address from a wrong one.
    McpSourceRejection.invalidUrl ||
    McpSourceRejection.localUrl => 'invalid-url',
    McpSourceRejection.notAConfiguration => 'not-a-configuration',
  };

  Map<String, Object?> server(McpSourceServer server) => {
    'name': server.name,
    'url': server.url,
    'host': server.host,
    'auth': switch (server.auth) {
      null => null,
      final auth => {
        'kind': 'header',
        'headerName': auth.headerName,
        'prefix': auth.prefix,
        'secret': auth.secret,
      },
    },
    'extraHeaders': [
      for (final header in server.extraHeaders)
        {'name': header.name, 'value': header.value},
    ],
    'keyHeaderCandidates': server.keyHeaderCandidates,
    'droppedHeaders': [
      for (final header in server.droppedHeaders)
        {'name': header.name, 'reason': header.reason.name},
    ],
  };

  for (final item in cases) {
    test(item['name'], () {
      final source = readMcpSource(item['input'] as String);
      expect([for (final s in source.servers) server(s)], item['servers']);
      expect([
        for (final r in source.rejected)
          {'name': r.name, 'reason': reason(r.reason)},
      ], item['rejected']);
    });
  }

  test('a local address has its own reason', () {
    for (final url in [
      'https://localhost:8443/mcp',
      'https://192.0.2.10/mcp',
      'https://[2001:db8::1]/mcp',
      'https://printer.local',
      'https://a.internal',
    ]) {
      expect(
        readMcpSource(url).rejected.single.reason,
        McpSourceRejection.localUrl,
        reason: url,
      );
    }
    for (final url in [
      'http://mcp.example.com/mcp',
      'mcp',
      '',
      'https://user@mcp.example.com',
    ]) {
      expect(
        readMcpSource(url).rejected.single.reason,
        McpSourceRejection.invalidUrl,
        reason: url,
      );
    }
  });
}
