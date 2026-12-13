# Identity KDF v2/v3 fixtures

Byte-identical copies from `Palladin-io/palladin-protocol` at commit
`942f3bb9c416f6df8db94fd1c72c81c3602bd93b` (palladin-protocol PR #18):

| File | Source | SHA-256 |
|---|---|---|
| `v2-derivation-vectors.json` | `contracts/identity-kdf/v2/derivation-vectors.json` | `5607da6ce0722f82b75d3a8d05dc01b4849eb10814cb4d1718cb97a0358df6eb` |
| `vectors.json` | `contracts/identity-kdf/v3/vectors.json` | `d240eba323aadce13470242c023ab3c8f3ef0af695bd6faba567ba67b2f90d8e` |

`devicePairing.sessionNegative` is exercised through the recipient session in
`SecretKeyAcquisitionCubit`; the server-side session state stays with the
backend. All values are deterministic synthetic test data. Update the protocol
fixture first, then vendor the same bytes here.
