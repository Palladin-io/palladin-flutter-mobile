# Client signing keys v1 fixture

`contract.json` and `fixture.json` are byte-identical to
`contracts/client-signing-keys/v1/` in `Palladin-io/palladin-protocol`
at commit `5088c1c49c326ec99cc6d8c313e1a52ede9c64b0`.

SHA-256:
- `contract.json`: `4fe42dad64b99627a7ba0354a6175ac3237d222385aa915f7ef6bb27a4c7b58c`
- `fixture.json`: `2e41c13dc141face025b88d76fcfa5ee0ed233b4ecfdb0c22daedfe2dd2c39f4`

All keys and signatures are deterministic synthetic test data (ML-DSA signed
with zero randomness); production signs hedged and never imports these keys.
Mobile signs with the Vault signing key, so it replays the continuity, manifest
and producer transcripts and verifies the producer vectors. It does not walk
Vault signing key chains or verify approver manifests. Update the protocol
fixture first, then vendor the same bytes here.
