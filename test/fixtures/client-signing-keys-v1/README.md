# Client signing keys v1 fixture

`contract.json` and `fixture.json` are byte-identical to
`contracts/client-signing-keys/v1/` in `Palladin-io/palladin-protocol`
at commit `5a1033a779cec74d90de3fb4f1a6b5b378650578`.

SHA-256:
- `contract.json`: `8ca7c259cc0ecd1ac23ad0b07d1b1849a8cad36f341609977df08344809c3c4c`
- `fixture.json`: `50015a348073656c69a2d9027bdc32da45f34ae849ab0f998bd157a4e3c08f94`

All keys and signatures are deterministic synthetic test data (ML-DSA signed
with zero randomness); production signs hedged and never imports these keys.
Mobile signs with the Vault signing key, so it replays the continuity, manifest
and producer transcripts and verifies the producer vectors. It does not walk
Vault signing key chains or verify approver manifests. Update the protocol
fixture first, then vendor the same bytes here.
