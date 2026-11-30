# auth

New and upgraded password accounts use `identity-argon2id-account-secret-v2`
(`securityVersion: 2`, `identity-kdf/v2` with the v3 addendum). The password
is pre-hashed with HMAC-SHA256 keyed by the 32-byte Secret Key (Account
Secret), then Argon2id (32 MiB, 2 iterations, parallelism 1) runs over the
pre-hash with the account salt; HKDF-SHA256 with
`SHA-256(PLDNID2HK || u16(2) || accountId || kdfSalt)` as salt derives
AuthCredential and the master key. Only AuthCredential crosses TLS; the Secret
Key never does. `identity-argon2id-password-v1` remains only to unlock and
migrate a version-1 account (see [security upgrade](security-upgrade.md)).

Registration generates the Secret Key and an X-Wing member key
(`palladin-xwing-v1`, 32-byte seed), stores the Secret Key with
`AccountSecretStore` only after the server accepts the account, and shows the
mandatory Emergency Kit step before the session is unlocked. A failed device
write does not fail the registered account: the Emergency Kit still carries
the Secret Key. Login reads the
Secret Key from `AccountSecretStore`; without it `LoginSecretKeyRequired`
opens the [Secret Key acquisition](secret-key.md) page and a received key is
stored only after the server accepts the derived credential. A version-1
login signs in locked (`LoginSucceededLocked`), so the unlock screen runs the
upgrade. Sign-out deletes this account's Secret Key copy.

The anonymous login bootstrap is shape-identical for registered and unknown
emails. Unknown emails receive a stable deterministic UUIDv4 AccountId and KDF
salt; the client runs the same full KDF and submits AuthCredential before the
backend rejects the login. It never substitutes a local sentinel identifier.

When password verification returns a TOTP challenge, `LoginCubit` retains only
the opaque challenge token, account id, and derived master key in memory. An
invalid code or HTTP 429 keeps that same challenge retryable; the UI localizes
the typed failure and may use `Retry-After` without re-running Argon2id. A
successful session, any non-retryable failure, or closing the cubit clears the
challenge and zeroes the owned master-key buffer. None of this pending material
is written to token storage, logs, analytics, or widget state.

TOTP enrollment (`TotpEnrollCubit`) first asks for the current master password
and derives the current AuthCredential with
`PasswordAuthCryptoService.deriveCurrentAuthCredential` (the same derivation as
a password change). Enroll and confirm both send it as `currentAuthCredential`;
it stays only in cubit memory between the two requests and is zeroed on
success, failure or close. HTTP 403 returns to the password prompt, HTTP 404
shows that TOTP is available only for password-login accounts.

OAuth 2.0 login (Google, Apple, X via `flutter_appauth`).

- **BLoC:** `AuthBloc` / `AuthEvent` / `AuthState`.
- **Pages:** `LoginPage` uses a method picker first, then reveals the email +
  master-password form after `Continue with Email`. **Widgets:**
  `AuthBrandHeader` keeps the logo and rotating copy identical across login and
  registration, TOTP, and e-mail verification. Core `AuthBrandBackground` and
  `AuthContentWidth` keep the glow, vertical lockup position, and centered
  320px side margins identical across those screens. `AuthProviderDivider`
  separates email from providers,
  `OAuthButton` renders the app-standard glass provider controls, and the
  shared core `AuthLegalFooter` stays pinned below the scrollable auth content.
  Login hides the whole padded legal-footer row while the software keyboard is
  visible and restores it when the keyboard closes. The form still resizes and
  scrolls, keeping fields and the submit action reachable without lifting legal
  links above the keyboard.
  The method picker uses the existing brand-red `PrimaryButton` for e-mail and
  the shared subtle radial brand glow. The e-mail login and registration forms
  share the same vertical rhythm; the denser registration form starts one
  spacing step higher so its sign-in prompt, master-password explanation, and
  legal links remain visible. Its fixed order is submit action, sign-in prompt,
  dynamic supporting copy, then the pinned legal footer. The supporting copy
  sits in flexible remaining space midway between the sign-in prompt and legal
  links; compact screens scroll the whole block instead of clipping either
  action. Login/register routes and registration steps use a pure fade with no
  lateral movement. Sign-up is shown only inside the email form.
  Both login and registration prompt/link rows wrap on narrow screens and at
  enlarged text sizes. Registration's branded header shares the form scroll
  when the keyboard or sharing notice reduces the viewport, without changing
  its initial header-to-field spacing. An active
  sharing account detour adds the bounded, independently scrolling cancellation
  notice described in [entry sharing](entry-sharing.md); discarding reception
  preserves the mounted account form and does not cancel account setup.
- **Shared password feedback:** `PasswordSecurityCheckController` owns the
  debounced client-side k-anonymity HIBP check and rejects stale responses.
  `PasswordSecurityStatusLine` presents checking, secure, breached,
  improvement advice, check unavailable, or a higher-priority form error in
  one fixed line. Registration reuses the same status resolver in its pinned
  supporting-copy slot: checking, strength, breach, invalid e-mail, and
  mismatch feedback fade in where the master-password explanation normally
  sits. A successful safe-password result restores that explanation instead
  of showing `Secure!`. No status row exists between its fields and `Sign Up`,
  so validation never moves the submit action. Registration, onboarding's `Set Your Master
  Password`, and recovery share the controller and presentation rules. Invalid
  e-mail feedback is debounced by 500 ms and clears while the user is typing.
- **Email-verification gate:** the delivery message is the gate's single
  heading. Its content starts at `AuthBrandHeader.formTopSpacing`, matching the
  first action on the authentication entry screen. `Resend email` is the
  primary action, `Check again` refreshes the session and reads the
  server-issued `email_verified` claim, and `Sign out` remains tertiary. The
  confirmation action is labelled `I've verified my email`. Once the claim is
  confirmed, the shared client-side provisioner creates the encrypted default
  vault before the gate opens. The refresh endpoint returns only the new token
  pair; stored user/onboarding metadata is preserved. A failed status check or
  required provisioning attempt never clears the current session.
- **Layering:** full data / domain / presentation split.
- **Role:** `AuthBloc` is a **singleton read by every other feature** to check authentication + vault-lock state and to extract the in-memory private key. It receives `AuthVaultUnlocked` from `unlock`.

**Cross-feature deps:** none upstream; nearly every feature depends *on* `AuthBloc`.

## Entry background

`AuthBrandBackground` and `AuthShieldSurface` implement the approved auth recipe.
Light mode uses a warm neutral canvas and the panel's tiled grain across the
surface, with a broad white grain bloom centered on the shield (approved soft-b10).
Dark mode keeps its subdued graphite gradient and soft shield-centered bloom.
`AuthShieldBackdrop` paints the decoration behind the form at the auth-canvas
boundary, outside nested scroll clips. `AuthShieldSurface` supplies the mounted
shield anchor; a paint-only Flow transform follows it on scroll and viewport
resize. Incoming auth heroes replace outgoing transition anchors, and unmount
removes them. Form clipping, keyboard resizing and hit targets remain unchanged.
This prevents a narrow unlock viewport from cutting the broad light bloom and
grain into a visible band. Standalone BrandHero keeps its local decoration.
`BrandHero` uses bundled Inter variable weight 800 (`PalladinBrand`), not a network
font, with the same shield, proportions and red .io suffix across authentication.
The font's OFL attribution is bundled at `assets/fonts/Inter-OFL.txt`.

Account analytics and email preferences use the shared [privacy feature](privacy.md).
Optional privacy choices appear on first entry to the ready application, after registration, verification, setup and unlock; `/settings/privacy` exposes later changes.

Verification links with `?token=` reach the verification page before optional privacy
or setup redirects, even if the restored session already reports a verified email.
The real Continue action refreshes the session, checks its server-issued claim,
and completes required default-vault provisioning before dispatching
`AuthEmailVerified` and navigating to token-less `/verify-email`. Removing the
consumed token resumes the normal privacy, onboarding, verification and unlock
guards; a fully set-up, unlocked session reaches home. Pending claims or failed
refresh/provisioning keep the token result mounted. See [privacy](privacy.md).

Google OAuth client configuration is supplied at build time; application code
has no provider-owned default. Missing configuration fails before Google Sign-In
and does not fall back to the Firebase platform client. See
[Firebase and OAuth build configuration](../../firebase-config.md) for the
separate backend-audience and iOS-distribution inputs.

Biometric cleanup on logout and before password changes is described in
[unlock](unlock.md#biometric-key-lifecycle). A deletion failure is not silently
reported as successful cleanup; revoked token sessions are not resurrected.

Password login establishes the session without biometric enrollment. Home and
Security offer an explicit opt-in after login; see [unlock](unlock.md#biometric-key-lifecycle).

Token refresh writes, login writes and logout deletion are serialized so a
late native storage completion cannot restore an old account's tokens after
logout or overwrite a newer login. A synchronous generation fence rejects
refresh writes still queued when the account changes. Canonical Entry creation
also carries its original unlock-session guard through token lookup and 401
retry; an AutoFill save additionally revalidates native source authority before
transport. Retry uses request-only authentication on a cloned client so a
canceled retry cannot deadlock behind the original queued error handler.

## Session restoration

Cold startup stays on `/startup` with the existing opaque brand cover while
`AuthInitial` resolves stored authentication. Login controls are not mounted
until the check reports no session; a restored session still starts Vault-locked
and follows the ordinary onboarding, verification and unlock guards. Public
sharing, registration and verification-token links keep their existing access.
An initial storage failure leaves the cover via `AuthError` and the login guard;
it does not delete tokens or grant Vault access. This is state-driven, with no
minimum splash delay or new persistent state.
