import '../../../vault/domain/entities/entry_entity.dart';

/// Effective access class of one MCP tool, as the shared core decides it.
enum McpToolAccess { read, write, destructive, unknown }

/// Classification a member may set by hand; it overrides the server's hints.
enum McpToolClassification {
  read(McpToolAccess.read),
  write(McpToolAccess.write),
  destructive(McpToolAccess.destructive);

  const McpToolClassification(this.access);

  final McpToolAccess access;
}

enum McpScopeKind { all, readOnly, readWrite, selected }

/// Tool scope of an `McpAccess` grant.
class McpGrantScope {
  const McpGrantScope(this.kind, {this.tools = const []});

  const McpGrantScope.selected(List<String> tools)
    : this(McpScopeKind.selected, tools: tools);

  final McpScopeKind kind;

  /// Tool names; meaningful only for [McpScopeKind.selected].
  final List<String> tools;

  /// A scope of selected tools needs at least one.
  bool get isComplete => kind != McpScopeKind.selected || tools.isNotEmpty;

  /// Whether saving [other] would change nothing.
  bool sameAs(McpGrantScope other) =>
      kind == other.kind &&
      (kind != McpScopeKind.selected ||
          (tools.length == other.tools.length &&
              tools.toSet().containsAll(other.tools)));

  bool includes(McpTool tool) => kind == McpScopeKind.selected
      ? tools.contains(tool.name)
      : tool.includedIn.contains(kind);
}

enum McpToolRecentChange { added, changed }

/// One tool of the verified catalog.
class McpTool {
  const McpTool({
    required this.name,
    required this.description,
    required this.access,
    required this.serverAccess,
    required this.includedIn,
    this.classified = false,
    this.descriptionReduced = false,
    this.recentChange,
  });

  final String name;
  final String description;
  final McpToolAccess access;

  /// What the server's own hints say; [access] differs only after a member's
  /// choice.
  final McpToolAccess serverAccess;

  /// The scopes, other than [McpScopeKind.selected], that cover this tool.
  final Set<McpScopeKind> includedIn;

  /// A member set [access].
  final bool classified;

  /// The description was shortened, so nothing proves the shown text.
  final bool descriptionReduced;

  /// Set for seven days after an automatic catalog update touched the tool.
  final McpToolRecentChange? recentChange;
}

enum McpAuthKind { oauth, apiKey }

/// `reconnectRecommended`: still working, but a former Agent or member may
/// hold a token, so a fresh sign-in is advised.
enum McpConnectionStatus { connected, reconnectRecommended, reconnectRequired }

/// The exact policy, catalog and proposal a member sees, which the next write
/// replaces. Implemented by the data layer; it never holds a key or token.
abstract interface class McpShownRevision {}

/// One opened MCP server Entry. It holds no key, token, header value or query
/// value.
class McpServer {
  const McpServer({
    required this.entry,
    required this.address,
    required this.signInHost,
    this.extraHeaderNames = const [],
    required this.description,
    required this.authKind,
    required this.keyEntry,
    required this.signInEntry,
    required this.status,
    required this.lastRefreshedAt,
    required this.autoRefresh,
    required this.agentsCanReconnect,
    required this.autoApproveToolChanges,
    required this.tools,
    required this.skippedToolCount,
    required this.shown,
    this.behind = false,
    this.catalogChange,
    this.stateKeyRotationRequired = false,
  });

  /// The Entry revision this server was opened from. Access is only ever
  /// granted to exactly this revision.
  final EntryEntity entry;

  /// The server's URL with its query values masked.
  final String address;

  /// Where a member signs in, when that is not the server's own host.
  final String? signInHost;

  /// Names of further request headers; their values are never shown.
  final List<String> extraHeaderNames;
  final String description;
  final McpAuthKind authKind;

  /// The Key Entry that holds the API key, when [authKind] is
  /// [McpAuthKind.apiKey].
  final McpLinkedEntry? keyEntry;

  /// Credential an Agent may use to sign in again.
  final McpLinkedEntry? signInEntry;
  final McpConnectionStatus status;
  final DateTime? lastRefreshedAt;

  /// Null for an API key and when the stored session cannot be read.
  final bool? autoRefresh;
  final bool agentsCanReconnect;
  final bool autoApproveToolChanges;

  /// Null when the catalog does not open or is not the one a member approved.
  final List<McpTool>? tools;

  /// Invalid tools the server offers; nobody can use them. Their names are
  /// unverified server text and are never shown.
  final int skippedToolCount;
  final McpShownRevision shown;

  /// The server or its Key is older than this device has seen; it can be
  /// looked at but not changed.
  final bool behind;

  /// A tool change waiting for a member's decision; only in approval mode.
  final McpCatalogChange? catalogChange;

  /// An access ended; no new access until a member rotates the state key.
  final bool stateKeyRotationRequired;
}

enum McpCatalogChangeKind { added, changed, removed }

/// Why an MCP server row in an Entry list asks for attention.
enum McpServerAttention { reconnectRequired, catalogChange }

/// One tool a pending change touches: the tool as it would be after approval,
/// or the removed one, with the approved version of a changed tool.
class McpToolChange {
  const McpToolChange({required this.kind, required this.tool, this.before});

  final McpCatalogChangeKind kind;
  final McpTool tool;
  final McpTool? before;
}

/// A catalog change an Agent proposed, compared with the approved catalog.
class McpCatalogChange {
  const McpCatalogChange({
    required this.changeId,
    required this.tools,
    this.skippedToolCount = 0,
  });

  final String changeId;
  final List<McpToolChange> tools;

  /// Invalid tools left out of the proposed catalog.
  final int skippedToolCount;
}

/// An Entry of the same Vault named inside the encrypted server Entry.
class McpLinkedEntry {
  const McpLinkedEntry({required this.entryId, this.entry});

  final String entryId;

  /// Null when the Entry is missing, deleted or unreadable.
  final EntryEntity? entry;
}

/// What a repair did: [repaired] grants work again; [keyChanged] grants name
/// an Agent key the member never approved.
final class McpRepair {
  const McpRepair({this.repaired = const {}, this.keyChanged = const {}});

  final Set<String> repaired;
  final Set<String> keyChanged;
}

/// A pending MCP access request opened on this device.
class McpAccessRequest {
  const McpAccessRequest({
    required this.grantId,
    required this.agentId,
    required this.agentName,
    required this.reason,
    required this.requestedScope,
    required this.server,
    required this.approval,
  });

  final String grantId;
  final String agentId;
  final String? agentName;

  /// The Agent's own words, verified by the core.
  final String reason;
  final McpGrantScope requestedScope;

  /// The server as it is approved now; tools null when unverified.
  final McpServer server;

  /// What the data layer needs to approve exactly this request.
  final Object approval;

  /// Requested tools the approved catalog does not offer.
  List<String> get unknownTools {
    final known = {
      for (final tool in server.tools ?? const <McpTool>[]) tool.name,
    };
    return requestedScope.kind == McpScopeKind.selected
        ? [
            for (final name in requestedScope.tools)
              if (!known.contains(name)) name,
          ]
        : const [];
  }
}
