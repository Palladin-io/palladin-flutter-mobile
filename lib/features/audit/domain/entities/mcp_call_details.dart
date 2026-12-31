/// An audited MCP call's tool and arguments as this device could open them.
sealed class McpCallDetails {
  const McpCallDetails();
}

/// Verified and decrypted for exactly the audit row it is shown in.
final class OpenedMcpCallDetails extends McpCallDetails {
  const OpenedMcpCallDetails({
    required this.tool,
    required this.arguments,
    required this.truncated,
  });

  /// The real tool name the Agent called.
  final String tool;

  /// The call's arguments as display text: indented JSON, or the JSON prefix
  /// the runtime kept when the arguments exceeded the envelope limit.
  final String arguments;

  /// Whether the runtime shortened [arguments].
  final bool truncated;
}

/// The envelope could not be verified or opened for this row.
final class UnavailableMcpCallDetails extends McpCallDetails {
  const UnavailableMcpCallDetails();
}
