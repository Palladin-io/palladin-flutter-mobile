# approval

Zero-knowledge grant approval/denial — the crypto-sensitive heart of access control.

- **Cubits:** `PendingGrantsCubit`, `GrantApprovalCubit`, `GrantAccessCubit`, `RegrantCubit`.
- **Pages:** none — **sheets only**, presented over other features.
- **Widgets:** `ApproveGrantSheet`, `DenyGrantSheet`, `GrantAccessSheet`, `GrantLimitSelector`, `GrantMethodsSelector`, `RegrantSheet`.
- **Layering:** full data / domain / presentation split. `ApprovalRepositoryImpl` opens the canonical MemberSecret with the process-memory `VaultSessionStore`, projects the exact authorized field scope, and delegates protocol-v2 envelope sealing to `EntryV2CryptoService`. Agent recipient key versions are authenticated in AAD; secret buffers are wiped in `finally`.
- **Type-specific creation:** GRANULAR creation posts one revision-bound Entry envelope to the dedicated Entry endpoint. FULL creation opens the process-memory VK, seals it once to the current Agent X25519 identity as `AgentWrappedVaultKey`, and posts it to the dedicated FULL endpoint. The flows do not branch one generic request by a type flag and FULL remains O(1) in Vault size.
- **Pending-list refresh:** shell startup, Home, lifecycle resume, push, and an
  open Inbox share the Cubit's current in-flight list operation. This keeps the
  badge live without issuing overlapping `GET /api/dashboard/pending-grants`
  requests or replacing a visible list with a second loading transition. A
  push/resume invalidation or an Inbox action received during that operation
  queues at most one trailing quiet refresh, and callers that must resolve the
  new grant await that trailing request.

### Protocol-2 approval review

- Pending/push state is structural and ciphertext-only. Opening the approval sheet copies the unlocked Member key, fetches the current request and canonical Entry, resolves exactly one current authenticated Agent provisioning identity, verifies the encrypted-reason signature with the grant's `agentSigningKey` publication (missing publication or failed verification refuses with `agentSignatureUnverified`; see `docs/architecture/signature-suite.md`) and frozen AAD, then decrypts the required reason locally. Plaintext review state is factory-scoped and cleared on lock/background/dispose/error/conflict.
- The pending-grant boundary parses the backend's canonical nested `EncryptedReasonEnvelopeContract`, including named JSON enums, so valid current requests are not misreported as unavailable. The ReasonDEK wrapper must match the parent scope and key binding exactly and target the Vault Message X25519 key; malformed or legacy envelopes fail closed during review, while the structural pending row remains visible. The list decoder never authenticates the reason or turns a missing reason into a missing request.
- Approval may narrow or widen the requested methods (the backend owns which methods an Entry's delivery policy admits); in the MVP it always seals every currently present and grantable Entry field from the authenticated `AgentVisibilityPolicy`; fields marked `never`, Discovery-only fields, fields outside the closed `palladin.grant-payload.v3` registry, and authorized optional fields whose value is absent remain excluded, and the UI has no per-field selector. Review and submission derive this exact field set through the same projector. It binds the grant to the reviewed Entry revision and selected expiry/use policy, preserving the same microsecond-precision expiry in both the request and authenticated AAD, and creates a fresh GrantDEK sealed to the current Agent X25519 key. Async key opening completes before temporary ciphertext/signature buffers are wiped. Canonical Entry envelopes authenticate the field-set commitment alongside delivery policy, methods and revisions. The separate legacy frozen Grant AAD profile carries `FieldIds` structurally without that binding; both producers derive the list from completed plaintext. This payload-version migration changes neither envelope profile. Built-in notes use entry-type namespaces, Description remains Discovery-only, the disabled Credit Card preview cannot produce a GrantPayload, standard Entry TOTP grants carry the V2 source encrypted only to the approved native runtime, which derives `{code, expiresIn}` at operation time, and Script source/refs are runtime-only.
- Key/Credential granular grants preserve the owner-selected method mask. Credit Card uses `InjectOnly`. A passkey, a bank account and an unknown Entry type are refused before any key is opened (`requireGrantableEntryType`). Script direct access is a distinct, durable `ScriptExecution` grant with a fixed `Exec` method: one grant and one Agent-sealed package contain the Script source plus every current same-Vault referenced MemberSecret needed to resolve its environment. Four references still create one grant POST, never N+1 grants. FULL+Exec carries one Vault-key wrapper and automatically covers every Script without per-Script package material.
- `ScriptExecutionPackageService` uses protocol purpose `scriptExecutionDek = 6`, authenticates the stable grant id, Agent access epoch/key version, Script revision, package revision, manifest digest and structural scopes, and wipes plaintext package buffers. A Script or referenced Entry edit rebuilds every affected direct package with the same grant id and `packageRevision + 1`; the backend commits the Entry revision and all package replacements atomically.

### Production GrantPayload boundary

- Granular approval and active-grant refresh emit the canonical JSON object `{"schema":"palladin.grant-payload.v3","entryType":...,"fields":[...]}` (v3 = v2 plus custom field labels), projected by the shared core (`plaintextProject('grantPayloadV3')`). Fields are unique and sorted by their canonical production `id`; a built-in field contains exactly `id`, `kind`, `mode`, and `value`, and a custom field also carries the Member's `label` (NFC, 1–128 UTF-16 units; the core normalizes a decomposed label to NFC) so the Agent can select it by name. A label is never an identifier or authorization evidence. A malformed label fails before encryption because the Agent runtime would reject it.
- Built-ins are mapped once by `AgentVisibilityProjector`; custom IDs use `custom:{uuid}`. Description remains Discovery-only and never enters GrantPayload. Script references always leave the projector with `env`, `vaultId`, `entryId`, and canonical `fieldId`; an older blob that omits `vaultId` is normalized to the Script Entry's current Vault.
- Initial approval, re-grant, and active-envelope refresh all call the same projector and derive their submitted field list from the completed payload. The public synthetic V2 and V3 registries and vectors are pinned in `test/fixtures/grant-payload/v2/` and `v3/` and consumed by exact-byte tests shared with React and Rust. The separate Script reference package retains V1 and derived codes; it must never copy the source into a V1 field.
- Delivery channels are shown by where the secret goes, safest first: Palladin extension (`Inject`), Script (`Exec`), Hermes, Playwright, Direct (`Get`; after the field an amber triangle toggles its initially collapsed warning, as does the full-trust warning after the grant-access picker). Protocol ids and bits are unchanged; `kGrantMethodsDisplayOrder` is UI order, enum order is serialization order. "All" selects an explicit channel set: every channel for a proactive grant, exactly the requested channels in an approval (whose summary always lists the names). In an approval every channel stays selectable, so the approver may narrow or widen the request; requested ones carry a badge. A "Delivery" info icon explains the ordering. Hermes is bit 16 and Playwright bit 32; bit 8 is the MCP `Call` method of FULL grants, which the parser skips like any unknown token and never shows as a channel. A grant approving Hermes or Playwright seals `palladin.grant-payload.v5` (`buildGrantEnvelope` version 5, crypto 0.25.0); every other grant keeps v3. Like every grant it carries all shareable fields; the core refuses Hermes or Playwright for an Entry other than a Key or Credential with a URL.
- `Get`, `Exec`, and `Inject` are owner-selected grant permissions, independent of the encrypted Entry type. Every type preserves the selected method mask unchanged and binds its Entry type's delivery policy (`EntryType.deliveryPolicyCode`), the same value the Entry update request carries. Refreshing an Entry follows its retained field selection: `all` includes every currently populated shareable field, including later additions; `selected` intersects the retained allowlist with current policy. Missing mode preserves the existing delivered `FieldIds`. Empty current scope remains invalid. Methods and lifecycle limits remain unchanged.
- Approval and active-grant refresh on Entry edit/restore seal only through `EntryV2CryptoService.sealGrant`, to the suite in the grant response's `agentKeySuiteId` (the Agent's published key). A missing or read-only suite fails the whole operation with `KeyMigrationPendingException`; no grant is skipped and nothing falls back to a classical sealed box. `wrappedGrantDek` is a key-wrapper/v1 descriptor that omits absent fields.
- The repository refetches the request and Entry revision before submit. A `409` is a dedicated conflict: decrypted review state is wiped and the user must explicitly fetch and review again; there is no silent retry. Denial has no reason field or request body and never decrypts or transmits secret material.

**Cross-feature deps:** `auth` (private key), `grants` (domain entities). Its sheets are invoked from `vault`, `agents`, and `notifications`.

**⚠ Architecture smell:** every sheet inlines the 36×4 drag handle → extract `SheetDragHandle` (see the Shared Widget Catalog in [../../../CLAUDE.md](../../../CLAUDE.md)). Use `SheetActionButtons` for the footer.

## Entry grant field selection

Every grant the app creates, approves or re-grants sends `fieldSelectionMode: all` (product decision 2026-12-19): Agents always receive every shareable field, and an Entry edit refreshes `all` grants with fields added later, including new custom fields. The app has no field picker; a `selected` scope created elsewhere is still refreshed as retained.

### Renewable TOTP grants

Standard create, approval, re-grant and active Entry refresh explicitly use
`AgentVisibilityProjector.grantPayloadV3` (V2 sources plus custom labels).
Every refresh writes V3, including non-TOTP grants, so an ordinary edit cannot
downgrade a grant created by another V3 producer. Agent runtimes older than the
V3 consumer cannot open V3 grants and must be updated first. Existing grants become renewable only after an authorized unlocked
Member refresh; a runtime update alone cannot recover a source from an old code.

`GrantTotpSource` converts Member maps/legacy otpauth URIs to the closed public
source contract (`source`, `secret`, `algorithm`, `digits`, `period`). Labels are
omitted, unknown algorithms and invalid parameters are rejected, and canonical
Base32 must decode to at least 80 bits (16 characters). That is below the RFC 4226
128-bit recommendation, but the issuing service chose the seed and the Agent
receives only derived codes, never the source. Shorter imported seeds cannot be
padded or silently downgraded. Existing `never`, all/selected selection, stable field IDs,
methods, expiry, usage limits and recipient bindings remain unchanged.

The source is encrypted inside the existing authenticated Grant envelope, not
returned through API metadata, Discovery, Get, Exec environment or injected DOM.
V2-aware native consumers derive fresh codes for those operations and redact
whole-Entry Get. Mobile stores no extra plaintext or key material. Script
reference packages are a separate V1 contract: their byte projection derives a
code and excludes the source. Renewable Script references require an explicit
future package-producer migration, not a global helper version replacement.

- The grant approval sheet does not show the Agent's key protection (product decision 2026-12-19); it stays in Agent details and Agent approval.

## Recipient key suites

Every key sealed to an Agent (Grant DEK, FULL Vault key, Script package DEK,
Discovery key) uses the suite of the Agent's published encryption key
(`keySuiteId` on the Agent and Discovery rows, `agentKeySuiteId` on grants),
never configuration or an envelope field. The suite is bound into the Grant
AAD and signed into the Script package (`wrapperSuiteId`). A key still on the
read-only `palladin-x25519-sealed-box-v1` suite fails with
`KeyMigrationPendingException`, shown as `ApprovalErrorKind.keyMigrationPending`.

Vault Agent message keys are X-Wing (`palladin-xwing-v1`). An encrypted reason
opens only when the X-Wing fingerprint of the VK-protected message private key
matches the reason's recipient fingerprint; anything else fails.
