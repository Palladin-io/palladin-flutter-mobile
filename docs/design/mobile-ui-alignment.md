# Mobile UI alignment — interactive proposal

Status: local visual review in progress; not approved, published or merged.
Base: mobile main `b6406a35` (includes shared AutoFill changes).
Worktree: `palladin-mobile-ui-alignment`, branch `design/mobile-ui-alignment`.

## Architecture

`design/mobile/main.dart` runs the production router, shell, pages and shared
widgets. `AppTheme` is used by both the application and preview. There is no
parallel HTML/React recreation of mobile screens.

Memory adapters supply synthetic Entries, Vaults, agents, grants, audit, sharing,
Team, roles, API keys and account preferences. Lists and mutations share the same
fixture stores. Refresh resets the scenario. Login accepts nonempty demo input;
lock/unlock and logout remain local. Never enter real credentials.

Unhandled API calls are rejected by the preview Dio interceptor. Native AutoFill
is reported unsupported; biometric enrollment is unavailable. Crypto operations
are replaced at the fixture service boundary, not weakened in production. The
sharing page supports an optional `EntryShareCreationCubitFactory` registration;
without it the production constructor remains unchanged. The normal application
entry point never imports `design/mobile`.

Real service logos live in `design/mobile/public` and are copied only into the
preview build. The original PublicAssetImage renders them through same-origin
asset URLs. Fonts/Flutter rendering resources may load from their CDNs; no
Palladin backend, push or analytics is initialized.

## Run

```sh
flutter pub get
./design/mobile/serve.sh 5461
```

Open http://127.0.0.1:5461. The script refuses to start a duplicate listener.
Preview uses a 390×844 phone viewport with matching MediaQuery and safe insets.
The whole phone scales down to fit smaller browser windows; navigation stays
inside the visible phone. iOS presentation is selected for this browser preview. Use the
original Settings drawer to switch theme. Screens use the mobile geometry and
44dp controls, with panel/extension surface, outlined selection, badge and action
patterns shared through production widgets.

## Coverage and checkpoint

Implemented fixtures: Vaults/Entries list, detail, create/edit, archive/history,
sharing create/list/protection/revoke; Agents; Inbox decision controls; audit;
Settings general, Team, roles, API keys, privacy and synthetic security flows.
Device import/export, real image upload, biometrics, OS AutoFill and real account
recovery are not simulated end-to-end; this preview does not certify native
security or device integration.

The previous single-screen component catalog was replaced by this router-based
preview. Next: browser interaction verification, fix any uncovered adapter gaps,
then owner review of the complete light/dark screens before release work.

## Verified in this iteration

- Production routes rendered at 390×844 in both themes: Entries, Vaults, Agents,
  Inbox, organization profile, Team, roles, API keys, security and audit.
- Browser interaction checks: Entry Details → Agents/Logs/History/Sharing/Edit;
  create form; sharing options → ready link; drawer lock → unlock, logout → email
  login → dashboard. No backend was used in these checks.
- Full analyzer passed; focused fixture/navigation/segment/structural-budget
  checks passed (24 checks), four Vault/icon fixture tests, one current-search
  regression, and 26 existing Entry Details tests passed.
- Flutter JavaScript web build passed. Wasm compatibility warnings concern
  existing dependencies; this preview uses the JavaScript build.

Owner visual acceptance and native-device rendering remain pending. This is a
local proposal, not a merged/released mobile redesign.

Full-suite run: 2,257 passed, 21 skipped, 12 failures. One was an obsolete
FilledButton finder after adoption of ApproveActionButton; the focused approval
key-ownership suite passed all four tests after correcting that finder. The other
11 failures are native libsodium loading/SodiumPlatform initialization failures.
The full suite is not green; this local preview is not release approval.

## Phone preview performance and navigation

Grain now reuses one 128×128 raster tile instead of replaying 5,000 points per
tile during transitions. The bounded cache holds decorative pixels only.
A same-browser first Entries transition improved from 2,694 ms to 956 ms with
this change; the final phone-layout run measured 1,089 ms cold and 608/323 ms
on repeat. These are local headless-browser measurements, not native benchmarks.

Entry Details opened from the shell uses its nested Navigator, retaining the
navbar and suppressing the covered list FAB. Outside the shell it retains the
root-navigation behavior. Full-screen authentication/forms remain separate.
Phone geometry, detail/back navigation and the existing detail/tab checks passed
(32 focused tests); a browser check confirmed Home navigation from Entry Details.
