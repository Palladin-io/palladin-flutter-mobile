import '../../../grants/domain/entities/grant.dart';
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

  /// Gives the Agent a new package for exactly the [server] and [grant] the
  /// member saw; it needs no new request.
  Future<void> changeGrantScope(
    McpServer server,
    Grant grant,
    McpGrantScope scope,
  );

  /// Renews access that stopped working, e.g. after a restore, for the Agent
  /// key the member approved. Does nothing for a member who may not manage
  /// both the Entry and access.
  Future<McpRepair> repairGrants(McpServer server);

  /// Approves exactly the change shown on [server], or rejects it. A change
  /// decided or replaced meanwhile fails as changed, so the newer one shows.
  Future<void> decideCatalogChange(McpServer server, {required bool approve});
}
