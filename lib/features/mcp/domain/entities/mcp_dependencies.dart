/// MCP servers that use an Entry about to be deleted.
class McpDependencies {
  const McpDependencies({required this.serverNames, this.unchecked = false});

  final List<String> serverNames;

  /// Some server could not be checked, so the list may be incomplete.
  final bool unchecked;

  bool get isEmpty => serverNames.isEmpty && !unchecked;
}
