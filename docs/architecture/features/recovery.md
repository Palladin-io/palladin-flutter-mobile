# recovery

Mnemonic-based account recovery (re-derive keys from the recovery phrase).

Every recovery step uses the same dark-only grain as login and onboarding;
light backgrounds and the existing per-step layout remain unchanged.

- **Cubit:** `RecoveryCubit`.
- **Pages:** `RecoveryPage`. **Widgets:** reuses `OnboardingTextField`,
  `PrimaryButton`, auth's shared brand frame, and the shared debounced HIBP
  password status. The new-master-password step matches login/registration
  lockup height, glow, and 320px content width. `Mnemonic` comes from
  onboarding's domain.
- **Layering:** full data / domain / presentation split. `RecoveryCryptoService` re-derives keys from the mnemonic (Rust core, `try/finally` zero-out).
- **Key-possession proof:** each completion attempt fetches a fresh one-time
  `POST /api/account/recovery/challenge` package: the X-Wing recovery
  challenge v2 (1168 B, `RecoveryChallengeV2Crypto`), opened with the recovered
  member seed and bound to the user id of the authenticated session from
  `SecureTokenStorage`, never from the response. The 32-byte `recoveryProof`
  goes with `PUT /api/account/recovery`. Any failure is one
  `RecoveryChallengeException`; the proof is wiped after upload.
- **Order (identity-kdf v3 `recovery`):** `completeRecovery` derives the new
  Secret Key, KDF salt, recovery phrase and wrappers in memory only and emits
  `RecoveryAwaitingConfirmation`. The page shows the new Emergency Kit, then
  the new phrase; only after the user confirms it does `confirmRecovery`
  store the new Secret Key in `AccountSecretStore` and send the irreversible
  `PUT`, so a lost response never loses the only copy. Nothing is stored
  while the user is on the Kit or phrase screens, so leaving the flow there
  keeps the current Secret Key valid. A definite rejection (HTTP 4xx other
  than 401 and 408) restores the previous copy; an ambiguous failure,
  including a 401 that the auth interceptor reports after a token-refresh
  retry, keeps the new one. The `PUT` is sent once: the one-time challenge
  is consumed, and the backend has no "already applied" answer for a retry
  with the same values yet.
- A password-only version-1 account fails closed with
  `AccountRecreationRequiredException`; it is re-created, not recovered.

**Cross-feature deps:** `vault` (`VaultProtocolBytes` strict base64url), `onboarding` (mnemonic utilities + shared widgets), `auth` (post-recovery sign-in state).
