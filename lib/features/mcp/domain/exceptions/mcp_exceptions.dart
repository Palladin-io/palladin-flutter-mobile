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

  /// Older than a revision this device has opened. The member may look at
  /// it, but nothing is sealed or saved.
  behind,

  /// The Agent's key is not the one a member approved; only revoking and a
  /// new grant change it.
  recipientChanged,

  /// The access has expired; it is not sealed again.
  expired,

  /// An earlier access ended and its state key is not rotated yet, so no new
  /// access is sealed.
  rotationPending,

  /// The state key rotation after a revoke is not committed; the revoked
  /// Agent may still read the stored state.
  accessNotEnded,

  /// The server would move to another origin with extra headers the member
  /// has not decided about. Nothing was saved.
  extraHeadersUndecided,

  /// The new sign-in was closed, refused or failed at the provider.
  signInNotCompleted,

  /// The address offers no sign-in this app may use.
  signInUnavailable,
  networkError,
  unknown,
}

class McpException implements Exception {
  const McpException(this.kind);

  final McpErrorKind kind;

  @override
  String toString() => 'McpException(${kind.name})';
}
