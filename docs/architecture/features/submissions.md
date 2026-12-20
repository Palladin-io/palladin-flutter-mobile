# submissions

Agent Entry submissions (CVT-637, CVT-638): an Agent proposes a new Entry or a
new password for an existing Entry, encrypted to the organization's approver
key. A member with `GrantManage` reviews and decides it on-device.

- **Layering:** `SubmissionRemoteDatasource` (`/api/submissions`,
  `/api/approver-keys`) → `SubmissionReviewRepositoryImpl` (all crypto, via the
  Rust core) → `SubmissionsCubit` (singleton, Inbox) and
  `SubmissionReviewCubit` (per review screen) → `SubmissionReviewPage`
  (`/submissions/:submissionId`, full screen above the shell).
- **Inbox:** the `submission_pending` row carries only the opaque
  `submissionId`. `withSubmissionPresentation` resolves Agent, kind and type
  from the authorized pending/trashed lists and the website host from the
  locally verified payload. Before the lists load a pending row stays
  actionable; once loaded, a row whose submission is no longer pending loses its
  actions (decided elsewhere) and a trashed one shows Restore in History. One
  unreadable submission never hides the others.
- **Push:** `submission_pending` is a known push type. A tap resolves the
  authoritative Inbox row (`/inbox?focus=`); the Inbox opens the review only for
  a pending row and a member with `GrantManage`. No server deep link is used.

## Security boundary

- Authority independent of the material being opened: organization and
  principal from the session's own access token, the Member key and its
  authenticated version (`MemberKeyAuthority`), the Agent named by the pending
  list, and the Agent-signed target. The core verifies signature, bindings and
  payload contract (`openOwnApproverKeys`, `openSubmissionAsApprover`).
- Vault responses are checked with `EntryShareCopyVaultAuthority` against the
  selected Vault and token organization; Entry responses against the signed
  target. A target that moved past `expectedEntryRevision` is refused before
  sealing.
- No plaintext cache in the repository. The decrypted review lives only in the
  review cubit state; hosts only in `SubmissionsCubit`. Lock clears both
  (`SubmissionsCubit.lock`, review cubit closes on lock, key change or loss of
  `GrantManage`). A generation fence rejects an open that finishes after lock
  or after a decision, so a decided case is never revived. The approver
  signing secret is disposed at once; the message key after each open.
- Every decision re-verifies the current server submission. 409 codes map to
  stale target, decided (`submission-already-decided`, `approver-key-rotated`)
  or Agent already has access.
- Approver key bootstrap and rotation stay on the web panel. Without ready keys
  the review shows a notice and Deny still works.

## Decisions

- **New Entry:** creation challenge for the chosen Vault, complete canonical
  MemberSecret (`newEntrySecretFromSubmission`), public website icon, posted to
  `approve-new`. Sparse v2 proposals cannot become a new Entry.
- **Update:** `CanonicalEntryDetailService.update` builds the next revision
  with every active grant and Script refresh; its `commit` hook posts that
  update body to `approve-update`. Only proposed fields change; existing custom
  fields keep their Agent access.
- **Agent access:** by default a GRANULAR Inject grant on this Entry only,
  without expiry or use limit, unless an active FULL or Entry grant already
  covers the target (shown, never revoked here) or the Agent is inactive. The
  reviewer can turn it off. New custom fields are never shared with Agents.
- A local duplicate (same HTTPS host and username in the unlocked Member index)
  is shown as a hint; the Agent never receives the match.
- **New MCP server** (`entryType` 5, payload v3): `open` adds `McpSubmission`
  (host, address without query values, auth kind, the account the Agent names,
  header names, tools, whether the Agent can receive access); tokens, the API
  key and header values never leave the opened payload. The generic new-Entry
  path refuses it. `SubmissionReviewPage` shows `McpSubmissionReviewBody`;
  approval needs VaultManage and GrantManage. `approveNewMcp` opens the payload
  again, checks the OAuth resource, creates fresh state, catalog and policy keys
  (`newMcpServerSecret`), the Key Entry of an API key (not discoverable), the
  first catalog, default policy and token state (`sealNewObjects`, which proves
  the tokens' issuer and server), and with access the first package for the
  Agent's current key (`McpGrantService.sealNewServerGrant`), all in one
  `approve-new-mcp` request. Every API key counts as seen by the Agent.
- **Deny** moves the submission to the 30-day trash; **Restore** returns it.
