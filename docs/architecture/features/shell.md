# shell

Navigation shell: bottom nav, FAB ownership stack, settings end-drawer.

Inbox-only sharing receipts are repaired by the app-owned
`NotificationForegroundRepair`, not by a shell-specific timer or new push.
The existing singleton Inbox supplies the navbar badge. Repair is immediate on
ready foreground context, then bounded to 30 seconds and one in-flight request
per session generation; see [notifications](notifications.md). Existing tab-tap,
resume and SignalR refresh paths remain supported by the same fenced Cubit.

- **State:** `LibraryViewCubit` restores and saves the non-sensitive device-local Entries/Vaults preference through `UserPreferences`. `AppShellScope` (an `InheritedWidget`) lets descendants open the settings drawer and register a FAB.
- **Pages:** `AppShell`, `FabOwnershipStack`, `PlaceholderPage`. **Widgets:** `AppBottomNav` (5 slots + badge counts), `SettingsDrawer`.
- **Layering:** presentation only — no data/domain (it is pure navigation chrome).
- **Library destination:** the first bottom item is Entries (key icon) and opens
  the last explicitly selected library view, defaulting to `/entries` until a
  choice is saved. The preference survives app restart, like theme and locale;
  it stores only `entries` or `vaults`, never Entry/Vault data. Restoring it does
  not override explicit deep links or a newer selection. `/vaults` and its detail routes keep that item selected;
  Vaults remains available through the library's shared segment control.
- **FAB ownership:** any page that shows a FAB registers it via `FabRegistrar` (pass `fab: null` to suppress a leaked FAB from a covered page). The shell renders the registered FAB in one place.

`AppShellScope.showFabToast` routes library hints through shared `AppFabToast`
in the shell action slot, not through ScaffoldMessenger's above-FAB layout.
The action fades out over 150 ms, the hint fades in and stays for four seconds,
then the hint fades out before the current action returns. Rapid requests
replace the earlier hint, leaving the library cancels it, and disposal cancels
its timer. Reduced motion skips fades. The hint is a semantic live region;
its localized close button cancels the timer and returns the FAB with the same
transition. The toast uses theme-aware opaque `modalBackground`, `onSurface`
text and a subtle border, rather than the default inverse snackbar palette.
hidden/fading actions cannot receive taps. `AppFab.shell` shares the existing
4px right / 8px bottom inset relative to the shell's standard FAB position.

The scrollable settings drawer groups destinations under Organization and
Account. It derives visibility from the authenticated permission mask: Team and
General remain visible to every member, while Permissions, API Keys and Audit
Logs are omitted when the caller lacks the corresponding read permission.
Billing is an explicit placeholder. Security consolidates password and TOTP;
Data Import links to the existing local import flow. Session actions (lock and
sign out) remain separate from settings destinations. Drawer navigation uses
the centralized `AppRoutes` paths; route guards independently enforce the same
authorization rules.

**Cross-feature deps:** hosts all tab features (vault, agents, notifications).
Settings drawer routes to settings, API keys, and audit. Descendants open the
drawer via `AppShellScope.of(context)` — never mount a duplicate `endDrawer`.

The public `/share` receiver is outside the authenticated shell. Its app-owned
ingress navigates using only that constant route; the secret capability stays in
the bounded RAM handoff, never route state. It permits guest/locked/new-account
reception but grants no Vault access. Closing disposes local reception and returns
to `/` through normal guards. Native interception is wired on both platforms;
device/domain acceptance and account/save continuation remain pending;
see [Entry sharing](entry-sharing.md).

## Home refresh lifetime

The singleton `DashboardCubit` refreshes on each Home page mount. Returning
from another tab keeps its resolved content visible while audit, pending-grant
and onboarding requests finish. Initial loads, retries after an error, and
changes of user or audit permission show skeletons. The app's lock/logout
boundary clears Home's memory-only projections and invalidates pending loads;
no Home content is persisted. Superseded loads cannot replace the current
activity source or publish an old result. Local checklist dismissal and
notification-step actions also invalidate pending loads so an older response
cannot undo the user's choice. Refresh errors retain the existing
explicit error/retry behavior. Loads after grant mutations remain independent
so a return-tab refresh cannot absorb a required post-mutation refresh.

## Brand surfaces

`AppScreen` and the shell share the background renderer with authentication,
but keep the softer light palette. `AuthBrandBackground` selects the more
defined web-login gray ramp and white bloom for entry screens. Dark stays unchanged.
`BrandGrainOverlay` adds static neutral texture behind bottom navigation in both
themes, over the existing dark gradient or opaque light surface. Dark grain is
limited to 2% opacity; light remains at 4%, retaining the darker build-18 base. The settings
drawer uses the opaque application surface and canvas grain;
the texture is decorative, isolated in a repaint boundary, and never covers
labels or changes hit targets. Primary CTA glow is shared by the full-width
and compact primary buttons; disabled/loading actions have no glow.

The light surface uses a brighter neutral ramp (#F8FAFC → #F2F4F7 → #E9EDF2)
with a low-contrast white bloom tapering across its full radius. Legacy wrappers in Vault list/detail, Entry detail,
API key detail, recovery and onboarding delegate to the same background so tab
changes cannot reveal the old gray ramp. Navbar glow originates directly below
the central shield and fades to both sides in dark mode. The light navbar uses
an opaque surface with subtle grain and a fine top border, without a central bloom.
The drawer uses the same graphite surface as application cards in dark mode,
with subtle canvas grain and a navigation-gradient header. The light drawer uses an
opaque white surface with subtle canvas grain and no Material surface tint. The localized version and
Palladin.io share one compact footer line separated by a pipe, without a shield.
The footer is right-aligned; Palladin uses a bold theme-aware wordmark with a
brand-red .io suffix. The settings list has a persistent scrollbar and track
when it overflows, so offscreen actions remain discoverable before scrolling.
The footer stays pinned below the scrollable settings list, separated by a fine
line and the shared navigation gradient, with symmetric 12dp vertical padding.
Returning from a drawer destination reopens the menu on its original page,
provided the same user remains unlocked and navigation returned to that origin.

Selected Inbox/library segments and detail tabs use a neutral outline: dark on light, light on dark. `BrandTabIndicator` owns the detail-tab border; Material tab bars use whole-tab sizing and a 4dp inset. Navbar icons retain their existing active color. These controls have no selection glow.

## Directional navbar transitions

Navbar navigation passes a value-only `ShellTabDirection` based on the current
and target icon positions. The four root tab routes use `ShellTabPage`: the
incoming content slides from the tapped side over 260 ms, while the navbar
stays mounted. Settings still opens the existing drawer. Re-selecting the same
tab, direct links, auth redirects and reduced-motion navigation have no slide.
Detail pushes retain their normal platform transitions. The direction travels
only in that navigation's `extra`, with no global tab-history state or timers.

Account analytics and email preferences use the shared [privacy feature](privacy.md).
Optional privacy choices appear on first entry to the ready application, after registration, verification, setup and unlock; `/settings/privacy` exposes later changes.

## Android launch resources

Native startup uses the existing shield and `AppColors.darkBackground` before
Flutter restores the saved theme. API 23–30 uses the centered 72dp logo copied
byte-for-byte from `assets/images/logo.png`; API 31+ uses the existing transparent
adaptive foreground in the OS splash slot. Both day and night launch themes
explicitly use the dark startup background. The app-switcher `PrivacyCover`
remains opaque and unchanged; the native splash does not expose application data.
The cover appears on every non-resumed lifecycle state except `inactive` while
an in-app OS authentication prompt guarded by `AppAuthPrompt` is open (currently
only the biometric key read in `UnlockCubit`). That prompt reports `inactive`, and
covering the locked unlock screen made the logo jump; `hidden`/`paused` still cover
the app-switcher snapshot. `PalladinApp` re-evaluates the cover when the prompt
ends, so a still-inactive app is covered again before unlock completes.
The cover anchors its lockup at `BrandHero.authTopSpacing` below the safe area,
the same position as the unlock and auth screens, so uncovering never moves the
logo. The OS-owned native splash (centered by Android 12+) still differs.

Launcher resources include adaptive icons in both `mipmap-anydpi-v26` and
`mipmap-night-anydpi-v26`, sharing the white background without a night override.
The old opaque night PNGs are removed; pre-26 launchers use transparent legacy
PNGs. Android owns the adaptive mask and themed-icon colors; no rounded rectangle
is baked into the foreground. This removes Palladin's black launcher background,
but does not promise wallpaper transparency from an adaptive launcher. Native
appearance still requires real-device verification after release.

Pinned action bands use `AppActionFooter`, with equal `AppSpacing.md` (12dp)
padding above and below the action inside `SafeArea`. The remaining bottom
system inset is added once, outside that visual padding; an outer SafeArea
already consuming it must not add a second inset. The Scaffold owns keyboard
resizing, leaving the same 12dp gap above the keyboard.

## Authenticated canvas and detail navigation

`AppCanvasBackground` owns the authenticated grain surface, independently of
the authentication bloom. `BrandGrainOverlay` rasterizes its fixed 128dp noise tile once. A shared loaded
fragment program combines the repeated tile, tint and radial fade directly in
one Canvas draw, avoiding the full-surface offscreen layer during navigation.
Each mounted overlay owns and disposes its shader instance, so theme/geometry
uniforms cannot bleed into another overlay. The original composition remains
visible during first asset load or if shader loading fails; warm mounts reuse
the program immediately. Bloom and gradients retain their existing rendering.
The cache contains only generated decoration, never application content.
Bottom navigation uses this same overlay in both themes, including the bottom
safe inset, over its existing background and dark shield glow.

Reference images cover both themes and bloom geometries; the pixel comparison
allows at most two 8-bit rounding levels per channel because intermediate
composition rounds differently from a single shader. A Canvas regression requires
zero warm-path saveLayer calls. These host checks do not establish Android/iOS
frame time: measure cold and warm navigation separately on physical devices.

Entry Details pushes onto the nearest shell Navigator, leaving `AppBottomNav`
visible and claiming a null shell FAB through `FabRegistrar`. Its own agent
action stays local to the detail page. Entry navigation without a shell retains
the root Navigator. Navbar changes can leave an open detail and return to a root
tab; back returns to the originating list.

The startup/privacy cover reuses AuthBrandBackground and BrandHero, keeping an
opaque Material base over protected content. Drawer footer gradient extends
through the iOS bottom safe area; only the footer content consumes that inset.
