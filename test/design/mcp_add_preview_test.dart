import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/mcp/domain/repositories/mcp_add_repository.dart';
import 'package:mobile_palladin/features/mcp/domain/repositories/mcp_repository.dart';

import '../../design/mobile/mcp_adapters.dart';

void main() {
  tearDown(getIt.reset);

  test('the preview adds MCP servers from fixtures only', () async {
    registerMcpPreview();
    final add = getIt<McpAddRepository>();
    expect(add, isA<PreviewMcpAddRepository>());

    add.read('https://mcp.posthog.example/mcp');
    expect((await add.detect()).authKind, McpAuthKind.oauth);
    final signedIn = await add.signIn();
    expect(signedIn.tools, isNotEmpty);
    expect(signedIn.account, 'member@example.invalid');

    add.read('https://key.metrics.example/mcp');
    expect((await add.detect()).authKind, McpAuthKind.apiKey);
    final keyed = await add.connectWithKey(
      headerName: 'X-Api-Key',
      value: 'preview',
    );
    expect(keyed.tools, isNotEmpty);
    expect(
      await add.save(vaultId: 'vault-work', name: 'Metrics', keyLabel: 'Key'),
      isNotEmpty,
    );
  });

  test('the preview edits sign in from fixtures only', () async {
    registerMcpPreview();
    // The real McpEditSignIn lives only in McpRepositoryImpl.
    final mcp = getIt<McpRepository>();
    expect(mcp, isA<PreviewMcpRepository>());
    final server = await mcp.server('vault-work', 'mcp-posthog');
    final account = await mcp.signInForEdit(
      server,
      'https://eu.posthog.example/mcp',
    );
    expect(account.signInHost, 'eu.posthog.example');
  });
}
