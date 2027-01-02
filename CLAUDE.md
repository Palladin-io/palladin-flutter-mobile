# Palladin — Mobile App

Flutter mobile app for managing vaults, approving agent grants, and biometric unlock. Zero-knowledge architecture — all encryption/decryption happens on-device.

## Repository documentation

This repository is self-contained. Public contributors must not need a parent
monorepo or private documentation checkout.

Key references:
- `README.md` — security boundary, setup, flavors, and contribution checks
- `docs/architecture/` — feature structure, shared widgets, and conventions
- `docs/firebase-config.md` — public Firebase client configuration boundary
- `test/fixtures/vault_protocol_2/PROVENANCE.md` — vendored fixture provenance

After changing functionality or architecture, update the relevant in-repository
architecture document in the same pull request.

Repository: [Palladin-io/palladin-flutter-mobile](https://github.com/Palladin-io/palladin-flutter-mobile)

## Architecture Reference Docs

The **shared widget catalog lives in this file** (see "Shared Widget Catalog" below). `docs/architecture/` holds the per-feature structure docs.

Before UI changes read `docs/design/mobile-ui-alignment.md` → "Current approved UI contract". Dated experiment notes are history, not alternative specifications. Update the interactive preview through shared production components; verify affected screens in both themes.

**Reuse-first rule:** before building any widget, check the **Shared Widget Catalog** section below. If a shared widget exists, use it. If a pattern appears **2+ times**, extract it to `lib/core/widgets/` — duplicating an input/button/card/sheet style inline is a bug. Never inline `Color(0x..)` (use `AppColors.*`) or bare spacing numbers (use `AppSpacing.*`).

**Before implementing in a feature, read its architecture doc first** — it lists the cubit/bloc, existing pages and widgets, the data/domain/presentation layering, and cross-feature deps.

| Feature | Doc |
|---------|-----|
| Index + reuse philosophy | `docs/architecture/README.md` |
| auth | `docs/architecture/features/auth.md` |
| unlock | `docs/architecture/features/unlock.md` |
| onboarding | `docs/architecture/features/onboarding.md` |
| recovery | `docs/architecture/features/recovery.md` |
| shell | `docs/architecture/features/shell.md` |
| vault | `docs/architecture/features/vault.md` |
| agents | `docs/architecture/features/agents.md` |
| approval | `docs/architecture/features/approval.md` |
| grants | `docs/architecture/features/grants.md` |
| notifications | `docs/architecture/features/notifications.md` |
| submissions | `docs/architecture/features/submissions.md` |
| audit | `docs/architecture/features/audit.md` |
| settings | `docs/architecture/features/settings.md` |
| api_keys | `docs/architecture/features/api_keys.md` |
| autofill | `docs/architecture/features/autofill.md` |
| secret_key | `docs/architecture/features/secret-key.md` |

## Explicit variants and contracts

- When variants materially differ in authorization, validation, cryptographic material, lifecycle, or transaction semantics, keep separate repository methods and feature flows instead of branching one generic operation by a type flag. Share only focused mechanics.
- When the backend provides an authoritative discriminator such as `GrantType`, require and consume that exact field at the data boundary. Never infer it from nullable fields, payload shape, endpoint, aliases, or current UI behavior.

## Trusted first-party responses

Backend-owned business rules are not client response validators. Deserialize
trusted REST metadata without rejecting additive fields, unknown presentation
states or whole lists because one optional display field is unavailable.
Compatibility belongs in contract tests. Retain cryptographic scope/signature
verification, independent network/input boundaries and documented device
budgets. See `docs/architecture/api-response-validation.md`.

## Build & Run

```bash
flutter pub get                                              # Install dependencies
flutter gen-l10n                                             # Regenerate AppLocalizations
flutter analyze                                              # Lint
flutter test                                                 # Run all tests
flutter run --flavor local -t lib/main_local.dart            # Run local (localhost:5000)
flutter run --flavor staging -t lib/main_staging.dart --dart-define-from-file=config/backend-staging.local.json         # Run staging
flutter run --flavor production -t lib/main_production.dart --dart-define-from-file=config/backend-production.local.json   # Run production
```

## CI/CD

GitHub Actions workflow at `.github/workflows/test.yml` runs on PRs to `main`:
1. Gitleaks 8.30.1 current-tree secret scan
2. `flutter pub get`
3. third-party notice verification
4. `flutter analyze`
5. Vault v2 structural performance budgets
6. `flutter test`

Pull-request CI intentionally does not build APKs or other application artifacts.
Store builds remain separate, maintainer-triggered workflows.

**All changes must go through PRs** — CI must pass before merging.

### Explicit CI workflow authorization

- Never trigger, rerun or otherwise cause the GitHub Actions/CI workflow to execute unless the user explicitly asks to run that workflow or CI in the current task.
- Requests to create a PR, mark it ready, review it or merge it do **not** authorize CI execution. If a required check is missing, stop and ask for explicit authorization; do not create an empty trigger commit, remove `[skip ci]`, dispatch or rerun the workflow on your own.
- APK, app bundle and IPA builds are release-only. They must never run as part of PR or merge validation and may run only through an explicitly authorized release workflow.
- Read-only inspection or monitoring of a workflow that is already running is allowed, but restarting or replacing it still requires explicit authorization.

## Flavors

Three flavors: **local**, **staging**, **production**. Each has its own entry point, bundle ID, and config.

| | Local | Staging | Production |
|--|-------|---------|------------|
| Entry point | `lib/main_local.dart` | `lib/main_staging.dart` | `lib/main_production.dart` |
| Bundle ID | `io.palladin.mobile.local` | `io.palladin.mobile.staging` | `io.palladin.mobile` |
| App name | Palladin (Local) | Palladin (Stage) | Palladin |
| API URL | `http://localhost:5000` | Explicit `PALLADIN_API_BASE_URL` | Explicit `PALLADIN_API_BASE_URL` |

The default `lib/main.dart` delegates to local. Staging/production require an
explicit HTTPS `PALLADIN_API_BASE_URL` Dart build define; they fail before network
initialization when it is missing or invalid. Cloud examples must use placeholders.
Store builds select `STAGING_API_BASE_URL` / `PRODUCTION_API_BASE_URL` from protected
distribution-environment variables according to the selected backend environment.

Config class: `lib/config/env_config.dart` — `EnvConfig.local()` / `EnvConfig.staging()` / `EnvConfig.production()`.

On-demand store releases use matching app/backend environments: `prod` maps to
`production` and `stg` maps to `staging`, with separate store identities.
Staging releases remain disabled until explicitly provisioned. Use `Mobile Release`
for build/upload and `resume-upload` for the original verified artifacts; see
`docs/mobile-store-builds.md`. Never upload `io.palladin.mobile.staging` as the
production application.

### Android
- Product flavors in `android/app/build.gradle.kts` (`staging`, `production`)
- Firebase: place per-flavor `google-services.json` in `android/app/src/{flavor}/`

### iOS
- Schemes: `staging`, `production` (in `ios/Runner.xcodeproj/xcshareddata/xcschemes/`)
- Build configs: `Debug-{flavor}`, `Release-{flavor}`, `Profile-{flavor}`
- Xcconfig: `ios/Flutter/flavors/{flavor}.xcconfig`
- Firebase: place per-flavor `GoogleService-Info.plist` via xcconfig or build phase

## System Password Manager / AutoFill

System AutoFill on iOS and Android is required for MVP. The implementation must preserve the zero-knowledge boundary: the backend never receives plaintext credentials and system integrations may only decrypt on-device after explicit OS/user authorization.

Current implementation:
- `ios/CredentialProvider/` is an `ASCredentialProviderExtension` embedded in the Runner app.
- Runner and extension use the AutoFill entitlement and the per-flavor `APP_GROUP_IDENTIFIER` configured in Xcode/Apple Developer.
- iOS reads the explicit per-flavor `APP_GROUP_IDENTIFIER` from signed build configuration and shares the canonical encrypted Member SQLite source with the extension. Matching opens index metadata; only the selected credential body is decrypted by the iOS provider. Optional biometric unlock uses a dedicated shared wrapping key and encrypted MK envelope, never the Runner general Keychain group. The Secret Key alone lives in a second dedicated per-flavor Keychain group (`<team>.<app bundle id>.secret-key`) shared only by Runner and the extension; never store any other key there. The iOS passkey-save device key is a non-exportable Secure Enclave key in a third dedicated per-flavor group (`<team>.<app bundle id>.provider-key`), also shared only by Runner and the extension; it holds that key and its value-free server binding, never a token. Never derive the App Group identifier from a bundle ID.
- Android routes OS requests through the existing app session and canonical encrypted Member source. Password or enrolled biometric authorization is bound to the original request; no second bulk credential export is prepared on unlock. Canonical list rows use the typed index username. For legacy indexes without it, mounted Android/global Entries rows may open one guarded local body to obtain only its username, clear the body, and retain only that username in view memory; never perform a whole-Vault preview or persist/export the plaintext. Actual fill still requires an independently validated selected-body read. Native source fences and independent claims protect both platforms, including offline selected reads under original finite leases.
- Android verifies reported web domains through exact OS-verified App Links or the allowlisted system Chrome identity. On API 31+, credential filling in non-browser apps can additionally use a direct exact-host HTTPS Digital Asset Links statement with `delegate_permission/common.get_login_creds` for the requesting package and all current installed signing certificates. A successful null App Links query (no declared HTTP/HTTPS domains) permits this independent credential proof lookup, but missing services and failed queries remain denied. The bounded, short-lived in-memory proof cannot override disabled link handling, redirects, ambiguous origins or private-address restrictions; origin/certificate/expiry and selected-source authorization are rechecked before handoff. Save and password generation remain OS-bound. API31+ non-browser credential flows, including app WebViews, use locked dataset authentication and an explicit picker returning an ephemeral Dataset; a WebView picker remains restricted to its original exact verified WEB host. Browser/API26–30 flows retain their response contract. Native non-browser forms without a domain use an explicit chooser over the app's exact verified hosts. If none are available, a separate manual mode requires authorization from the current app-owned cryptographically unlocked session (or one password/biometric unlock when locked), an unverified-app/domain warning and explicit one-operation selection. Product-owner decision of 2026-11-09 permits the Android picker row tap itself to grant that one-operation consent after the visible warning; no second Fill once button is required. Product-owner decision of 2026-11-05 permits reuse of the active in-memory unlocked app session for each new request, including manual mode; bind authorization to the exact current principal, source session and unlock-key identity, and invalidate on lock/logout/account or key replacement/process death. Never infer unlock from source initialization or persist a session authorization grant.
- iOS permits the same authenticated manual selection only when the OS supplies no service identifiers. Manual consent authorizes one operation; it is never domain verification or a remembered association. Product-owner decision of 2026-11-07 additionally permits Android API31+ non-browser HTTPS WebViews with one canonical but unverified host to use a distinct MANUAL_WEB flow: exact-host candidate filtering, installed app label/package, explicit warning and one-operation Fill once consent. The reported host is never marked verified; errors, disabled link handling, HTTP, malformed/ambiguous domains and browser requests cannot use this fallback. Final package-signature, origin eligibility, session, lease and revocation checks remain mandatory. No saved association, generation or SaveInfo is authorized by this consent. iOS remains unchanged.
- iOS 17+ and Android 14+ also act as the system passkey provider (`ProvidesPasskeys`; Android `PasskeyProviderService` beside the AutoFill service). Signatures and key generation come only from the shared Rust core; every use goes through the existing provider authentication. See "Passkeys" in `docs/architecture/features/autofill.md`.
- System AutoFill behavior is documented in `docs/architecture/features/autofill.md`.

Security rules for all AutoFill work:
1. Never persist plaintext MK, VK, private keys, decrypted vault payloads, plaintext passwords or TOTP seeds. Product-owner decision of 2026-11-04 permits an authenticated encrypted MK envelope opened only through a random device wrapping key protected by OS biometric authorization. Require explicit enrollment, biometric-set invalidation, device-only/non-synchronizing storage, independent account binding, durable revocation and verified crash-safe migration. This approved target does not certify the legacy recoverable-MK item or unfinished migration as release-ready.
2. The approved shared-source target allows the app and Credential Provider to use that same protected unlock capability through a dedicated per-flavor Keychain access group. Never grant the extension the app's general Keychain group. Existing dedicated AutoFill cache keys remain unrelated to MK/VK until that cache is retired; do not add a second bulk credential export.
3. Match credentials against normalized service identifiers/domains and fail closed on ambiguous or mismatched reported domains. The explicit absent-domain manual paths above retain every source, lease and revocation check and require explicit one-operation consent (Android: row tap after the visible warning; iOS retains its existing confirmation).
4. A locked app/provider must return `userInteractionRequired`; never weaken authentication to make background AutoFill succeed.
5. Keep native provider code thin. Reuse the mobile crypto contract and wipe temporary plaintext/key buffers in `finally`/`defer` paths.
6. Treat any plaintext logging, broad shared-container storage, missing domain verification outside the explicit manual-selection exceptions, or authentication bypass as a Critical blocking finding.

## Tech Stack

| Layer | Technology | Notes |
|-------|-----------|-------|
| Framework | Flutter (Dart) | iOS + Android |
| State Management | flutter_bloc | Cubit for simple, Bloc for complex |
| DI | get_it + injectable | Service locator pattern |
| Navigation | go_router | Declarative routing |
| Crypto | Palladin Rust core (`palladin_crypto` plugin, flutter_rust_bridge, includes mldsa-native) | Zero-knowledge encryption on-device; no Dart crypto primitives; signature suites in `docs/architecture/signature-suite.md` |
| Key Storage | OS Keychain / Android Keystore | Biometric unlock support |
| Push | Firebase Cloud Messaging | FCM for Android, APNs for iOS |
| Auth | E-mail + master password | Identity security version 2 (password + Secret Key); no OAuth |
| HTTP | dio + retrofit | REST API client |
| Models | freezed + json_serializable | Immutable data classes |
| Analytics | PostHog | `mb:{module}:{event}` convention |
| i18n | flutter_localizations + intl | ARB files, generated AppLocalizations |

## Project Structure

```
lib/
  config/              # EnvConfig, app constants
  core/                # Theme, utils, errors, network
  features/
    feature_name/
      data/            # Models, datasources, repositories_impl
      domain/          # Entities, repositories, usecases
      presentation/    # Bloc, pages, widgets
  app.dart             # App widget
  main.dart            # Default entry (local)
  main_staging.dart    # Staging entry point
  main_production.dart # Production entry point
```

## i18n / Localization

**Stack:** `flutter_localizations` (SDK) + `intl` — ARB files, generated `AppLocalizations`.

| File | Purpose |
|------|---------|
| `l10n.yaml` | Config — ARB dir: `lib/l10n/`, output: `lib/l10n/generated/` |
| `lib/l10n/app_en.arb` | English strings (template) |
| `lib/l10n/app_pl.arb` | Polish translations |
| `lib/l10n/generated/` | **Generated** — do not edit manually |

**Rules:**
1. **Never hardcode user-facing strings** — always add to ARB and use `AppLocalizations.of(context)!.key`
2. Error messages in the data/domain layer use **typed exceptions** (`AuthServerErrorKind` enum), not hardcoded strings — translation happens at the presentation layer where `BuildContext` is available
3. Regenerate after adding/changing keys: `flutter gen-l10n`
4. Supported locales: `en`, `pl` — add new locale by creating `app_{locale}.arb`

**Key naming:** `feature_action` or `feature_section_label` (snake_case, no dots — ARB keys are camelCase in Dart output).

## Shared Widget Catalog

**Do not duplicate code.** Before writing any widget, check this catalog. If a shared widget exists, use it. If the same pattern appears twice, extract it to `lib/core/widgets/` and use it everywhere — duplicating the style of an input, button, or card is a bug.

### Core widgets — `lib/core/widgets/`

| Widget | File | Purpose / key params |
|--------|------|----------------------|
| `AppScreen` | `lib/core/widgets/app_screen.dart` | Gradient background + transparent Scaffold. `.titled(title, subtitle, actions, body)` for list tabs; `.appBar(appBar, body)` for pushed detail screens; default `(header, body)` is legacy. Also `floatingActionButton`, `endDrawer` |
| `AppHeaderSurface` / `AppDetailTabs` | `lib/core/widgets/app_header_surface.dart`, `app_detail_tabs.dart` | Shadow-free gradient header with separator; full-width framed detail tabs with neutral active outline and overflow scrolling |
| `ListScreenHeader` | `lib/core/widgets/list_screen_header.dart` | In-body title row used by `AppScreen.titled` (owns the `headerGap` below the title). Params: `title`, `subtitle`, `actions` |
| `AppSearchField` | `lib/core/widgets/app_search_field.dart` | Search input (wraps `OnboardingTextField`) with optional filter toggle (`tune` icon). Params: `controller`, `hint`, `onChanged`, `filterActive`, `onToggleFilter`, `trailing` (another control in the `tune` position) |
| `SkeletonBox` | `lib/core/widgets/skeleton_box.dart` | The only skeleton primitive — never reimplement the opacity loop. Params: `height`, `borderRadius` (default 12), `delay` (stagger) |
| `SetupCard` | `lib/core/widgets/setup_card.dart` | Shared device-setup card surface, title, description paragraphs and action column. AutoFill/biometric owners supply copy, actions and optional warning border; no lifecycle logic |
| `CardActionFooter` + `CardFooterAction` | `lib/core/widgets/card_action_footer.dart` | Compact card actions shared by Inbox/Sharing/grants: top separator, no distinct fill, 44dp text/icon actions; separate from form footers |
| `AppActionFooter` | `lib/core/widgets/app_action_footer.dart` | Pinned full-width action band; symmetric 12dp action padding plus remaining bottom SafeArea. Host owns keyboard resizing; do not add a second navigation inset. Inside `AppSheetFrame` it uses the settings-drawer footer gradient instead of `cardFill` |
| `AppSheetFrame` | `lib/core/widgets/app_sheet_frame.dart` | Canonical modal bottom-sheet chrome: `AppHeaderSurface` header (drag handle, 16/w700 title, optional 13px subtitle 8dp below, close/trailing) with separator, internally scrolling body over canvas grain, optional pinned footer. Footer owns the bottom safe area (a `scrollable: false` body owns its own); the frame adds keyboard inset once. Short screen + large text + keyboard scrolls the header with the body. Params: `title`, `subtitle`, `body`, `footer`, `showClose`, `onClose`, `headerTrailing`, `bodyPadding`, `scrollable` (false when the body owns a list/grid) |
| `SheetActionButtons` | `lib/core/widgets/sheet_action_buttons.dart` | Cancel (1×) + Confirm (2×) `AppActionFooter` for `AppSheetFrame.footer`; a positive Confirm is a transparent `ApproveActionButton` like Cancel. Params: `onCancel`, `onConfirm`, `confirmLabel`, `confirmColor`, `cancelLabel`, `busy`, `equalActions` (equal widths and natural equal heights, minimum 44; Confirm stays primary), `confirmIcon` (positive Confirm only; null = label alone) |
| `AppMenuSheet` | `lib/core/widgets/app_menu_sheet.dart` | `showAppMenuSheet<T>({title, items})` — native bottom-sheet action menu (the mobile "⋯" popover). `AppMenuItem<T>(value, icon, label, trailing?, danger, dividerBefore)`. Use for row/overflow menus instead of hand-rolling a sheet |
| `WarningZone` | `lib/core/widgets/warning_zone.dart` | Amber counterpart of the Danger Zone on `ActionZone`: neutral card, amber outline, inline `Warning Zone | title` heading (label amber, title onSurface), muted message below; no icon or tinted fill. Params: optional `title` (sentence case; omit when it would only say "Warning"), `message`. `WarningZoneField(field, warning)` puts a 48dp amber triangle after a dropdown while a risky value is chosen; the zone starts collapsed and the triangle toggles it below the field |
| `AppRecordRow` | `lib/core/widgets/app_record_row.dart` | Shared compact resource identity row: 40dp leading slot, name/subtitle, optional status/action; use inside AppRecordList |
| `ConfirmationSheet` | `lib/core/widgets/confirmation_sheet.dart` | Shared destructive confirmation layout on `AppSheetFrame` with SheetActionButtons; owner keeps mutation and confirmation semantics |
| `AppRecordList` | `lib/core/widgets/app_record_list.dart` | Lazy continuous record list with one neutral surface and full-width row separators; compact Entries and Agents reuse it |
| `StatusBadge` | `lib/core/widgets/status_badge.dart` | Canonical compact neutral outlined chip, optional icon (or `leading` identity mark, with opt-in `separated` full-height icon divider used by audit chips) and semantic text color. Used by grant/team/role/import/plan labels; FilterChip and ChoiceChip use the matching AppTheme chip theme. Features own localization/status mapping; no tinted fill or pill shape |
| `ApproveActionButton` | `lib/core/widgets/approve_action_button.dart` | Full-width neutral outlined approve CTA with green text. Params: `label`, `onPressed`, `icon` (null = label alone), `isLoading`, `height` (default 44), `transparent` (next to an outlined Cancel in a sheet footer) |
| `AppToggle` | `lib/core/widgets/app_toggle.dart` | Compact 32×18 pill toggle (brandRed when ON). Params: `value`, `onChanged` (null = locked/dimmed) |
| `AppFab` | `lib/core/widgets/app_fab.dart` | Brand-red 44×44 FAB with shadow, zero elevation. Params: nullable `onPressed` (disabled while busy), `tooltip`, `icon` (add by default; share/edit in Entry details). `.shell` includes the established shell right/bottom inset |
| `AppFabToast` | `lib/core/widgets/app_fab_toast.dart` | Shell action slot: sequential FAB fade-out → localized hint → current FAB return; latest hint wins, supports reduced motion |
| `AppFormSection` | `lib/core/widgets/app_form_section.dart` | Initially collapsed form group with current-choice summary; opens for a new error and retains feedback when collapsed. Params: `label`, `summary`, `child`, `error` |
| `AppEmptyState` | `lib/core/widgets/app_empty_state.dart` | Centered icon, title, optional hint and optional primary action; shared by empty Vault Entries and Sharing. |
| `CardActionFooter` / `CardRevokeButton` | `lib/core/widgets/card_action_footer.dart` | Shared transparent card-footer band and compact revoke action, used by Grant and Entry-sharing cards. |
| `SheetDragHandle` | `lib/core/widgets/sheet_drag_handle.dart` | The 36×4 rounded pill at the top of a modal sheet; `AppSheetFrame` includes it |
| `FabRegistrar` | `lib/core/widgets/fab_registrar.dart` | 0×0 widget that claims the shell FAB slot for the current page. Param: `fab` (null = suppress a covered page's leaked FAB) |
| `AppBarTitle` | `lib/core/widgets/app_bar_title.dart` | Canonical pushed-screen AppBar title: 16/w700 name + optional 11px subtle subtitle (ellipsised). Params: `title`, `subtitle` (null/empty ⇒ title only). Use in every `AppBar(title:)` — never hand-roll the `Column(start, [Text, Text])` |
| `AppDropdownField` | `lib/core/widgets/app_dropdown_field.dart` | 44px bordered dropdown matching `OnboardingTextField` height, text start and suffix-icon position, generic `<T>`. Params: `label`, `value`, `items`, `onChanged`, `hint`, `enabled`, `filled` |
| `AppAutocompleteField` | `lib/core/widgets/app_autocomplete_field.dart` | Type-to-search autocomplete backed by `OnboardingTextField`, generic `<T extends Object>`. Params: `label`, `initialText`, `options`, `displayString`, `onSelected`, `onTextChanged` |
| `AuthShieldSurface` + `AuthShieldBackdrop` | `lib/core/widgets/auth_shield_surface.dart` | Shield anchor and canvas-level grain/bloom behind auth controls, outside form scroll clips; light soft-b10, dark subdued graphite. BrandHero/ AuthBrandBackground compose them. |
| `BrandHero` | `lib/core/widgets/brand_hero.dart` | Logo + "Palladin.io" wordmark (`.io` always brandRed). Param: `textColor`; static `BrandHero.textColorFor(brightness)` |
| `AuthBrandBackground` + `AuthContentWidth` | `lib/core/widgets/auth_brand_layout.dart` | Shared auth/confirmation frame: regular background plus brand glow, and centered 320px content width after the minimum screen gutters. Use with `AuthBrandHeader` so auth screens do not drift |
| `AuthLegalFooter` | `lib/core/widgets/auth_legal_footer.dart` | Localized Terms + Privacy footer for login and registration; opens the matching EN/PL palladin.io pages |
| `IconColorBrowserSheet` | `lib/core/widgets/icon_color_browser_sheet.dart` | Full icon + color picker bottom sheet. Params: `icons`, `colorOptions` (empty = icon-only, presets keep their own colour), `initialIconKey`, `initialColor`, `title`, `confirmLabel`, `leadingTile`, `onPickCustom` |
| `EntityIconFrame` | `lib/core/widgets/entity_icon_frame.dart` | Shared Agent/Entry/Vault identity tile matching web and extension: 10dp radius, neutral `cardFill`, 1.5dp border in the glyph/initials colour; an `image` fills the tile without a border; `framed: false` drops fill and border for inline marks such as audit chips. Never tint the fill or add a second frame |
| `IconPickerGrid` | `lib/core/widgets/icon_picker_grid.dart` | Grid of selectable icon tiles (used inside `IconColorBrowserSheet` and vault/entry/agent pickers). `IconPresetTile`/`ImagePresetTile`/`IconMoreTile` render on `EntityIconFrame`; `IconChoiceTile` is the same selectable slot for an owner-built identity (e.g. Agent initials as the default `leadingTile`); selection is a neutral 2dp ring, and choosing a preset adopts its own colour |
| `MultiSelectDropdown` | `lib/core/widgets/multi_select_dropdown.dart` | Multi-select with chips, generic `<T>` (used in audit filter sheets) |
| `UploadIconButton` | `lib/core/widgets/upload_icon_button.dart` | Upload button with brandRed gradient shimmer label. Param: `onPressed`, upload state |
| `AppTheme` | `lib/core/theme/app_theme.dart` | Single light/dark ThemeData composition shared by production and the offline mobile preview; pins standard (phone) `visualDensity` so the desktop-hosted preview matches devices |
| `AppCanvasBackground` | `lib/core/widgets/app_canvas_background.dart` | Authenticated neutral canvas with grain; reuse through AppScreen/AppShell, keep cards opaque |
| `ActionZone` / `CompactDangerZone` | `lib/core/widgets/action_zone.dart` | Shared semantic card; compact Entry/Vault/Agent/API-key danger actions use a neutral border, inline title and trailing icon. Owners retain permission gates and confirmation flows |
| `InfoZone` | `lib/core/widgets/info_zone.dart` | Neutral `ActionZone` (card border, plain-text `Information | heading`) that informs without alarming, e.g. Agent key protection at approval. Web parity with `InfoZone` |
| `AppBrandBackground` | `lib/core/widgets/app_brand_background.dart` | Shared full-screen authentication surface: white bloom over the light radial background, neutral glow in dark. `AuthBrandBackground` delegates to it |
| `BrandGrainOverlay` | `lib/core/widgets/brand_grain_surface.dart` | Cached decorative raster tile with pointer-transparent radial fade; colors from `AppColors` |
| `BrandGrainSurface` | `lib/core/widgets/brand_grain_surface.dart` | Opaque navigation background with static neutral grain below content; `subtle` softens drawer grain |
| `BrandTabIndicator` | `lib/core/widgets/brand_tab_indicator.dart` | Shared theme-aware outline for selected detail tabs; pass `color: AppColors.onSurface(brightness)` and use whole-tab indicator size with a 4dp inset |
| `PrimaryButtonGlow` | `lib/core/widgets/primary_button_glow.dart` | Shared decorative brand shadow for enabled primary actions; no shadow while disabled/loading |
| `AppSegmentedControl<T>` | `lib/core/widgets/app_segmented_control.dart` | Shared 44px under-title segment track with neutral selected outline and optional count badges; used by Inbox and Vaults / Entries |
| `PrimaryButton` | `lib/core/widgets/primary_button.dart` | Brand-red full-width 44px CTA with loading state and subtle brand glow |
| `AccentButton` | `lib/core/widgets/accent_button.dart` | Full-width 44px neutral outline action, matching API-key Copy: onSurface label/border, no red fill or glow |
| `AppActionFooter` | `lib/core/widgets/app_action_footer.dart` | Full-width form/action footer surface with top border and safe-area bottom padding; accepts a single CTA or a paired action row |
| `CompactPrimaryButton` | `lib/core/widgets/compact_primary_button.dart` | Compact inline primary CTA matching onboarding checklist actions. Params: `label`, `onPressed`, optional colors/loading/minimum width |

### Cross-feature widgets (live in a feature, reused by 2+ features)

These belong conceptually to `core` but currently sit in a feature folder. Reuse them as-is — do not duplicate.

| Widget | File | Purpose / reused by |
|--------|------|---------------------|
| `OnboardingTextField` + `FieldFeedbackSlot` | `lib/features/onboarding/presentation/widgets/onboarding_text_field.dart` | Primary 44px text input with label, border, and animated feedback slot below the input. Used by every feature with a form field (auth, onboarding, vault settings, recovery) |
| `EntriesListView` | `lib/features/vault/presentation/widgets/entries_list_view.dart` | Shared global Entries and AutoFill screen: header/search/scroll/optional footer; owners supply data and actions |
| `EntryFieldRow` | `lib/features/vault/presentation/widgets/entry_field_row.dart` | Shared value/copy/reveal row. `.labeled(text)` matches extension read-only fields: label above value, no leading glyph, sans-serif text, actions centered at right; container owns full-width separators. |
| `EntryListCard` | `lib/features/vault/presentation/widgets/entry_list_card.dart` | Shared Entry row/reveal panel. Simple global/per-Vault lists: name + account/Vault fallback, 40dp icon, 16dp vertical padding, row opens Details; sharing lives in Details. Selection forms retain their account identity and selection behavior. Never duplicate with ListTile. |
| `EntryTypeFilter` | `lib/features/vault/presentation/widgets/entry_type_filter.dart` | Type chips behind the search field's `tune` toggle; shared by the global and per-Vault Entry lists |
| `PasswordSecurityCheckController` + `resolvePasswordSecurityFeedback` + `PasswordSecurityStatusLine` | `lib/features/auth/presentation/widgets/password_security_status.dart` | Shared debounced HIBP state, presentation resolver, and compact one-line renderer. Registration reuses the resolver in its pinned copy; master-password screens use the line widget. Never duplicate breach-check state or message precedence |
| `AuditLogList` | `lib/features/audit/presentation/widgets/audit_log_list.dart` | One bordered audit list surface: lazy `.sliver` for Global/Vault/Entry feeds, regular constructor for bounded Home recent activity; reuses AuditLogRow |
| `AppBottomNav` | `lib/features/shell/presentation/widgets/app_bottom_nav.dart` | 5-slot bottom navigation bar with badge counts (used by `AppShell`) |
| `AgentAvatar` | `lib/features/agents/presentation/widgets/agent_avatar.dart` | Agent identity tile on `EntityIconFrame`: uploaded icon edge to edge, else glyph in `iconColor`/glyph default, else initials (letters/digits, one per word, max two) tinted from `agentId` with the web/extension palette. Reused by grants (`OrgGrantCard`) + notifications (`NotificationCard`); `framed: false` gives the frameless 14dp mark used in audit chips |
| `VaultIcon` / `EntryListIcon` | `lib/features/vault/presentation/widgets/vault_card.dart`, `entry_list_icon.dart` | Vault and Entry identity tiles (uploaded image or preset glyph in its colour) on `EntityIconFrame`; `size` + `framed: false` for audit chips |
| `AgentStatusBadge` | `lib/features/agents/presentation/widgets/agent_status_badge.dart` | Outlined status badge (pending/active/deactivated), composed from `StatusBadge`. Used by `AgentCard` and the Agent detail header |
| `ApiKeyStatusBadge` | `lib/features/api_keys/presentation/widgets/api_key_status_badge.dart` | Outlined status badge (active/revoked), composed from `StatusBadge` |
| `AgentCard` | `lib/features/agents/presentation/widgets/agent_card.dart` | Tappable agent identity/type/status row; lifecycle dates belong in Details |
| `AgentKeyProtectionHint` + `agentKeyProtectionText` | `lib/features/agents/presentation/widgets/agent_key_protection_row.dart` | Localized key-protection tier (Hardened/Convenience) and tap-to-explain Tooltip. Used by Agent details and Agent approval (not grant approval); informational only, never a grant restriction |
| `InlineLink` | `lib/core/widgets/inline_link.dart` | Makes a name or avatar inside a card open what it names. Used by `GrantDetailRow`, `NotificationCard` |
| `GrantDetailRow` | `lib/features/grants/presentation/widgets/org_grant_card.dart` (exported) | Fixed 76px label column + value text row. Used by `OrgGrantCard`, `NotificationCard` |
| `EmergencyKitStep` | `lib/features/secret_key/presentation/widgets/emergency_kit_step.dart` | Mandatory save-your-Emergency-Kit step (local PDF + share sheet, confirm before Continue). Reused by registration and recovery |

### Widgets to extract (missing shared widgets)

These patterns are duplicated and have **no** shared widget yet. Extract to `lib/core/widgets/` when next touching the affected code, then replace all instances. **Do not add another copy.**

- Read-only metadata reuses `EntryFieldRow.labeled`; do not introduce a second label/value row style.
- **Empty cards (×3)** — `_AgentsEmpty` (agents_page), `_KeysEmpty` (api_keys_page), `_EmptyCard` (notification_center_page) → extract `ListEmptyCard({icon, title, hint})`.

### Skeleton reimplementations to replace

`SkeletonBox` is the canonical primitive, but two screens still ship their own `StatefulWidget` + `AnimationController` + `Tween(0.4, 0.85)`: `vault_list_page.dart` (`_SkeletonCard`) and `vault_entries_tab.dart` (`_SkeletonRow`). Replace both with `SkeletonBox(height: X, delay: Duration(milliseconds: i * 80))`.

### Screen titles — ALWAYS left-aligned

**Every screen title sits on the LEFT edge of the AppBar/header — never centered.** This is a hard product rule.

- **Pushed screens** (`AppScreen.appBar`): `AppBar` MUST set `titleSpacing: 0` **and** `centerTitle: false` — without `centerTitle: false` iOS silently centers the title. Title widget = shared `AppBarTitle(title:, subtitle:)` (16/w700 + 11px subtle subtitle, e.g. screen name + vault name). Never hand-roll the title `Column`.
- **Top-level tabs**: `AppScreen.titled(...)` (in-body `ListScreenHeader`, inherently left-aligned).
- Decorative/context icons (e.g. the red upload glyph on the Import wizard) go on the **right** as `actions:` (padded `AppSpacing.screenH` from the edge) — never above/inside the body header.

### Form action footers — ALWAYS pinned

Create and edit forms use the same pinned action-footer pattern. The form fields scroll independently in an `Expanded` scroll view; the primary Save/Create action stays in a separate footer at the bottom of the screen.

- The footer must span the full available width and remain visible while the form scrolls or the keyboard changes the viewport.
- Use `AppActionFooter`: `AppSpacing.screenH` horizontally and equal `AppSpacing.md` padding above and below the action, plus the remaining bottom safe-area inset exactly once. The system inset must not consume the visual padding; the host owns keyboard resizing.
- Use `AppColors.cardFill(brightness)` with a top border in `AppColors.navBorder(brightness)`.
- Reuse the same feature action widget (for Entry forms: `EntrySaveButton`) in both create and update flows. Do not place a second Save/Create button inside the scrollable form body.
- Create and update screens for the same resource must have visually and structurally identical footers unless a product requirement explicitly says otherwise.

### Reuse rules

1. **Colors** — only `AppColors.*` (`lib/core/theme/app_colors.dart`). Never `Color(0x..)`, `Colors.white`, or a hex literal anywhere outside that file.
2. **Spacing** — only `AppSpacing.*` (`lib/core/theme/app_spacing.dart`). No bare numbers in `SizedBox`, `EdgeInsets`, separator gaps, or `Wrap` spacing. Non-spacing dimensions (icon/font sizes, radii, border width, fixed component sizes like the 36×4 drag handle) stay raw.
3. **Screens** — top-level list tabs use `AppScreen.titled(...)`; pushed detail screens use `AppScreen.appBar(...)`. Never hand-roll `Container(gradient) + Scaffold(transparent)`.
4. **Skeletons** — use `SkeletonBox`; never reimplement an `AnimationController` opacity loop.
5. **Sheets** — every titled modal bottom sheet uses `AppSheetFrame` (header separator, pinned footer); footer actions via `SheetActionButtons` or an `AppActionFooter`. An untitled `AppMenuSheet` has no header or actions and keeps only the drag handle and rows. Never hand-roll a handle, header or footer band.
6. **Inputs** — `OnboardingTextField` for text, `AppSearchField` for search, `AppDropdownField` for dropdowns, `AppAutocompleteField` for autocomplete. Never re-style an input inline.
7. **Buttons** — `PrimaryButton` for the primary CTA, `ApproveActionButton` for approve actions, `AppFab` for floating actions. Never build a bare `ElevatedButton` with inline brand styling.

**Accent means neutral outline, not destructive red.** Use `AccentButton`: transparent background, `AppColors.onSurface(brightness)` text and border (light in dark mode, dark in light mode), matching the API-key Copy action. Red tinted fill/border belongs to destructive actions, not the accent variant. Do not substitute `PrimaryButton` for accent. Paired text-only actions such as Copy and Share must both remain without icons.

For the sharing-link ready screen, pin an `AppActionFooter` below the centered message: Share (accent) left, Copy (primary) right, equal widths. Use `height: null` for paired buttons inside an `IntrinsicHeight` row so scaled labels can grow together above the 44px minimum; loading must preserve label geometry.

## Theming & Colors

**Theme mode:** The app supports both light and dark mode. Default is dark. User can change it in settings — preference is persisted. Never hardcode `ThemeMode.dark` permanently; use the stored user preference.

**Color palette:** All colors must be defined in `lib/core/theme/app_colors.dart` (`AppColors` class). Never use inline color literals elsewhere in the codebase — always reference `AppColors.*`.

| Constant | Value | Usage |
|----------|-------|-------|
| `AppColors.darkBackground` | `#15171B` | Dark scaffold background — deep graphite |
| `AppColors.darkSurface` | `#191C20` | Dark elevated surfaces |
| `AppColors.mobileSurface` | `#191C20` | Graphite card background (vault list/detail) |
| `AppColors.lightBackground` | `#E8EAED` | Light scaffold background — warm cream |
| `AppColors.lightSurface` | `#FFFFFF` | Light elevated surfaces |
| `AppColors.brandRed` | `#E54645` | Primary/interactive color: "Vault" wordmark, errors, primary buttons, links, Retry, **active/focused inputs**, loaders. Neutral accent buttons use `onSurface`, not brandRed. |
| `AppColors.positiveAccent` | `#10B981` | Success / positive green — password-strength "strong/veryStrong", positive states. **Same green as web (`--cv-success`); web↔mobile parity. NEVER use teal (`#48ECDF`) or `#2EC4B6` as the success green.** |
| `AppColors.onBrandRed` | `#FFFFFF` | Text/icons on brandRed backgrounds (`onPrimary`, `foregroundColor`) |

Brightness-aware semantic colors are static methods (`AppColors.onSurface(brightness)`, `cardFill(brightness)`, `modalBackground(brightness)`, etc.), not consts. The full background is `AppColors.backgroundGradient(brightness)`.

**Common violations to avoid:**
- `Colors.white` — use `AppColors.onBrandRed`
- `Colors.white.withValues(alpha: x)` — add a named constant to `AppColors`
- `Color(0xFFxxxxxx)` — always add to `AppColors` with a descriptive name
- `onPrimary: Colors.white` in `ThemeData` — use `AppColors.onBrandRed`

**Monospace text:** use `fontFamily: AppFonts.monospace` with `fontFamilyFallback: AppFonts.monospaceFallback` (`lib/core/theme/app_fonts.dart`); a bare `'monospace'` family does not exist on iOS.

**Audit Log colors:** roles map to `AppColors`: `positiveAccent` (#10B981 success), `vaultPeach` (#FFAB87 = pending / `grant.requested`), `vaultBlue` (#60A5FA info), `brandRed` (danger), `textTertiary` (#8A95A6 neutral). Consumed in `lib/features/audit/.../audit_log_format.dart`. Web ↔ mobile parity required; `agent.enrolled` = vaultBlue, `agent.reactivated` = positiveAccent.

## Spacing

**All spacing goes through `AppSpacing.*` (`lib/core/theme/app_spacing.dart`) — never a bare number.** This is the spacing analogue of `AppColors`: gaps and paddings (`SizedBox` height/width, `EdgeInsets`, `separatorBuilder` gaps, `Wrap` spacing) must reference a token. Only non-spacing dimensions stay raw: icon/font sizes, `BorderRadius`/`Radius`, border `width`, `strokeWidth`, and fixed component sizes (avatars, drag handles, button heights, spinners).

**Top-level list tabs (Vaults, Agents, Inbox) MUST use `AppScreen.titled(title:, subtitle:, actions:, body:)`** — never a Material `AppBar`. The title renders via the shared `ListScreenHeader` **inside the body**, so the title→content rhythm is pixel-identical on every tab. A Material `AppBar` adds its own toolbar height + vertical centering, which makes the title→content gap differ from Vaults — that is a bug, not a style choice. `AppScreen.appBar(...)` is reserved for **pushed** screens that need a back button (detail pages); the plain `AppScreen(header:)` is legacy. Keep any `FabRegistrar` (`fab: null` to suppress a leaked FAB) passed via `floatingActionButton:`.

### Under-title control row — fixed size & alignment

The first control under the title (search bar **or** segment toggle) is a **single contract**, enforced so it can't drift:

- **Left/right edge:** horizontal `AppSpacing.screenH` (20) — the same gutter as the search bar. The segment toggle must align flush with the search bar.
- **Height:** `AppSpacing.controlHeight` (44). `AppSearchField` and the segment toggle are both this tall. Never hardcode a control height — reference `controlHeight`.
- **Title → control:** `headerGap` (12, owned by the scrolling content). **Control → content:** `fieldGap` (12).
- **Overflow / "more" actions** (when a tab strip has extra destinations, e.g. Inbox → Grants/Preferences) go in a trailing button at the **end of the segment row**, sized `controlHeight × controlHeight`, styled like the segment track — not hidden in an AppBar kebab. Pattern: `Row(children: [Expanded(toggle), SizedBox(sm), _OverflowButton])`.

### Control scrolls WITH the content — only the title is pinned

Product exception: the Entries / Vaults library switch is a compact icon control
in the shared header's trailing actions, beside the title and count. It is
pinned with that header; search remains the first scrolling sliver. Do not add
a separate under-title segment row for this library.

On a list screen the search bar **and** the segment toggle row **scroll together with the list** — they are the leading slivers of one `CustomScrollView`, never pinned above a separate `Expanded(scroll)`. **Only the title** (via `AppScreen.titled`) stays pinned. Canonical reference: `vault_list_page.dart` → `CustomScrollView(slivers: [SliverToBoxAdapter(AppSearchField), …])`.

**Why:** a pinned control over a separate scroll area exposes a strip of background between the control and the list during an upward overscroll/bounce. Keeping the control inside the same scrollable makes it simply scroll away with the content, so no gap can appear.

**Pattern for every list screen:**
- `AppScreen.titled(... body: <scroll view that includes the control as its first sliver>)`.
- Inbox: the segment row + overflow button **and** the search field are a single leading `SliverToBoxAdapter`; pagination (`ScrollEndNotification` → `loadMore`) wraps the whole `CustomScrollView`.
- Per-state content (skeleton / error / empty / list) renders as **slivers below the control** — `SliverList.list` for skeleton/error cards, `SliverFillRemaining(hasScrollBody: false)` for centred empty/search-empty states, `SliverList.separated` for the cards.
- A tab that is not itself an `AppScreen` (e.g. `vault_entries_tab.dart`) follows the same rule inside its host's scroll area: search is the first sliver of the tab's own `CustomScrollView`.

**Never** put a search bar or segment row in a `Column` above an `Expanded(child: <scroll>)` on a list screen — that is the gap bug, not a style choice.

### Tokens

| Token | Value | Use |
|-------|-------|-----|
| Raw scale | `xxs`=2, `xs`=4, `sm`=8, `md`=12, `lg`=16, `xl`=20, `xxl`=24, `xxxl`=32 | fall back here only when no semantic token fits |
| `screenH` | 20 | screen horizontal padding (the only screen gutter) |
| `headerGap` | 12 | list header → first scrolling control; detail tabs use section (16) |
| `section` | 16 | between sections (vertical) |
| `fieldGap` | 12 | input↔input, search → content |
| `cardGap` | 10 | between cards / list separators |
| `cardPadding` | 14 | card internal padding |
| `innerGap` | 8 | elements inside a card |
| `chipGap` | 6 | between chips |
| `screenBottom` | 32 | last element → bottom (non-scrolling) |
| `listBottom` | 96 | legacy list FAB clearance; new overlay details use AppFab.scrollClearance, no-FAB feeds use section |
| `controlHeight` | 44 | height of an under-title control (search bar, segment toggle, overflow button) |

Prefer the semantic token over a raw step when one fits the context.

## Loading States — Skeleton Pattern

**Rule:** Skeletons replace **only the list/content area** — the pinned **title** (via `AppScreen.titled`) stays visible during loading. The skeleton renders as a **sliver inside the same `CustomScrollView`** as the (scrolling) search bar / segment row, matching the Vaults pattern. On a list screen the search bar is **not** separate static chrome above the content — it scrolls with the list (see "Control scrolls WITH the content" above), so during loading it sits as the first sliver and the skeleton slivers follow it. It is acceptable for the search bar to scroll off with the rest of the content, exactly as Vaults does.

```dart
// ✅ Correct — one CustomScrollView; title pinned by AppScreen.titled,
//    search + skeleton are slivers that scroll together.
AppScreen.titled(
  title: ...,
  body: CustomScrollView(
    slivers: [
      SliverToBoxAdapter(child: AppSearchField(...)),  // scrolls with content
      ...switch (state) {
        Loading() => const [_SkeletonSliver()],
        Loaded()  => _loadedSlivers(...),
      },
    ],
  ),
)

// ❌ Wrong — pinned search above a separate Expanded(scroll): overscroll
//    exposes a background strip between the search bar and the list.
Column(children: [AppSearchField(...), Expanded(child: switch (state) { ... })])
```

**Examples:**
- `vault_list_page.dart`: `_SkeletonList` rendered inside the loaded scroll view; title pinned above it.
- `agents_page.dart`: `_AgentsSkeletonSliver` after the search `SliverToBoxAdapter`.
- `vault_entries_tab.dart`: `_LoadingSliver` after the search `SliverToBoxAdapter`.
- `notification_center_page.dart`: `_SkeletonSliver` after the leading segment-row + search header sliver.

**Skeleton widget pattern:** reuse `SkeletonBox`, including its optional stagger delay. Never create another opacity animation controller in a screen.

## Error Handling

### Typed error enums in the service layer
Service-layer errors must use typed enums — not plain `Exception` with a hardcoded English string:

```dart
enum VaultIconUploadErrorKind { networkError, serverError, fileTooLarge }

class VaultIconUploadException implements Exception {
  final VaultIconUploadErrorKind kind;
  const VaultIconUploadException(this.kind);
}
```

Translate the enum to user-facing text **at the presentation layer** (where `BuildContext` is available), never inside the service or repository. This pattern is already established for auth errors (`AuthServerErrorKind`).

### Security-sensitive cleanup
When holding a copy of a sensitive value (private key bytes, decrypted payload) use `try/finally` to zero it out:

```dart
final keyCopy = Uint8List.fromList(privateKey);
try {
  // use keyCopy
} finally {
  keyCopy.fillRange(0, keyCopy.length, 0); // zero-out before GC
}
```

This applies to any crypto operation in `data/services/`. Do not return early from a function that holds a key copy without zeroing in the finally block.

## Analytics (PostHog)

```
mb:{module}:{event}
```

Mobile tracks **UI-only** events — page views, biometric usage, push taps. Business logic events are tracked by backend.

## Maintaining this file

This file is **always loaded** into context, so keep it lean. Only guidance useful in **every** iteration belongs here — the shared widget catalog, tokens (`AppColors`/`AppSpacing`), screen/skeleton/error conventions, the reuse rules.

- **Deep or concern-specific guidance** (per-feature structure, cubits, cross-feature deps, architecture smells) lives in `docs/architecture/` — the per-feature docs under `docs/architecture/features/`. Add a **one-line pointer** from this file rather than inlining the detail.
- **Extend this file autonomously** as conventions emerge: a new shared widget, a renamed/changed token, or a new screen contract → add it to the catalog or the relevant section in the same PR that introduces it.
- **PR reviewers must check whether a code change requires updating `AGENTS.md` or a `docs/architecture/` doc** (new shared widget, changed token/convention, new feature). Doc drift is a review finding.
- `AGENTS.md` and `CLAUDE.md` are intentionally maintained as complete, byte-for-byte identical copies by product-owner decision. Every instruction change must update both files in the same commit and verify them with `cmp`.

## Interactive mobile preview

`design/mobile/main.dart` uses the production router/pages/widgets with memory-only
fixtures. Run `./design/mobile/serve.sh 5461` and see
`docs/design/mobile-ui-alignment.md` for supported flows and native limitations.
Update fixtures and verify the real affected screens before proposing UI changes;
do not replace them with a separate single-screen component demo.

The browser preview uses a fitted 390×844 phone viewport with matching MediaQuery
and safe insets. Do not merely constrain width while retaining desktop geometry.

### Entry edit navigation

Entry Edit opens as a full-screen root Navigator route, like Add Entry, above
the shell navigation. Reuse EntryDetailsTab's form and shared AppActionFooter;
do not add a second form implementation. Save returns the updated Entry and
refreshes Details; cancel returns without saving. Read-only Sign-in methods
have no Add action. Unlocked read-only TOTP shows the live code and Copy;
the seed remains hidden and normal lock/background cleanup still applies.

### Visual symmetry and floating actions

Symmetric spacing is a required UI invariant, not optional polish. Use the same
section gap between related cards and between the final card and a floating
action at the scroll limit. Match horizontal edges, action sizes and baselines
to the established Entry Details components; verify the real screen at both
scroll extremes.

Entries Add is the reference height for all FABs. A FAB overlays the full-height
scroll viewport: never shorten the viewport or insert a non-scrollable bottom
lane for it. Use AppFab.scrollClearance(context) as the content bottom padding
on overlay-FAB details so the final card ends one AppSpacing.section above the
button. The surrounding area remains scrollable; only the button intercepts taps.
