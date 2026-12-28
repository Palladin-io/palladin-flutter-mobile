# agents

Agent lifecycle: add (browser pairing), approve pending agents, deactivate, reactivate, edit.

- **Cubits:** `AgentsCubit`; `AgentPairingCubit` (one pairing approval).
- **Pages:** `AgentsPage` (responsive split view at a 720px breakpoint), `AgentDetailPage`.
- **Widgets:** `AgentCard`, `AgentAvatar`, `AgentStatusBadge`, `AgentDetailBody`, `AgentEditForm`, `ApproveAgentSheet`, `DeactivateAgentSheet`, `AddAgentSheet`, `AgentPairingSheet`, `AgentIconPicker` (preset grid + icon browser) and `AgentTypeAutocomplete` (type combobox; both shared by the two approval sheets), `AgentMetadataCard`/`AgentMetadataRow`/`AgentKeyProtectionRow` (read-only metadata shared by details and pairing).
- **Layering:** full data / domain / presentation split.
- **Refresh ownership:** `AgentsCubit` is the single in-memory source for list
  presentation and audit name resolution. Initial load, lifecycle refresh,
  push refresh, and audit resolution share one in-flight list operation; audit
  falls back to the repository only when no Cubit is supplied. Ordinary
  concurrent consumers still share that operation, while a push/resume
  invalidation received during it queues at most one trailing quiet refresh so
  a response snapshotted before the event cannot leave the list stale.
- **Exports:** `AgentAvatar` is reused by `grants` and `notifications`; it renders glyph keys and uploaded `public-asset:` icons (fetched only from the configured API via `PublicAssetImage`) and shows the initials avatar for any raw `https`/`http`/`file` URL. Precedence, colours and the neutral 1.5dp-border style match web and the browser extension (CVT-757); `AgentStatusBadge` and `ApiKeyStatusBadge` compose the shared `StatusBadge`; feature wrappers own localized labels and semantic colors.

**Cross-feature deps:** consumed by `grants`, `notifications` (which reuse `AgentAvatar` + the approve/deactivate sheets).


Agent Details defaults to shared read-only EntryFieldRow presentation. Status sits beside the identity; an Edit FAB opens the existing form on a root Navigator route above bottom navigation, with a pinned Save footer. Successful Save returns to Details. Active-agent deactivation uses CompactDangerZone and retains the existing confirmation flow.

The root editor observes current AuthBloc permissions and the current Agent record,
so loss of manage permission or deactivation disables editing immediately.
AgentsCubit.updateAgent returns the operation outcome; a transient error being
acknowledged by the underlying page cannot turn a failed save into success.
Its AppActionFooter owns the bottom safe-area inset, matching Add/Edit Entry.

- Agent details show `keyProtection` (Hardened/Convenience) declared at pairing via `AgentKeyProtectionHint`; a tap explains the level and that it depends on the Agent's system. Unknown values are ignored.
- Agent approval (`ApproveAgentSheet`) opens with `AgentApprovalSummary` (identity card, then last-seen host, IP and public key when the Agent is loaded) and shows `AgentKeyProtectionInfo` (an `InfoZone`) for the Agent's own declared level only.
- Both approval sheets end with the shared `SheetActionButtons` footer: equal-width Cancel/Reject and Connect, text only.

## Browser pairing (Add Agent)

- **Add Agent** (Agents FAB, shown when `Permissions.canPairAgent`: Agent
  management or administration; choosing an existing API key also needs
  ReadApiKey) builds the same non-secret message as the web
  panel: `palladin pair-agent --id <profile> [--host <origin>] --setup-descriptor
  <descriptor>`. `--host` is omitted for `https://api.palladin.io`; local
  `localhost`/`10.0.2.2` become `127.0.0.1`. `AgentPairingMetadata` ports the web
  `pairing-metadata.ts` byte-for-byte; `agent_pairing_metadata_test.dart` holds
  vectors generated from the web implementation. Copy and native Share only.
- **Approval** is opened by `https://<web origin>/agent-pairing/<uuid>` (the
  sharing web origin). `DeepLinkService` maps only that exact origin and path
  (no query/fragment/user info) to `/agent-pairing/<uuid>`; the route checks
  `canPairAgent`, validates the UUID and redirects to `/agents?pairing=<uuid>`,
  where `AgentsPage` opens `AgentPairingSheet`. A link received while restoring,
  signed out or locked is kept in memory (`PendingLinkRoute`, 15 min, single use)
  and resumes after login/unlock.
- `AgentPairingRepository` keeps separate claim/claim-for-new-key and
  approve/approve-with-new-key methods (ReadApiKey vs WriteApiKey) and validates
  the pairing UUID before interpolating it into a request path. Members without
  ReadApiKey use the new-key-only claim. A missing runtime name reserves a
  suggested friendly name first (409 retries the next one).
- The sheet opens with `AgentApprovalSummary` (identity card, then read-only
  host, IP, public-key hint (backend `prefix…suffix`), expiry and key-protection
  rows), then the editable inputs: display name, Agent type (shared
  `AgentTypeAutocomplete`, a thin adapter over `AppAutocompleteField`, defaulting to the
  runtime-declared type), API key choice, then the icon picker. Its first tile
  is the default initials `AgentAvatar` for the current name (web parity); while
  it is selected no `iconKey` is sent. Presets stay selectable in their own
  colour (approve persists no colour, as on web, so the icon browser is
  icon-only); there is no custom upload because no Agent id exists yet. `AgentKeyProtectionInfo` comes last. The action footer stays pinned. A 404 from reserve, approve or reject before the deadline (completed elsewhere) ends the flow as unavailable, like a 404 on claim. The optional
  `type` is sent with either approve request only when it is non-empty and
  differs from the declared type (null keeps the declared type). Expiry, 404 and terminal results replace the form. After
  approval the Agents list refreshes and Agent details open.
- **Agent type display:** the card and details show a built-in type's localized
  label (`agentTypeLabel`) and any custom, runtime-declared type verbatim, like
  the web panel; "Unknown" appears only when the type is unset.
- **Discovery provisioning:** right after approval (the Approve action stays
  busy) and after every unlock / foreground repair, `AgentDiscoveryReconciler`
  (vault feature) provisions every pending Agent in every Vault, so a
  phone-approved Agent can search the Vault index immediately. A failure never
  undoes the approval; the next unlocked pass retries. See
  `docs/architecture/features/vault.md` → Agent Discovery provisioning.
- **Platforms:** Android `MainActivity` has an `autoVerify` filter for
  `/agent-pairing/` on `PALLADIN_SHARING_HOST`; Entry-share links keep their
  dedicated activity. On iOS, `AgentPairingLinkPolicy` lets only exact pairing
  universal links bypass the Entry-share native ingress and reach `app_links`.
  The web host must list `/agent-pairing/*` in its AASA and assetlinks.

## Agent guardians (CVT-940)

Every Agent has an owner and optional guardians; each of them chooses which of
their own Vaults the Agent sees. `domain/agent_guardians.dart` is the boundary
the screens use. Production registers `RemoteAgentGuardians` in `app.dart`
(it follows the app's `AuthBloc`); the offline preview registers the fixtures
in `design/mobile/guardians_adapters.dart`.

- **Data:** `AgentGuardianshipRepository` (guardianship, show/hide Vault,
  guardians, hand-over vs. reassignment as separate methods, guardian
  candidates, a Vault's `agent-visibility`, member-removal preflight and
  removal with `agentOwnerReassignments`). Every change has a read-only
  preview (`RevocationPreview`) shown before confirmation. `hiddenVaultIds`
  keeps adding guardians, hand-over and pairing approval atomic.
- **RemoteAgentGuardians** caches guardianship per Agent and drops it whenever
  the Agents list refreshes. Lists use `listed()` (Agent summary only); an
  opened Agent uses `of()`, which loads its Vaults. Vault names come from the
  unlocked Vault list, revoked Entry names from the local Member index (only
  the caller's Vaults; other Vaults are counted) and person names from the
  member directory. After a change it reports the caller's Vaults the Agent
  stopped seeing, for rotation advice.
- **Lists:** `GET api/agents` uses `scope=all` with Agent administration and
  `scope=mine` otherwise.
- **UI** in `presentation/guardians/`: `GuardiansSection` (Guardians tab),
  `AgentVaultsTab` (Visible Vaults tab), `ApprovalOwnershipCard` (both approval
  sheets), `RemoveMemberSheet` (Team and Vault members), `MemberAgentsTab`
  (Agents tab of a Team member; requires `agentManage`), `VaultAgentsVisibility`
  (Vault settings) and `GuardianFlows` (pickers, visible-Vault confirmation,
  previews, rotation advice). Only an administrator, the owner or a guardian
  opens an Agent (`AgentGuardians.canOpen`).
- **Previews gate changes:** every change with consequences (hiding a Vault,
  removing a guardian, choosing an owner, removing a member) is confirmed only
  against a successful preview of the current choice. A failed or outdated
  preview shows its error and keeps Confirm disabled (`PreviewGatedFooter`).
- **Discovery:** provisioning a Vault the Agent does not see returns 409; the
  reconciler skips it.
