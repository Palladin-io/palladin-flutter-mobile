import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_server_material.dart';

import '../../support/mcp_fixture.dart';
import '../../support/vector_helpers.dart';

void main() {
  Map<String, dynamic> secret() =>
      jsonDecode(utf8.decode(mcpSecretBytes('oauth'))) as Map<String, dynamic>;

  test('a sign-in for another resource is refused', () {
    final value = secret();
    ((value['content'] as Map)['auth'] as Map)['resource'] =
        'https://other.example/mcp';
    expect(
      () => McpServerMaterial.open(canonicalVaultJson(value), scope: mcpScope),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'mcp-resource-mismatch',
        ),
      ),
    );
  });

  test('the server URL or its origin is accepted', () {
    for (final resource in [
      'https://mcp.example.com/mcp?tenant=1',
      'https://mcp.example.com',
    ]) {
      final value = secret();
      ((value['content'] as Map)['auth'] as Map)['resource'] = resource;
      McpServerMaterial.open(
        canonicalVaultJson(value),
        scope: mcpScope,
      ).dispose();
    }
  });
}
