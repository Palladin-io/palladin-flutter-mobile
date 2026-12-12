# GrantPayload contract fixture

`v1/vectors.json` is an exact vendored copy of
`palladin-protocol/contracts/grant-payload/v1/vectors.json` at commit
`e2214d2971c5b8c1f4631f296936388c8aa4465d`.

Do not edit the local vector independently. Update the public protocol contract
first, then vendor the same bytes into every producer and consumer.

## V2 operation-time TOTP

`v2/registry.json` and `v2/vectors.json` are byte-identical public files from
`Palladin-io/palladin-protocol`, source commit
`ce1809f69d8a3e12ca56521d1ecef6dab7dbd771` (80-bit seed minimum).
The seeds are public RFC 6238 / synthetic boundary test data, never accounts.

SHA-256:
- registry: `c08c1de7a52fb1b3b26bb16e5e3e6fa3da6e21f0f7dbaa2b2faef45783b9c10e`
- vectors: `441aee7330c547de2ec94cdffba3eb50efa7fe39104aa9d357d79d7f8beb186b`

Eight positive vectors prove canonical payload bytes and operation-time code
outputs; fourteen invalid-source vectors enforce the closed protocol boundary.
V1 fixtures stay unchanged for Script packages and legacy compatibility.

## V3 custom field labels

`v3/registry.json` and `v3/vectors.json` are byte-identical public files from
`Palladin-io/palladin-protocol` `contracts/grant-payload/v3/`. The vectors were
generated at squash commit `7fafe8bdf27f355967a0390c9767c93b2213f232` on main
(protocol PR #23); the registry is from `ce1809f69d8a3e12ca56521d1ecef6dab7dbd771`.
V3 is V2 plus the Member's label on each granted custom field.

SHA-256:
- registry: `a56cfbe9fc90d80ddd07df79667b39896ac7755950789dfc5e9951ee40e5e56f`
- vectors: `ff99b5a88a43ddcc683bf13ca84fb357b813e50e0dd6a1eccb201bd225e79df1`
