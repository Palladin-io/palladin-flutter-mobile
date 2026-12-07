# GrantPayload contract fixture

`v1/vectors.json` is an exact vendored copy of
`palladin-protocol/contracts/grant-payload/v1/vectors.json` at commit
`e2214d2971c5b8c1f4631f296936388c8aa4465d`.

Do not edit the local vector independently. Update the public protocol contract
first, then vendor the same bytes into every producer and consumer.

## V2 operation-time TOTP

`v2/registry.json` and `v2/vectors.json` are byte-identical public files from
`Palladin-io/palladin-protocol`, source commit
`5783fc4f5578981ba22326c3b28de13e6a5839bc` (merged via protocol PR #14).
The seeds are public RFC 6238 / synthetic boundary test data, never accounts.

SHA-256:
- registry: `45fb5f68ed7170f2d1ea840ead308950375bdc60c6c8ed9036c3cdea8faa07db`
- vectors: `4c321c375be8b35ea22a34deae375f96e0a69e8f50515a87e7fd0a79ec00ad73`

Eight positive vectors prove canonical payload bytes and operation-time code
outputs; fourteen invalid-source vectors enforce the closed protocol boundary.
V1 fixtures stay unchanged for Script packages and legacy compatibility.

## V3 custom field labels

`v3/registry.json` and `v3/vectors.json` are byte-identical public files from
`Palladin-io/palladin-protocol` `contracts/grant-payload/v3/`, generated at
squash commit `7fafe8bdf27f355967a0390c9767c93b2213f232` on main (protocol PR #23).
V3 is V2 plus the Member's label on each granted custom field.

SHA-256:
- registry: `5c413315e2fba5cae457243eb3ca2bec1923b269b24bec16d457f47e2c2e70a5`
- vectors: `ff99b5a88a43ddcc683bf13ca84fb357b813e50e0dd6a1eccb201bd225e79df1`
