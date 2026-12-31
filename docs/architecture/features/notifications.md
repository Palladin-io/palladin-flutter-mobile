# notifications

Inbox (notification center) + preferences + push/real-time transport.

Android background FCM and foreground/local banners explicitly use
`@drawable/ic_notification`: the approved shield's white alpha silhouette with
transparent margins and hex border. The full-color/adaptive launcher icon is
never the small-icon fallback. The manifest reference also keeps the drawable
reachable for Android resource shrinking. Local initialization and each banner
select the same resource; Android controls its displayed tint.

## Entry sharing receipts (CVT-644, feature branch)

`entry_share_received` has localized EN/PL title, filter, subtitle and receipt
details. It uses the existing card and success token, not an Agent avatar or
approval actions. Source Entry/Vault labels come only from the existing unlocked
local resolver; forged presentation/deep links are ignored and lock redacts
labels and destination ids. The card shows Entry, Login, Vault and Received;
the subtitle only says that the copy was displayed in the recipient's app.

The backend creates this sender-only Inbox item after the first confirmed receipt
only when selected by the sender. This adds no push, SignalR or email channel;
audit remains unconditional. The localized `View sharing` footer opens the
existing Entry Detail page directly on Sharing, not on the secret Details tab.
Local presentation tests do not prove live delivery or device acceptance.

### Receipt navigation

Only the allowlisted receipt type and structural Vault/Entry ids select the
destination; supplied URLs and presentation labels are never used. The current
verified, unlocked account must have VaultManage and the Vault in its loaded
list. `NotificationSharingEntryResolver` uses the existing
`MemberEntryListLoader`, so an unopened Vault is synchronized through the normal
encrypted Member path rather than incorrectly treated as absent. It maps only
an exact, unambiguous, readable active/archived local MemberIndex row. Missing,
deleted, corrupt or unavailable entries produce a localized generic message.

Independent Member authority is checked before and after loading. Pending work
cannot navigate after account, organization/membership generation, key session,
Inbox generation, Vault-list snapshot, foreground or current-route changes.
The resolver owns no new crypto or persistent cache. Sharing retains its own
authoritative API access check. Existing Entry Detail callers still start on
Details. Tests cover mounted EN/PL Inbox-to-tab navigation without initializing
the secret editor, substituted Member loading and delayed security transitions;
these are not real backend/device delivery tests.

## Card properties (CVT-984)

Every card shows exactly four one-line properties, defined per type in
`notificationRows` and shared with the web panel and the extension. Names only:
an unresolved value is "—" (or "Unknown agent"), never an id. Labels fit the
76 px column in EN and PL (measured in Inter by `notification_card_test`); the
column grows with the text scale. A cut value shows its full text on long press.

The Agent name, avatar and Agent row open the Agent when `AgentsCubit` knows it;
the Entry opens when its label came from the local Member index. The resolver
takes Agent name, icon, type, host, IP and the approver of `agent_*` rows from
the Agent directory. `submission_approved` / `submission_denied` carry an opaque
`decidedBy`, resolved through the shared member directory with the same single
repair as grant actors.

MCP rows (`mcp_catalog_pending`, `mcp_reconnect_required`, `mcp_reconnected`)
show only what the local index knows; the catalog change itself is reviewed on
the web panel. The hub payload (`ReceiveNotification(type, payload)`) carries
`category`, `subjectId` and `occurredAt` at its top level; `titleKey` and
`metadata` are never read from it.

## Agent submissions

`submission_pending` rows are resolved and decided by the submissions feature;
see [submissions.md](submissions.md). Review / Deny act on pending rows,
Restore on denied ones still in the trash. A decided submission stays in
History as `submission_approved` or `submission_denied`; approved opens its Entry. A decision collapses the card and badge locally with
`markResolvedLocally`; the authoritative refresh follows.

## Foreground repair and session fencing

Initial Inbox loads and pagination results publish their sanitized structural rows
before optional presentation hydration. Existing localized generic Entry labels
and empty-value placeholders remain until local metadata is ready; server names,
reason text and deep links never become interim presentation. Up to four rows
resolve concurrently, with grant reads keyed by Vault/grant within that resolution. Ready rows publish
independently, including Entry/reason/actor fields before the Agent-name read
finishes. Agent-name and actor-directory loading run independently and cannot
occupy a row worker. Actor lookup uses four bounded workers and the existing singleton
`OrganizationMemberDirectoryService`, shared with Entry History. Its five-minute
memory-only account/organization snapshot coalesces the minimal current/former
member-directory HTTP read across Vaults and Inbox refreshes. Known actors publish
progressively; missing actor IDs are collected for at most one whole-directory
repair per hydration, never one repair per row. A failed directory fetch preserves
valid-scope warm names without immediately retrying missing IDs; a successful empty
directory may still be repaired. Ready Entry labels and reasons
publish while the directory is pending. Both name paths merge into the latest row
metadata. No new cache or persistent storage is introduced. One hydration shares
only encrypted Vault/discovery read Futures and the existing authenticated
Entry-list load per Vault across distinct grant rows. Grant detail reads stay
bounded and progressive; an unreadable row does not hold up ready rows. Each row
still authenticates its envelope and creates/wipes its own temporary keys.
The repository scope captures the Member-key generation, checks it around
reads/projection and rejects escaped readers. On completion or caller failure,
it waits for in-flight projections before clearing scoped read maps. Hydration merges
metadata only, retaining read/action changes, and checks both session and feed
generation before every publication. Approval still refreshes the pending source
and performs the existing authenticated review in its sheet.

Foreground repair uses the same refresh path before the Inbox has ever opened
and after unlock. A successful structural refresh marks the feed loaded immediately;
new or redacted rows publish ready metadata progressively instead of waiting for
all grants and optional Agent/directory reads. Session/feed generation checks apply
to every incremental publication, retaining concurrent read/action changes.

Quiet refresh keeps the previous same-record presentation visible until freshly
resolved replacements are ready, then publishes the replacement atomically.
It never merges old decrypted reasons or labels into the new payload. Missing,
identity-changed and remotely collapsed records leave the previous snapshot as
soon as the feed arrives; new records publish their sanitized structural rows.
The unread summary publishes at that point, before hydration, so subsequent
single/all-read mutations include new arrivals and retain their updated count.
The matching cursor publishes with the structural page; pagination waits until
that quiet refresh finishes, so appended rows cannot be lost to its replacement.
Vault access removal redacts affected rows immediately.
Lock, reset and newer refresh generations discard late replacement results.
Initial loading and pagination retain progressive hydration and bounded workers.

Controlled delayed-repository tests cover prompt structural publication, bounded
concurrency, duplicate reads, read mutations and stale hydration after lock,
reset or a newer refresh. They establish ordering, not Android device timings.

`PalladinApp` owns `NotificationForegroundRepair`. It refreshes immediately when
foreground account/Vault context becomes ready, then every 30 seconds. Only a
verified, onboarded, unlocked account with a loaded Vault list can repair. The
existing Member session authority independently supplies account/organization;
late authority after auth, Vault, lifecycle or disposal changes cannot start a
request. One repair per generation may run at a time. Background/lock/disposal
cancel the timer and redact local presentation; account replacement resets the
Inbox. This is bounded repair of the durable Inbox, not a new delivery channel.

`NotificationCenterCubit` fences awaited feed, summary, pagination and local-name
resolution with a session generation. Newer first-page and summary requests win;
old pagination cannot append to a replaced feed. Read mutation failures never
restore another session or overwrite a newer feed. An ambiguous failed read is
reconciled by the next authoritative refresh. Same-context configuration is a
no-op, so it does not cancel an unrelated read action. Inbox bootstrap also checks
the current auth/Vault snapshot and foreground state after asynchronous token
reads and before continuing. Tests use delayed repositories, real local-label
resolution with a substituted index, and a controlled timer; device/backend
acceptance remains required.

- **Cubits:** `NotificationCenterCubit`, `NotificationPreferencesCubit`, `PushNavigationCubit`.
- **Push tap:** `PushNavigationCubit` keeps the tapped structural message until the session is unlocked (`sessionReady`), then resolves it against the authenticated Inbox and opens `/inbox?focus=<id>`. A lock keeps the tap so unlocking continues to it; sign-out drops it. Without this, the unlock redirect sent a cold-start or locked tap to Home.
- **Pages:** `NotificationCenterPage` (segment: All / Todo / History), `NotificationPreferencesPage`, `InboxGrantsPage`.
- **Preferences:** per-type Inbox / Live / Push rows plus one account-level `showAgentNameInPush` row (CVT-780) in the Push column. GET/PUT `/api/notifications/preferences` carry the flag next to `items`; a missing flag means on. The flag is sent alone with empty `items`, and per-type updates omit it so the server keeps the stored value. Its optimistic rollback touches only the flag.
- **Widgets:** `NotificationCard`.
- **Transport (data layer):** `NotificationSignalRService` (in-app real-time via `/hubs/notifications`) + `PushNotificationService` (FCM/APNs background). SignalR has no OS notification → must call `showLocalNotification` manually.
- **Layering:** full data / domain / presentation split.

## Generic push and zero-knowledge resolution

- FCM/APNs data accepts exactly `type`, `category`, `subjectId`, and
  `occurredAt`; resource ids, rendered copy, and deep links are rejected.
- Future category strings still trigger the authoritative Inbox refresh; they
  do not gain an action or a deep link merely by being accepted.
- Foreground/background duplicates use a bounded, session-memory composite
  key. Nothing from the filter is persisted.
- A tap performs a bounded cursor-based Inbox re-fetch and navigates only when
  the active account's authoritative item matches the structural event.
- Vault and Entry labels resolve only after confirmed unlock from the active
  Vault list and exact Vault-scoped `MemberIndexReader`. Missing, deleted,
  corrupt, forged, and cross-account references remain generic.
- Card routes use an allowlisted type plus authoritative Inbox metadata.
  `actionDeepLink` from transport or Inbox metadata is never trusted.
- View Access uses the explicit grant type, enriched from the existing Grant
  detail read for historical items: FULL opens Vault detail on Agents; GRANULAR
  and ScriptExecution open the exact Entry detail on Agents. Entry navigation resolves the
  current revision and key version from the unlocked, Vault-scoped MemberIndex
  at tap time after waiting for in-flight Vault synchronization, then rechecks
  the same unlocked account/key session before `EntryDetailPage.push`, retaining
  Inbox on back. A failed sync cannot fall back to the previous index head.
  Optional label resolution isolates sync failures per notification: the item
  stays generic and unrelated Inbox items remain visible, without reading a
  stale index as a fallback.
  Missing, deleted or corrupt Entries show the existing unavailable message;
  they never fall back to the Vault's Entries list. Credential-stale links use
  the same Entry path, starting on Details. Unknown grant types have no navigation action.
- Notification logs omit payloads, resource identifiers, and raw exceptions.
- Pending and historical Grant notifications resolve `Reason` from the
  authoritative grant's encrypted envelope and `By` from its actor id plus the
  organization member directory. The resolver supplies its expected account and
  organization; the directory binds its cache to the authenticated token subject
  and organization and fences awaited results against identity/generation changes.
  Notification metadata never carries plaintext or
  ciphertext reason, and server-supplied presentation names/free text are
  discarded. The singleton Inbox state keeps decrypted reason only in memory
  and redacts it with locally resolved names whenever the Vault session locks.
- After a confirmed inline action succeeds, the singleton Inbox keeps the
  resolved notification id in session memory so an eventually consistent feed
  or summary response cannot reopen the To-do card or badge. Logout clears this
  guard; a later request uses a new notification id. A missing id retires the
  counter guard only after a complete cursor traversal, and a summary fetched
  alongside the converged feed still uses the guard for that paired response.
  Each summary request snapshots the guard before its asynchronous fetch so an
  older overlapping response cannot restore a badge cleared by a newer feed.

**Cross-feature deps (heavy):** `agents` (`AgentAvatar`, `ApproveAgentSheet`, `DeactivateAgentSheet`), `grants` (`GrantDetailRow`), `approval` (`ApproveGrantSheet`, `DenyGrantSheet`).

**⚠ Architecture smell:** `_EmptyCard` duplicates the empty-card pattern → extract `ListEmptyCard` (shared with agents + api_keys). See the Shared Widget Catalog in [../../../CLAUDE.md](../../../CLAUDE.md).

Approved/expired Entry-scoped grant cards offer View Entry and open Details;
FULL grants retain the Vault access destination. The authoritative grantType and
exact Vault/Entry identifiers remain required by the existing safe resolver.

### Local account label in access requests

The fourth access-request property is Username. NotificationPresentationResolver
resolves it alongside the Entry label from the exact Vault/Entry in the unlocked
Member index. It strips any transport-supplied entryUsername first and removes
the enriched value on lock. No extra body decrypt, backend field or persistent
plaintext cache is introduced; missing usernames use the standard placeholder.
