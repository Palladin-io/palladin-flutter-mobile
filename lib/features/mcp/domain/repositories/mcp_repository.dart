import '../entities/mcp_server.dart';

/// MCP server Entries. Every method throws a typed `McpException`.
abstract interface class McpRepository {
  /// Opens the server as the verified local index names it.
  Future<McpServer> server(String vaultId, String entryId);

  Future<void> setAgentsCanReconnect(McpServer server, {required bool enabled});

  /// Switching it off approves exactly the tools in [server].
  Future<void> setAutoApproveToolChanges(
    McpServer server, {
    required bool enabled,
  });

  /// A null [classification] restores the server's own label.
  Future<void> classifyTool(
    McpServer server,
    McpTool tool,
    McpToolClassification? classification,
  );
}
