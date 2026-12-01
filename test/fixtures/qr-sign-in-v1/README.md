# QR sign-in v1 fixtures

Byte-identical copy from `Palladin-io/palladin-protocol` at commit
`942f3bb9c416f6df8db94fd1c72c81c3602bd93b` (palladin-protocol PR #18):

| File | Source | SHA-256 |
|---|---|---|
| `vectors.json` | `contracts/qr-sign-in/v1/vectors.json` | `e2a28a046db0f023310b6e871cef677115a2190506dded3324bdb0a332b25f81` |

The phone is the approving side: it uses `qrSignIn` (QR, SAS, plaintext and
seal), `qrNegative` and `sasNegative`. `openNegative` (including the exact
approved-claim field set), `memberKeyNegative`, `lifecycle`,
`browserBoundary` and `browserSessionNegative` belong to the
browser and the backend (claim route `POST api/browser/auth/qr-sign-ins/{id}/claim`)
and are not consumed here. All values are deterministic synthetic test data.
Update the protocol fixture first, then vendor the same bytes here.
