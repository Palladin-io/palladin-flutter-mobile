# mcp

MCP server Entries (`EntryType.mcp`). Protocol: `mcp-access/v1` in
[palladin-protocol](https://github.com/Palladin-io/palladin-protocol).

- **Lists:** a server is an ordinary MemberIndex row, so `EntryListCard` shows its icon (or
  the `dns` glyph), name and host. `EntryType.isGeneric` keeps it out of the shared reveal,
  edit, export, import, share, Script reference and grant flows. AutoFill accepts
  credentials only. With VaultManage the row carries Reconnect or Catalog change from
  `GET api/mcp-servers` (`McpServerStatesCubit`: one request for all rows, fresh for 30 s, cleared
  on lock and account switch, refreshed after the server page closes).
- **Page:** `McpEntryDetailPage`, opened by `EntryDetailPage.push`. `McpServerCubit` follows
  the local index, keeps the server a member sees during a write, and forgets it on lock.
- **Tools:** `McpToolBrowser` is a sliver with lazy rows, because a catalog holds up to 1000
  tools with 8 KB descriptions. The core opens the catalog on its own thread
  (`mcpOpenObjectAsync`, `mcpOpenApprovedCatalogAsync`; never while locked, and a result after a
  lock or account switch is dropped), and a worker isolate decodes and classifies it
  (`McpCryptoService.shownDocuments`). Key handles never leave the UI isolate; other objects
  open synchronously. `McpClassificationSheet` returns the choice; the write names
  the server the sheet was opened from.
- **Catalog changes:** in approval mode a proposal made for the shown catalog opens with the
  catalog (core thread, worker isolate) and shows as added, changed and removed tools above the
  approved catalog. Approving seals exactly the opened proposal as the next catalog and the next
  policy approving its tools; rejecting seals nothing. A change decided meanwhile fails as
  `changed`, so the newer one shows. The Inbox item `mcp_catalog_pending` opens Tools; Reject
  there rejects only the change it names. Both need VaultManage and GrantManage. The sheet of a
  changed or removed tool lists the Agents whose active McpAccess covers its approved
  version; whole-Vault access never covers MCP.
- **Access requests:** a `grant_pending` item whose grant type is `McpAccess` shows Review and
  opens `McpAccessReviewPage` instead of the Entry approval sheet. The core opens the reason and the
  requested scope (Agent's current signing key, Vault message key, bindings from the session and
  the route; purposes are mapped to registry numbers). Approval may only narrow the scope and
  seals the first package as a new decision naming the Agent key approved now; it is refused
  while an ended access waits for the state key rotation. Deny runs the existing deny sheet.
- **Submissions:** a server proposed by an Agent is created by the submissions
  feature from this feature's pieces; see `submissions.md`.
- **Agents:** the shared `ContextGrantsTab` with `mcpVaultId`. `McpGrantScopeSheet` returns the
  new scope; `OrgGrantsCubit.changeMcpScope` passes it on. An `McpAccess` card offers no
  grant-again.
- **Data:** `McpRepositoryImpl` → `McpEntryReader` (which Entry revision may be opened),
  `McpCryptoService` (documents through the shared core), `McpRemoteDatasource`,
  `McpGrantService` (opening and changing grant packages).

## Rules

1. The state, catalog and policy key become core handles in `McpServerMaterial.open` and live
   only inside `McpEntryReader.withServer`. `McpServer` holds no key, token, header value or
   query value.
2. MemberSecrets come from the verified local cache, never from an endpoint, at exactly the
   revision on the screen. A changed revision fails as `McpErrorKind.changed`.
3. `EntryRevisionFloors` keeps the highest revision this device opened per MCP and Key Entry,
   per Palladin origin and account, in its own database outside the account data a sign-out
   deletes, because a server can force a sign-out. It holds only Entry ids and revisions, is
   raised from decrypted index rows and opened secrets, never from a response field, and
   survives lock, restart and sign-out. Without the account id every check fails. The app has
   no flow that removes an account or its local data, so nothing deletes it yet. Below it a server is shown with a warning, and every seal, setting,
   classification, scope change, delete and restore fails as `behind`. Token state, policy
   and catalog revisions may not go back within one session.
4. Expected document revisions come from the response fields beside an envelope and key
   versions from the opened MemberSecret, never from the envelope.
5. `McpSession.requireCurrent` runs right before anything is sent or shown.
6. The stricter of the backend's and the sealed setting applies. A catalog that does not open,
   or is not the approved one, shows no tools.
7. Tool classes and scopes are decided by the core only. `McpTool.includedIn` carries the
   result into widgets.
8. A scope change compares the grant, the server and its Key with what the member saw, then
   seals a fresh package at `packageRevision + 1`. Any difference fails as `changed`; nothing
   is signed again by itself. The Member copy of a scope is sealed with the Vault key, whose
   version comes from the member's own opened key envelope; it names the Agent key the member
   approved and the expiry. Only a member's decision names a scope, inside the seal basis:
   `newDecision` for the first package, `scopeChange` for a change. Every later package passes
   the encrypted copy and the Vault key to the core (`mcpResealAccessPackage`), which opens it
   itself and, outside `scopeChange`, keeps its scope (`openedScope`, `rotatedScope`); the client
   never opens a copy just to pass the scope on, so no client can edit it. A copy of another
   grant fails in the core (`InvalidDescriptor`). The core refuses another Agent key (`recipientChanged`, the message names the Agent and asks to revoke
   first) and expired access (`expired`). A MemberSecret whose OAuth `resource` names another
   server does not open.
9. Outdated packages (`needsRefresh` in `mcp-dependents`) are renewed after an archive restore
   and when the server is opened, once per shown revision, by a member with VaultManage and
   GrantManage, with the scope unchanged. Each reseal passes the encrypted copy to the core, so an
   Agent key no member approved is never sealed: that grant's card asks for a revoke. Expired
   access is left out, and failures stay quiet.
   An MCP grant this device revokes is recorded before the revoke goes out (dropped only after
   a refusal), next to the floors per origin and account; no reseal here includes it. It stays
   until this device's own state key rotation is committed.
10. After a revoke, a member with VaultManage and GrantManage rotates at once
    (`McpStateKeyRotation`): new state and policy keys one version higher in the next
    MemberSecret, the policy and the leased token state under the new keys, and fresh packages
    for every remaining grant, in one `state-key-rotation` commit. Their basis is
    `rotatedScope` with the encrypted copy at the old version and the verified MemberSecret being
    replaced; the core seals only for exactly its next keys (`mcp-keys-changed` otherwise). Lost races retry until this device's own commit; only then
    are the recorded grants removed and the floor raised. Unfinished rotations continue at each
    unlock, a flagged server rotates when such a member opens it, and a failure shows "The
    access could not be fully ended" with Retry. A member with only GrantManage revokes and
    leaves the rotation to the next.
11. Details show the URL with masked query values, and the sign-in host when it is not the
   server's own.
12. Text an Agent or a server supplied (server and tool names, descriptions, header names) is
    shown through `isolatedSuppliedText`: bidi controls removed, the rest isolated.

## Add

"MCP server" in the Add Entry type picker opens `McpAddPage` (`McpAddCubit`, `McpAddRepository`).
The address or pasted `mcpServers`/`servers` config is read locally (`readMcpSource`, the shared
`config-inputs.json` cases); a local address, a config without a remote server and placeholders
have their own messages. A recognised key header skips detection; otherwise the server is asked
without any credential (`McpToolsClient.probe`) and the shared discovery rules
(`McpSignInDiscovery`, `oauth-cases.json`) decide whether OAuth is offered. A server that needs no
sign-in is not saved.

With an API key (typed, pasted, or an existing Key Entry) the tools are listed over Streamable
HTTP in both protocol eras; the core lists and reduces them. A refused key saves nothing and
allows a retry. Save seals the server, a non-discoverable Key Entry for a new key and the first
catalog and policy (`McpNewServerSealer`, shared with submission approval) in one
`POST …/mcp-servers`; the website icon of the host is set automatically.

Requests to the server and to authorization servers use `McpUpstream`: a separate HTTP client
without Palladin credentials, public `https:` addresses only, no redirect with a credential,
timeouts and a byte limit. The key, header values and the address stay in the repository's
memory and are dropped when the page closes or the Vault locks.

OAuth sign-in (RFC 8252): the page shows the authorization server's host first, then
`McpOAuthClient` opens the authorization URL in the external system browser (`url_launcher`,
`LaunchMode.externalApplication`) with PKCE S256, a fresh `state` and `resource`, using the client
metadata document when the server advertises it with `iss`, otherwise a new public DCR
registration. The callback `https://<web host>/oauth/mcp/callback` arrives as a verified App Link;
`DeepLinkService` hands it to `McpOAuthCallbacks`, which holds the one pending `state` in memory,
accepts exactly one matching callback, never routes the link, and ends the wait on lock, cancel or
after 5 minutes. The answer is checked in order: address, `state`, `iss`, result; only then is the
code exchanged. The tokens list the tools and are sealed as the first token state; the account the
provider names is shown and stored. Without a configured web host no sign-in is offered. Untested
on a device so far.

The web panel must list the path in its App Link associations (`build/app-link-associations.mjs`:
`{ '/': '/oauth/mcp/callback' }` in the iOS components) and the client metadata document must
contain `https://<web origin>/oauth/mcp/callback` (`PALLADIN_MCP_MOBILE_REDIRECT`).

## Edit

`McpServerEditPage` (Edit on Details, VaultManage; GrantManage too while Agents have access, which
the backend enforces) changes the name, description and icon of any server, and the address, key
header and Key Entry of a server with an API key, and the address of an OAuth server; either
kind may switch to the other. A new OAuth address or a switch to OAuth needs a sign-in for exactly
that address (`McpEditSignIn`: discovery from the new address, never from the saved entry, then
the system-browser flow of the add page) before Save is enabled; changing the address again needs
another. A website icon follows the address unless the member chose a glyph, and "Automatic
icon" returns to it.

`McpServerEditing` opens the revision the member sees (never below the floor) and seals the next
one through `prepareMcpUpdate`, which recomputes the index and reports whether Agent discovery
changed; the core's `mcpCheckMemberSecretSuccessor` refuses any key change. Every grant except
those revoked on this device gets a package from its encrypted copy (`sealNextRevisionPackages`,
the chosen Key Entry included), all in one `PUT …/mcp-servers/{entryId}`; the floor rises after
it. Another address, header, Key Entry or sign-in sets `resetConnection`.

Extra headers never move to another origin unasked: the page shows the old and new host, a key
that would follow, and the header names, and requires Keep or Remove; `editedMcpServerSecret`
refuses an undecided move itself (`extraHeadersUndecided`), the same origin keeps them.

When a reset ends an OAuth session, the tokens are taken under a `reconnect` lease (otherwise from
the server details) before the save and revoked only after it succeeds, at the revocation
endpoint of the old issuer's own metadata (same origin, RFC 7009, one attempt, 10 s, no
redirects), by `McpSessionRevoker` with its own HTTP client. A refused save revokes nothing. A
failed revocation or tokens taken without the lease show "End the previous session at …".

With a new sign-in the order is save, then tokens, then revocation (contract §7.4): the
`PUT …/mcp-servers/{entryId}` with `resetConnection` stores the new `auth` (issuer, resource,
scopes, subject, account label), then a new `reconnect` lease and `PUT …/reconnection` store the
token state sealed for that revision and checked against the new issuer and server origin, and
only then the old session is revoked at the old issuer. A refused save revokes the new tokens at
the new issuer and keeps the old session. Tokens that cannot be stored are revoked as well; the
server then waits for a reconnect. A sign-in the page drops (close, lock) is revoked the same way.
Untested on a device so far.

## Delete and restore

Deleting a Key or a Credential first asks `McpDependencyService` which servers use it: for a
Key the backend's `mcp-dependents`, for a sign-in Credential every server of the Vault opened
from the local cache. The dialog names them, or says that a server could not be checked;
nothing is blocked.


`CanonicalEntryDetailService` seals the exact MemberSecret bytes again
(`deleteOpaqueEntry`, `restoreRecoverable`), so the MCP keys stay the ones the stored token
state, catalog and policy are encrypted with. Both refuse a revision below the floor. Every
MCP MemberSecret write (delete, restore, rotation) first passes `mcpCheckMemberSecretSuccessor`
from the current to the next bytes; only a state key rotation may change the keys.

## Tests

`test/support/mcp_fixture.dart` builds a real reader and a fake remote from the vendored
vectors in `test/fixtures/mcp-access-v1`.
