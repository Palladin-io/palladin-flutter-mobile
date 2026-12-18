# mcp

MCP server Entries (`EntryType.mcp`). Protocol: `mcp-access/v1` in
[palladin-protocol](https://github.com/Palladin-io/palladin-protocol).

- **Lists:** a server is an ordinary MemberIndex row, so `EntryListCard` shows its icon (or
  the `dns` glyph), name and host. `EntryType.isGeneric` keeps it out of the shared reveal,
  edit, export, import, share, Script reference and grant flows. AutoFill accepts
  credentials only.
- **Page:** `McpEntryDetailPage`, opened by `EntryDetailPage.push`. `McpServerCubit` follows
  the local index, keeps the server a member sees during a write, and forgets it on lock.
- **Tools:** `McpToolBrowser` is a sliver with lazy rows, because a catalog holds up to 1000
  tools with 8 KB descriptions. `McpClassificationSheet` returns the choice; the write names
  the server the sheet was opened from.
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
   revision on the screen. A changed revision fails as `McpErrorKind.changed`; one older than
   a revision seen in this session fails as `unverified`.
3. Expected document revisions come from the response fields beside an envelope and key
   versions from the opened MemberSecret, never from the envelope.
4. `McpSession.requireCurrent` runs right before anything is sent or shown.
5. The stricter of the backend's and the sealed setting applies. A catalog that does not open,
   or is not the approved one, shows no tools.
6. Tool classes and scopes are decided by the core only. `McpTool.includedIn` carries the
   result into widgets.
7. A scope change compares the grant, the server and its Key with what the member saw, then
   seals a fresh package at `packageRevision + 1`. Any difference fails as `changed`; nothing
   is signed again by itself.
8. Nothing seals a package in the background: the recipient's key comes from the backend, and
   the sealed scope does not name the key a member approved yet. After an archive restore,
   Agents wait for a scope change.
9. Details show the URL with masked query values, and the sign-in host when it is not the
   server's own.

## Delete and restore

`CanonicalEntryDetailService` seals the exact MemberSecret bytes again
(`deleteOpaqueEntry`, `restoreRecoverable`), so the MCP keys stay the ones the stored token
state, catalog and policy are encrypted with.

## Tests

`test/support/mcp_fixture.dart` builds a real reader and a fake remote from the vendored
vectors in `test/fixtures/mcp-access-v1`.
