import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/models/mcp_server_model.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';

import '../../support/vector_helpers.dart';

/// The shapes the backend is tested against too.
void main() {
  final routes =
      (readJsonFixture(
                'test/fixtures/mcp-access-v1/http-fixture.json',
              )['routes']
              as List)
          .cast<Map<String, dynamic>>();

  List<Map<String, dynamic>> cases(String method, String path) => [
    for (final route in routes)
      if (route['method'] == method && route['path'] == path)
        for (final item in (route['cases'] as List).cast<Map>())
          if ((item['response'] as Map)['status'] as int < 300)
            item.cast<String, dynamic>(),
  ];

  test('reads every served MCP server', () {
    final served = cases('GET', 'api/vaults/{vaultId}/mcp-servers/{entryId}');
    expect(served, isNotEmpty);
    for (final item in served) {
      final body = (item['response'] as Map)['body'] as Map<String, dynamic>;
      final server = McpServerModel.fromJson(body);
      expect(
        McpConnectionStatus.values.map((status) => status.name),
        contains(server.connectionState),
      );
      expect(server.proposal == null, body['proposal'] == null);
    }
  });

  test('reads every dependent grant', () {
    final served = cases(
      'GET',
      'api/vaults/{vaultId}/entries/{entryId}/mcp-dependents',
    );
    expect(served, isNotEmpty);
    for (final item in served) {
      final body = (item['response'] as Map)['body'] as Map<String, dynamic>;
      for (final grant in body['grants'] as List) {
        final model = McpDependentGrantModel.fromJson(
          grant as Map<String, dynamic>,
        );
        expect(model.recipient.keySuiteId, 'palladin-xwing-v1');
      }
    }
  });

  for (final (path, fields) in [
    (
      'api/vaults/{vaultId}/mcp-servers/{entryId}/policy',
      {
        'expectedPolicyRevision',
        'policy',
        'autoApproveToolChanges',
        'agentsCanReconnect',
      },
    ),
    (
      'api/vaults/{vaultId}/mcp-servers/{entryId}/catalog',
      {'expectedCatalogRevision', 'catalogRef', 'catalog', 'changes'},
    ),
    (
      'api/vaults/{vaultId}/mcp-servers/{entryId}/grants/{grantId}/scope',
      {'expectedPackageRevision', 'package', 'memberScope'},
    ),
  ]) {
    test('PUT $path takes the fields this app sends', () {
      final accepted = cases('PUT', path);
      expect(accepted, isNotEmpty);
      for (final item in accepted) {
        expect((item['request'] as Map).keys, containsAll(fields));
      }
    });
  }
}
