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
  `POST /api/account/recovery/challenge` package. `RecoveryCryptoService`
  opens it with the recovered private key as `account-recovery-challenge-v1`
  (exactly 104 B sealed / 56 B plaintext, `PLDNRCV1` magic and the user id of
  the authenticated session from `SecureTokenStorage`, never from the
  response) and sends the 32-byte `recoveryProof` with
  `PUT /api/account/recovery`. Any failure is one `RecoveryChallengeException`;
  the proof is wiped after upload. Vectors: `test/fixtures/account-recovery-challenge-v1/`.

- **Version 2:** a security-version-2 account receives the X-Wing
  `recoveryChallenge` v2 (1168 B, `RecoveryChallengeV2Crypto`). Recovery keeps
  the member key and the account's profile, but generates a new Secret Key,
  KDF salt and recovery phrase. After `PUT /api/account/recovery` succeeds the
  old Secret Key copy is deleted, the new one stored, and the new Emergency
  Kit is shown before the new phrase. If device storage fails after the
  server accepted the recovery, the cubit still owns the new Secret Key and
  shows the Emergency Kit and phrase. A version-1 account recovers in version
  1 and upgrades on its next unlock.

**Cross-feature deps:** `vault` (`VaultProtocolBytes` strict base64url), `onboarding` (mnemonic utilities + shared widgets), `auth` (post-recovery sign-in state).
