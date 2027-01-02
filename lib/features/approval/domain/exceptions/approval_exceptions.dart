/// Typed exceptions for the approval flow.
///
/// No user-facing text in the data/domain layer — the presentation layer
/// maps these to localized messages via `AppLocalizations`.
library;

/// Classifies all approval-flow failures.
enum ApprovalErrorKind {
  /// 404 — the grant / entry / vault no longer exists.
  notFound,

  /// 403 — the caller lacks the `GrantManage` permission.
  forbidden,

  /// 400 / 409 — payload rejected (grant not pending, not granular,
  /// neither/both of expiry+limit supplied, …).
  validation,

  /// 409 — the reviewed Entry/grant/Agent state changed; review must restart.
  conflict,

  /// Connection / timeout / send-failure on the wire.
  networkError,

  /// On-device crypto failure while producing the approval envelope.
  cryptoFailure,

  /// The vault is locked — no in-memory private key available to unwrap
  /// the VK, so the envelope cannot be produced.
  vaultLocked,

  /// The Agent's encryption key is still on a read-only suite; it must
  /// rotate onto the active suite before it can receive new access.
  keyMigrationPending,

  /// The Agent's signing key publication is missing or its signature over
  /// the request does not verify; nothing was decrypted.
  agentSignatureUnverified,

  /// The Vault's signing key must move to the hybrid suite first, but the
  /// Vault has more Agents and grants than one migration request carries.
  vaultSigningKeyMigrationTooLarge,

  /// The Vault's signing key must move to the hybrid suite first, but an
  /// Agent with a Script grant in it still has a read-only encryption key.
  vaultSigningKeyMigrationAgentKeyPending,

  /// A GRANULAR grant with no fields: its field-set commitment needs at
  /// least one field, so nothing is sent.
  noFields,

  /// The Entry is in the read-only Vault protocol 1 format.
  legacyEntryFormat,

  /// This app version does not know the Entry type.
  unsupportedEntryType,

  /// A passkey cannot be granted to an Agent yet.
  passkeyEntry,

  /// A bank account is never available to an Agent.
  bankAccountEntry,

  /// Any other unexpected failure.
  unknown,
}

/// Thrown by the approval repository / crypto service on any failure.
class ApprovalException implements Exception {
  const ApprovalException(this.kind);

  final ApprovalErrorKind kind;

  @override
  String toString() => 'ApprovalException(${kind.name})';
}
