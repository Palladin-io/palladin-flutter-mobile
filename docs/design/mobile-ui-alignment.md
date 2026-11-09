# Mobile UI alignment — local proposal

Status: prepared for visual review, not approved for release or merged.
Base: `8e71e91e663db9421bd9e2fff77c409cad7bec51`.
Worktree: `palladin-mobile-ui-alignment`, branch `design/mobile-ui-alignment`.

This first pass preserves mobile layout, navigation, spacing and 44dp controls.
It aligns shared detail tabs, Inbox/library segments, agent/API-key badges and
approval actions with the accepted neutral-outline style. Primary actions,
background grain, warning zones and authentication are unchanged in this pass.

- `BrandTabIndicator`: theme-aware outline; the whole Material tab gets a 4dp inset.
- `AppSegmentedControl`: retains its common track, selection semantics and callbacks.
- `StatusBadge`: one presentation component reused by both feature badge wrappers.
  Wrappers retain their localized labels and status mappings.
- `ApproveActionButton`: neutral fill/border, green label/icon, inherited disabled
  foreground so disabled controls no longer look enabled.

## Preview

```sh
flutter pub get
flutter run --no-pub -d web-server --web-hostname 127.0.0.1 --web-port 5461 -t lib/design_preview/main.dart
```

Open http://127.0.0.1:5461. The separate entry point imports actual application
widgets without bootstrapping authentication, repositories, storage, analytics
or the API. The sample agent is synthetic. Theme, tabs, segments and the example
approval state are interactive. The Components tab is a visual catalog, not a
complete account/Vault simulator. Inter uses the same Google Fonts loader as the
application (font delivery may require network on first load).

## Verification / next step

`flutter analyze --no-pub` passes. Existing segment navigation/widget tests and
Vault structural budget tests pass. The full suite reached 1,934 passed and 21
skipped, with ten failures in crypto-dependent tests: two cannot load `libsodium.so`,
and eight fail during `SodiumPlatform` initialization. Do not report this as a green full suite.
No native build, mobile CI, publishing or merge has been performed.

Next: visual acceptance of this component direction, then check actual mobile
feature screens before broadening the alignment. The preview does not certify
native device rendering or all application flows.

Browser smoke at 390×844: light/dark rendering and local approval transition
verified without page errors. Native device appearance remains unverified.
