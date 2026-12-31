# audit

Audit log viewer — a global page plus tabs embedded in vault/entry detail.

## Entry sharing activity (CVT-644, feature branch)

The shared renderer, legend and Vault/Entry filters include eight `entry-share.*`
events: created/protection-changed use info, delivered/confirmed success,
expired/ended neutral, and revoked/source-access-removed danger. All use existing
`AppColors` tokens and localized EN/PL labels and sentences. The external-recipient
actor (wire ordinal 4 or `externalRecipient`) always renders as external, never
as a locally resolved member or Agent. Delivery and confirmation remain distinct;
confirmation explicitly does not prove human reading. Sharing sentences wrap
without ellipsis; expanded `shareId` uses a localized label and prefix/suffix.
Local formatter/widget tests cover both locales, including 320px/150% rendering;
actual backend/device acceptance remains pending.

- **Cubits:** `AuditLogCubit`, `EntryLogsCubit`.
- **Pages:** `GlobalAuditLogPage` (reached under `/settings/audit`; the drawer
  item and route require `AuditView`).
- **Widgets:** `AuditLogRow`, `AuditLogContent` (reusable — consumed by both `GlobalAuditLogPage` and vault's `VaultAuditLogTab`), `AuditLegendSheet`, `AuditLogFilterSheet`, `EntryLogsTab`, `VaultAuditLogTab`.
- **Presentation resolver:** `AuditPresentationResolver` is shared by the full
  audit surfaces and Home `Recent Activity`; it resolves agent, Vault, Entry,
  and member names and identity icons only from unlocked local organization
  state. `resolveReasons` opens the Agent request reason for
  `credential.accessed`, `grant.requested`, `grant.approved` and
  `grant.denied` rows through `GrantsRepository.withPresentationReads`, the
  same client-side decryption the Inbox uses. A reason is shown only when the
  separately fetched grant agrees with the row's `grantId`, Vault and Agent,
  and its own scope decides the Entry binding (FULL: no Entry; granular: the
  row's Entry; a row `grantType` must not contradict it). Plaintext stays in
  memory and is never logged or sent to the backend. Entry Logs uses the same
  reasons; its chips keep the generic Agent/Entry/Vault glyphs.
- **MCP call details:** `mcp.tool-called|-failed|-denied` rows may carry the
  Agent-sealed `encryptedDetails` envelope (tool + arguments, CVT-865).
  `resolveMcpCallDetails` delegates to `McpCallDetailsOpener`
  (`data/services/`), which opens it with the core `mcpOpenCallDetails`. The
  expected organization comes from the Member key, Vault/Entry/Agent/`grantId`/
  `eventId`/`toolRef` from the audit row, and the Agent signing key from the
  separately fetched grant, which must name the row's grant, Vault and Agent;
  nothing is taken from the envelope. Any failure renders "Details
  unavailable", never plaintext. The row's tool name is the verified name, else
  the shortened `toolRef`. Opened details live only in the mounted audit
  view's memory, like decrypted reasons; an opening that overlaps a Member key
  session change is discarded. They are never logged or persisted.
- **Layering:** full data / domain / presentation split. Note `audit_log_format.dart` and `audit_filters.dart` sit directly under `presentation/`, not `presentation/widgets/`.
- **Colors:** event colors follow the canonical Audit Log taxonomy — see the "Audit Log colors" rule in `CLAUDE.md`. Never hardcode hex; map roles to `AppColors`.
- **Entry Logs:** fetches lazily only when the Entry Detail Logs tab
  becomes active. Every cursor page is server-filtered by opaque `vaultId +
  entryId` (organization scope comes from the authenticated Vault membership),
  scope-validated on receipt, and capped at 500 structural rows. Entry, Vault,
  and actor presentation resolves from unlocked local MemberIndex/Vault/Agent
  state with `prefix…suffix` fallbacks. Legacy backend names, reasons, and
  metadata are discarded before rows reach presentation; local search never
  becomes an API query and never indexes Entry secret content. Org and Vault
  rows also expose the Entry's current MemberIndex login (memory only) in the
  expanded detail as "Current login": the local index has no timestamp, so it
  is never presented as the login used when the event happened.
- **Global Audit Log:** resolves only identifiers present in each
  fetched page through the current organization’s Agent/Vault directories and
  each accessible Vault’s local MemberIndex/Member directory. Resolution maps
  are retained only alongside the bounded 2,000-row feed; repeated cursors and
  duplicate rows terminate safely. Server-supplied names, reasons, and metadata
  are ignored, cross-organization Vault ids remain unresolved, and search plus
  structural filters are strictly local after fetch.
- **Home Recent Activity:** uses the same org-scoped presentation resolver as
  Global Audit Log and refreshes the already-fetched six-row feed whenever the
  relevant MemberIndex publishes a completed runtime-index update. That update
  uses the resolver's Entry-only path: it does not refetch Agents or Vault
  members when only local Entry labels may have changed.

**Cross-feature deps:** embedded by `vault` (Logs tab). Filter/legend sheets inline the drag handle → extract `SheetDragHandle`.

Unknown actor values render as unknown rather than being attributed to System.
Ordinary audit metadata remains displayable without response enum validation;
local identity resolution and removal of server-supplied sensitive presentation
remain unchanged.

`AuditLogList` owns the shared card surface around the feed. Its sliver constructor
keeps full Global/Vault/Entry feeds lazy; Home uses the regular constructor for
its bounded recent feed. Rows have no individual card or icon tile; date, event
and chips share one content column with separators only between rows.

The metadata row anchors relative time at the trailing edge, measures shared
StatusBadge typography with the current text scale, and displays the ordered
chips that fit. +N expands only the remaining chips; exact date stays in a tooltip.
Chip order: event, agent, account, user/system, member, Entry, login, Vault,
whole-vault scope, method, API key, role, export, then Reason and MCP Call
details last; both fold into +N like any other chip and expand in place,
collapsed by default. Call details show the tool and arguments as plain
monospace text (bidi-isolated) with a "Truncated" note when the runtime
shortened them. Only the event chip carries the taxonomy colour;
every other chip has neutral text. Agent, Entry and Vault chips show the
resource's own 14dp mark (`framed: false` AgentAvatar/EntryListIcon/VaultIcon,
falling back to the generic glyph), and every chip divides its icon from the
label with a full-height `StatusBadge.separated` line. The reason opens as a
neutral ActionZone ("Details | Access reason"), reused in the details sheet,
which sizes to its content up to 85% of the screen; details add login, IP
address and host when present. Sentences use the web panel wording with every
name bold; full grants name the whole vault and failed sign-ins name the
target account (local name, else shortened targetUserId). System events that
carry an agentId keep System as the actor and show the agent as a separate chip.

Sentences are short (owner decision, CVT-762): resource actions read actor →
action → object, and grant decisions read Entry → Agent ("GitHub approved for
Claude Code"). The approver is not repeated in the sentence; it is the Who chip
and the first field of the details sheet. Rows show one line, and tapping opens an AppSheetFrame sheet (with its header divider)
with the full
localized sentence, exact date and metadata. Chip expansion remains independent.

Agent Details uses AuditLogContent/AuditLogList with an immutable server-side agentId scope on AuditLogCubit, retained for pagination. It reads `GET api/agents/{id}/audit-logs`, which the backend opens to the owner, guardians and Agent administrators without AuditView; the organization feed stays AuditView-only. It replaces the separate lifecycle-date timeline. The offline preview uses the same feed with its local audit adapter.

When the client-side filter or search matches nothing on the loaded pages, AuditLogContent keeps requesting the next page until a match, the last page or the cubit's page bound; an empty screen is never mistaken for the end of the feed.

AuditLogCubit fences fetch, name resolution and pagination completions by its
load generation and closed state, so leaving Agent Logs cannot publish stale
results or emit into a disposed tab.
