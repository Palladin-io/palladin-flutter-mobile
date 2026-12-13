# Agent structure signatures v1 fixture

`contract.json` and `fixture.json` are byte-identical to
`contracts/agent-structure-signatures/v1/` in `Palladin-io/palladin-protocol`
at commit `f4e5727ca8e71d052a01ad16053cd46931ef7b05` (palladin-protocol PR #18).

SHA-256:
- `contract.json`: `ced36b05d073ce1f165ec964238052f7415237e806358a25d7b4b28eacd24388`
- `fixture.json`: `20fa045ca82b0ecfe0b650adde336c7b137f842922d9c747a7887638dd31de43`

All keys and signatures are deterministic synthetic test data. Mobile replays
the submission and EncryptedReason vectors; it does not verify the Agent
encryption key rotation. Update the protocol fixture first, then vendor the
same bytes here.
