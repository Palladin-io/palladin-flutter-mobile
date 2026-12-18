import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';

class _Shown implements McpShownRevision {
  const _Shown();
}

EntryEntity testMcpEntry({
  String label = 'PostHog',
  EntryType type = EntryType.mcp,
  String id = 'entry',
  String host = 'mcp.posthog.example',
}) => EntryEntity(
  id: id,
  vaultId: 'vault',
  label: label,
  urlDomain: type == EntryType.mcp ? host : null,
  type: type,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  currentRevision: '3',
);

McpTool testMcpTool(
  String name, {
  McpToolAccess access = McpToolAccess.read,
  McpToolAccess? serverAccess,
  String description = 'Runs a query.',
  bool descriptionReduced = false,
  McpToolRecentChange? recentChange,
}) => McpTool(
  name: name,
  description: description,
  access: access,
  serverAccess: serverAccess ?? access,
  includedIn: {
    McpScopeKind.all,
    if (access == McpToolAccess.read) McpScopeKind.readOnly,
    if (access != McpToolAccess.destructive) McpScopeKind.readWrite,
  },
  classified: serverAccess != null,
  descriptionReduced: descriptionReduced,
  recentChange: recentChange,
);

McpServer testMcpServer({
  EntryEntity? entry,
  McpAuthKind authKind = McpAuthKind.oauth,
  McpLinkedEntry? keyEntry,
  McpLinkedEntry? signInEntry,
  McpConnectionStatus status = McpConnectionStatus.connected,
  DateTime? lastRefreshedAt,
  bool? autoRefresh = true,
  bool agentsCanReconnect = true,
  bool autoApproveToolChanges = true,
  List<McpTool>? tools = const [],
  int skippedToolCount = 0,
  String description = '',
  String address = 'https://mcp.posthog.example/mcp',
  String? signInHost,
  bool behind = false,
  List<String> extraHeaderNames = const [],
  McpCatalogChange? catalogChange,
  bool stateKeyRotationRequired = false,
}) => McpServer(
  stateKeyRotationRequired: stateKeyRotationRequired,
  catalogChange: catalogChange,
  extraHeaderNames: extraHeaderNames,
  entry: entry ?? testMcpEntry(),
  address: address,
  signInHost: signInHost,
  description: description,
  authKind: authKind,
  keyEntry: keyEntry,
  signInEntry: signInEntry,
  status: status,
  lastRefreshedAt: lastRefreshedAt,
  autoRefresh: autoRefresh,
  agentsCanReconnect: agentsCanReconnect,
  autoApproveToolChanges: autoApproveToolChanges,
  tools: tools,
  skippedToolCount: skippedToolCount,
  shown: const _Shown(),
  behind: behind,
);
