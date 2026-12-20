import '../../../grants/domain/entities/grant.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../entities/mcp_server.dart';

/// MCP server Entries. Every method throws a typed `McpException`.
abstract interface class McpRepository {
  /// Opens the server as the verified local index names it.
  Future<McpServer> server(String vaultId, String entryId);

  /// Key Entries of [vaultId] that a server with an API key may use.
  List<EntryEntity> keyEntries(String vaultId);

  /// The address and sign-in of [entry] for its edit form.
  Future<McpServerConnection> connection(EntryEntity entry);

  /// Saves [edit] of [server] with fresh packages for its grants. A changed
  /// address or sign-in resets the stored connection; an OAuth session it
  /// ends is revoked after the save at the issuer that created it.
  Future<McpPreviousSession> updateServer(McpServer server, McpServerEdit edit);

  /// Signs in in the system browser for the server at [url]; the next
  /// [updateServer] with this [McpServerEdit.oauthUrl] stores it.
  Future<McpSignInAccount> signInForEdit(McpServer server, String url);

  /// Drops a sign-in the edit did not save and ends its tokens.
  void cancelEditSignIn();

  /// Tool names of one server by the reference its audit rows store. Empty
  /// when the server cannot be opened; a row then shows the shortened
  /// reference.
  Future<Map<String, String>> toolNames(String vaultId, String entryId);

  /// The servers in the member's Vaults that ask for attention, by Entry id.
  Future<Map<String, McpServerAttention>> attention();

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

  /// Records an MCP grant this device is about to revoke, so no reseal here
  /// includes it until its state key rotation is committed.
  Future<void> noteRevoked(String vaultId, String entryId, String grantId);

  /// Rotates the state key of the server [entryId] after an access ended, for
  /// a member with VaultManage and GrantManage; a lost race is retried until
  /// this device's own rotation is committed. Others do nothing.
  Future<void> rotateStateKey(String vaultId, String entryId);

  /// Continues every rotation a revoke on this device left unfinished.
  Future<void> resumeRotations();

  /// Undoes [noteRevoked] after the server refused the revoke.
  Future<void> forgetRevoked(String vaultId, String entryId, String grantId);

  /// Opens the pending access request [grantId] for the server [entryId].
  Future<McpAccessRequest> accessRequest(
    String vaultId,
    String entryId,
    String grantId,
  );

  /// Approves [request] with the member's [scope] and an optional end or use
  /// limit, never both.
  Future<void> approveAccess(
    McpAccessRequest request,
    McpGrantScope scope, {
    DateTime? expiresAt,
    int? queryLimit,
  });
}
