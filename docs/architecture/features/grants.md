# grants

Org-wide grant history feed + per-context grants tab (vault / entry / agent).

- **Cubit:** `OrgGrantsCubit`.
- **Pages:** none standalone — `ContextGrantsTab` is embedded inside vault/entry/agent detail screens.
- **Widgets:** `OrgGrantCard`, `ContextGrantsTab`, `RevokeGrantSheet`, and `GrantDetailRow` (exported, also used by `notifications`).
- `CardActionFooter` and `CardRevokeButton` in `core/widgets` own the existing footer band and revoke styling; Entry sharing reuses them and `GrantDetailRow` without changing Grant behavior.
- **Layering:** full data / domain / presentation split. Holds the grant domain entities consumed by `approval`.
- **Scopes:** `Granular`, `Full`, and `ScriptExecution` are separate domain cases. Script grants expose only value-free structural `scriptScopes` and `scriptPackageRevision` to Member UI; ciphertext is never returned by list/detail endpoints. Grant cards and re-grant sheets label Script execution explicitly and lock its method to `Exec`.
- **MCP access:** `GrantScope.mcpAccess` carries `mcpScope`, opened from the sealed member
  projection; an unreadable scope stays null and cannot be changed. Cards show expiry and
  scope in separate rows. See [mcp.md](mcp.md).
- **Authoritative grant discriminator:** management DTOs require the backend's explicit `type` (`full`, `granular`, `scriptExecution` or `mcpAccess`). The data boundary requires the discriminator and displays future values as unknown without selecting a known mutation producer. It never reconstructs access scope from `entryId`, payload shape, endpoint, `mode`, `scope`, or `grantMode`.
- **Encrypted history reasons:** list/detail DTOs retain the backend's canonical
  `EncryptedReason` envelope only in the data layer. `GrantReasonResolver`
  authenticates the reason with the grant's `agentSigningKey` publication
  (read-only frozen exception in `docs/architecture/signature-suite.md`) and
  the Vault message-key fingerprint,
  then decrypts the justification with the process-memory Member key before
  mapping it into the in-memory `Grant` presentation entity. Temporary key and
  plaintext byte buffers are wiped; failures hide only the reason, never the
  structural grant row. No plaintext reason is persisted or logged.
- **Inbox presentation read scope:** `withPresentationReads` coalesces encrypted
  Vault reads, and authenticated Entry-list loads, only
  within one hydration. Concurrent and later hydrations own separate maps.
  Every Grant still has its own authenticated reason projection and temporary
  key buffers; cryptographic contexts and keys are not shared across rows.
  Generation checks reject reads after lock/key replacement and prevent late
  results from escaping. Scope completion, including caller failure, waits for
  started reads to finish their cleanup before releasing the read maps.
  Single Grant and list callers retain their existing behavior.
- **Local Entry labels:** management DTOs carry only the structural `vaultId`
  and `entryId`. `GrantEntryLabelResolver` groups rows by Vault and resolves
  each label from the locally decrypted, runtime-only `MemberIndex`; a
  server-supplied plaintext `entryLabel` is ignored. Resolution failure keeps
  the structural grant row visible with the localized unknown-Entry fallback.
  A monotonic Member-key session guard aborts multi-Vault resolution and drops
  every plaintext projection when the app locks or replaces the Member key.
  Independent Vault indexes load through a bounded four-worker pool so an
  org-wide page does not serialize one synchronization round trip per Vault.
- **Server-authoritative history footers:** `Grant` carries `canRevoke`,
  `canGrantAgain`, and `activeCoveringGrantIds`. Active cards revoke; terminal
  expired/consumed/denied/revoked cards re-grant when allowed. Coverage-blocked
  cards open the exact newer active Grant in a detail sheet, including its
  revoke action. An active FULL Grant can be resolved even when the source card
  came from an Entry-scoped list. Other unavailable terminal records link to
  the related Agent or Vault instead of presenting a dead footer. Pending rows
  visible in a context tab link back to the Inbox review queue.

**Cross-feature deps:** `agents` (`AgentAvatar`), `approval` (consumes grant
entities), `vault` (`MemberEntryListLoader` for local Entry presentation).
Embedded by `vault`.

**⚠ Architecture smell:** `RevokeGrantSheet` inlines the drag handle → extract `SheetDragHandle`. `GrantDetailRow` is a 76px-label variant of the duplicated label/value row pattern — fold into `LabelValueRow` if generalizing. See the Shared Widget Catalog in [../../../CLAUDE.md](../../../CLAUDE.md).

## Entry grant field selection

`GrantDetailRow.maxLines` defaults to one, preserving existing Grant cards.
Passing null allows full wrapping for the sharing receipt's security explanation
in Inbox; its existing label column, typography and colors remain unchanged.

Grant Entry scopes retain `fieldSelectionMode` and `selectedFieldIds` separately from currently delivered `fieldIds`. Missing metadata keeps the existing field list.
