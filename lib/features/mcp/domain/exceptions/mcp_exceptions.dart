enum McpErrorKind {
  notFound,
  forbidden,

  /// The server, its key, the policy, the catalog or the grant is no longer
  /// the one the member saw. Nothing was sealed or saved.
  changed,

  /// The Vault was locked or the account switched.
  locked,

  /// An object did not open, or an older revision than one already seen in
  /// this session was served.
  unverified,
  networkError,
  unknown,
}

class McpException implements Exception {
  const McpException(this.kind);

  final McpErrorKind kind;

  @override
  String toString() => 'McpException(${kind.name})';
}
