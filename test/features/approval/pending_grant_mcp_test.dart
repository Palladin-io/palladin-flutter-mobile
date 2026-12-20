import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/approval/data/models/pending_grant_model.dart';

void main() {
  Map<String, dynamic> json(Map<String, Object?> extra) => {
    'id': 'grant',
    'vaultId': 'vault',
    'agentId': 'agent',
    'entryId': 'entry',
    'agentPublicKey': 'key',
    'createdAt': '2026-12-18T10:00:00Z',
    ...extra,
  };

  test('only the McpAccess grant type is reviewed as an MCP request', () {
    final mcp = PendingGrantModel.fromJson(
      json({'type': 'mcpAccess', 'mcpEntryId': 'server'}),
    ).toEntity();
    expect(mcp.isMcpAccess, isTrue);
    expect(mcp.mcpEntryId, 'server');
    // The field alone does not make a request an MCP one.
    final granular = PendingGrantModel.fromJson(
      json({'type': 'granular', 'mcpEntryId': 'server'}),
    ).toEntity();
    expect(granular.isMcpAccess, isFalse);
  });
}
