# Signature suites (ML-DSA-65 + Ed25519)

`lib/core/crypto/signature/` implements palladin-protocol
`contracts/signature-suite/v1`: `palladin-ed25519-v1` and the hybrid
`palladin-ed25519-mldsa65-v1` (RFC 10073 id-MLDSA65-Ed25519-SHA512).
Each structure adopts the hybrid suite in its own schema migration.

## Agent-signed structures

`AgentStructureSignatureVerifier` (approval feature) implements
`contracts/agent-structure-signatures/v1`: AgentEntrySubmission v3 and the
EncryptedReason hybrid header, plus the frozen Ed25519 formats. The only
authority is the grant/submission response field `agentSigningKey`
(`{signatureSuiteId, keyKind 2, keyVersion, publicKey}`); the verifier pins
suite, key kind, version and suite fingerprint from it, and the structure's
suite must merely equal it. A frozen Ed25519 structure verifies only while
that publication is still Ed25519 (`legacy-format-rejected` after rotation).
A missing or unreadable publication is a refusal, never a default Ed25519 key.

- Approval review refuses before opening any key when the grant has no
  publication; a failed verification is `ApprovalErrorKind.agentSignatureUnverified`
  and nothing is decrypted.
- History reasons verify with the same publication. Only for read-only display,
  a frozen reason accepted before the Agent's hybrid rotation verifies with the
  grant's `agentSigningPublicKey` (Ed25519, version 1). Approval never does this.
- Discovery's `ed25519PublicKey` is not a reason authority.
- Mobile has no submission screen; the submission verifier is a tested service.
  The signing-key fingerprint is not displayed: web has no pattern for it yet.

- `SignatureSuiteService` signs, verifies, derives public keys, generates
  64-byte seed keys and computes suite fingerprints. Verification selects the
  algorithm from the publication matched against an independently pinned
  anchor, never from the envelope, and fails with the contract error codes
  (`SignatureSuiteException`).
- `MlDsa65` is the only FFI binding. Production signing is hedged with 32
  libsodium CSPRNG bytes; explicit randomness exists only to reproduce vectors.
  The native shim expands the 32-byte seed per call and wipes the expanded key.
- Ed25519 uses libsodium from the `sodium` package.

## Native build

`hook/build.dart` (Dart native-asset build hook, the mechanism `sodium` uses)
compiles `native/mldsa65/palladin_mldsa65.c` with the vendored
`third_party/mldsa-native` (see its `PROVENANCE.md`) for every target. Flutter
bundles the result like `sodium.framework`, so the iOS Credential Provider
needs no Podfile entry. AArch64 targets use the HOL-Light-verified assembly;
other ABIs use the CBMC-verified C code.

Tests: `test/core/crypto/signature_suite_vectors_test.dart` replays every
vector from `test/fixtures/signature-suite-v1/` byte for byte, including the
RFC 10073 known answer. `test/features/approval/agent_structure_signature_verifier_test.dart`
replays the submission and EncryptedReason vectors of
`test/fixtures/agent-structure-signatures-v1/`.
