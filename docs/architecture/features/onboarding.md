# onboarding

Shared building blocks for password registration and recovery. The former
OAuth account-setup wizard (`OnboardingWizardPage`, `OnboardingCubit`,
`POST /api/account/setup`) was removed with OAuth sign-in: every account is
created by password registration with Identity security version 2.

Registration steps share the dark-only grain. Light backgrounds stay unchanged.

- **Widgets:** `OnboardingTextField` (+ `FieldFeedbackSlot`), `PrimaryButton`,
  `OnboardingScaffold` (optional branded `header`, pinned `bottom`,
  per-screen `titleFontSize`, fixed `contentTopSpacing`, optional title block,
  and shared `useAuthBrandLayout` frame),
  `PasswordStrengthBar`.
- **Layering:** full split. The domain layer holds standalone `PasswordStrength`, `Mnemonic`, `CryptoParams` utilities reused by `recovery` and the crypto services.
- **Default vault provisioning:** `DefaultVaultProvisioner` is the single
  client-side path shared by password-email verification
  and the first unlock fallback. It generates and wraps the VK on-device,
  treats backend `409` as idempotent success, and persists only a boolean retry
  marker - never key material.

`PrimaryButton` lives in `lib/core/widgets/` and is shared across features. It and `CompactPrimaryButton` use `PrimaryButtonGlow` for enabled brand actions. Disabled/loading buttons retain their existing interaction behavior without the glow. `OnboardingTextField` remains the shared input in this feature; reuse it rather than duplicating it.

Account analytics and email preferences use the shared [privacy feature](privacy.md).
Optional privacy choices appear on first entry to the ready application, after registration, verification and unlock; `/settings/privacy` exposes later changes.

`EmergencyKitStep` (`lib/features/secret_key/presentation/widgets/`) is the
mandatory Emergency Kit step reused by registration and account recovery. Continue unlocks only after the PDF was shared and the user
confirmed saving it. The kit holds the e-mail, the Secret Key text and QR, a
blank password field, the sign-in address and the date — never the recovery
phrase. Its PDF uses the bundled Roboto font (`assets/fonts/`, Apache 2.0) so
Polish text renders without fetching fonts.
