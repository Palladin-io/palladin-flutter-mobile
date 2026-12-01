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
- **Layering:** full data / domain / presentation split. `RecoveryCryptoService` re-derives keys from the mnemonic (libsodium, `try/finally` zero-out).
- **Key-possession proof:** each completion attempt fetches a fresh one-time
  `POST /api/account/recovery/challenge` package: the X-Wing recovery
  challenge v2 (1168 B, `RecoveryChallengeV2Crypto`), opened with the recovered
  member seed and bound to the user id of the authenticated session from
  `SecureTokenStorage`, never from the response. The 32-byte `recoveryProof`
  goes with `PUT /api/account/recovery`. Any failure is one
  `RecoveryChallengeException`; the proof is wiped after upload.
- **Secret Key:** recovery keeps the member key but generates a new Secret Key,
  KDF salt and recovery phrase. The new Secret Key is written to
  `AccountSecretStore` **before** the irreversible `PUT`, so a lost response
  never loses the only copy. A definite rejection (HTTP 4xx other than 401 and
  408) restores the previous copy; an ambiguous failure, including a 401 that
  the auth interceptor reports after a token-refresh retry, keeps the new one. The new Emergency Kit
  is shown before the new phrase.
- A password-only version-1 account fails closed with
  `AccountRecreationRequiredException`; it is re-created, not recovered.

**Cross-feature deps:** `vault` (`VaultProtocolBytes` strict base64url), `onboarding` (mnemonic utilities + shared widgets), `auth` (post-recovery sign-in state).
