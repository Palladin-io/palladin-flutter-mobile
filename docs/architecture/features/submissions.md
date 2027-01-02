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
  from the authorized pending/trashed lists, and the Entry name, update target
  and website host from the locally verified payload and Member index
  (`SubmissionCardLabels`). Before the lists load a pending row stays
  actionable; once loaded, a row whose submission is no longer pending loses its
  actions (decided elsewhere). `submission_denied` offers Restore while the
  submission is in the trash; afterwards its name and website are "—". One
  unreadable submission never hides the others.
- **Payload schemas:** v4 is v2 whose `url` may be any address. Such an address
  is saved and shown as text; only http(s) URLs give a website host, an icon
  lookup or `urlDomain`. v3 (MCP server) and unknown schemas are rejected.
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
  review cubit state; card labels only in `SubmissionsCubit`. Lock clears both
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
  `approve-new`. Sparse v2/v4 proposals cannot become a new Entry.
- **Update:** `CanonicalEntryDetailService.update` builds the next revision
  with every active grant and Script refresh; its `commit` hook posts that
  update body to `approve-update`. Only proposed fields change; existing custom
  fields keep their Agent access.
- **Agent access:** by default a GRANULAR Inject grant on this Entry only,
  without expiry or use limit, unless an active FULL or Entry grant already
  covers the target (shown, never revoked here) or the Agent is inactive. The
  reviewer can turn it off. New custom fields are never shared with Agents.
- **Custom fields** use the same rows as Entry details: TOTP shows the live code,
  never its seed, and an unnamed update field is labelled "Existing field".
- A local duplicate (same HTTPS host and username in the unlocked Member index)
  is shown as a hint; the Agent never receives the match.
- **Deny** moves the submission to the 30-day trash; **Restore** returns it.
