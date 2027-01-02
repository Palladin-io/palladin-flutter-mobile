# Android AutoFill emulator regression harness

This opt-in diagnostic harness compiles the repository's **actual** AutoFill Kotlin
sources and Android resources into an isolated debug provider. A second APK renders
native EditText and real Android WebView forms. Neither APK includes Flutter,
Firebase, an account, backend networking, release signing or an authentication
bypass. Release variants are disabled. The provider launcher creates only synthetic
records through the real encrypted-cache implementation and Android Keystore.

The harness is separate from application/PR builds. Run only with explicit local
Android build authorization, on a disposable emulator with a PIN and fingerprint
ID `1` enrolled. It changes that emulator's selected provider and the fixture's
App Link verification state. Never use this app with real credentials.

## Build and set up

Requirements: JDK 17+, Gradle 8.14, Android SDK platform 36/build tools, Python 3,
and an Android 12+ emulator with a biometric sensor. A keyboard without inline
suggestions can exercise the standard dropdown fallback. Build plugins are
pinned to AGP 8.11.1 and Kotlin 2.4.10; AndroidX Biometric 1.1.0 and Autofill 1.3.0
match the application. Set `JAVA_HOME`, `ANDROID_HOME` and put `adb` on PATH.

From the repository root:

```sh
gradle -p tool/android-autofill-harness assembleDebug
adb -s emulator-5554 install -r tool/android-autofill-harness/provider/build/outputs/apk/debug/provider-debug.apk
adb -s emulator-5554 install -r tool/android-autofill-harness/form/build/outputs/apk/debug/form-debug.apk
adb -s emulator-5554 shell settings put secure autofill_service io.palladin.autofill.harness.provider/io.palladin.mobile.autofill.PalladinAutofillService
adb -s emulator-5554 shell settings put secure show_ime_with_hard_keyboard 1
adb -s emulator-5554 shell am start -n io.palladin.autofill.harness.provider/io.palladin.mobile.MainActivity
```

The launcher must show `Synthetic encrypted cache ready`. Enroll the emulator
fingerprint through Android Settings first, using `adb -s emulator-5554 emu finger
touch 1` for enrollment touches. Local validation assumes an already enrolled
emulator; only the explicitly selected CI preparation changes a synthetic PIN.

## Exercise the real system flow

```sh
python3 tool/android-autofill-harness/exercise.py --serial emulator-5554 --mode native-login --fill
python3 tool/android-autofill-harness/exercise.py --serial emulator-5554 --mode native-username --fill
python3 tool/android-autofill-harness/exercise.py --serial emulator-5554 --mode web-login --fill
python3 tool/android-autofill-harness/exercise.py --serial emulator-5554 --mode web-username --fill
```

`--fill` checks the service's actual callback diagnosis, taps its inline keyboard
chip, asserts that the real biometric prompt appears, sends an emulator fingerprint,
and selects the returned dataset on web/legacy flows. Native API31+ forms fill
directly after the real picker and **Fill once** warning, without tapping a second
system suggestion. Response inspection requires an ephemeral Dataset result for
these native flows; web and older Android retain FillResponse inspection. The form checks both expected fields (or just the
username for a first-step form) and exposes only `fillVerified=true/false`.
The runner prints outcomes, never form values or cache contents. Temporary UI XML
is removed after each read. The form has no INTERNET permission.

The runner sets `fixture.invalid` to the emulator OS approved state (`pm set-app-links`
state 2, exposed to the app as verified) only for the WebView scenarios. Unlike
overridable verification state 1, this cannot race with asynchronous installation
verification of the reserved `.invalid` host;
native scenarios clear that verification to exercise the explicit manual warning.
This is synthetic OS authority supplied by the test, not a claim of public domain
ownership. The provider build imports `<queries>` directly from the production manifest,
so package visibility cannot silently diverge from the application; there is no fixture-specific package allowlist.

The UI driver focuses the synthetic app's enabled EditText accessibility nodes
and taps suggestions by their observed bounds. It has no hardcoded screen or
keyboard coordinates. When an inline surface is inaccessible or ignored, the
fixture's explicit Request Autofill button can expose the standard dropdown.
Absence of a usable suggestion fails the test instead of guessing a tap location.
For negative OS checks use `--expected REJECTED` without `--fill`. Each fresh
fixture tracks public native/virtual `AutofillCallback` counts only within its
current Activity instance, retaining events from autofocus in that same form. It
records DOM readiness and actual input focus, then verifies that all input values
remain literally empty in two observations separated by a bounded settling delay.
Web requests wait for the current DOM-ready marker first. The existing bounded
provider-state poll and two UI observations establish the absence of observable
fill behavior; they do not by themselves prove a provider rejection. The driver also requires the selected provider, an enabled
request, no shown AutoFill UI and no authentication. `REJECTED` means the provider
snapshot explicitly rejected; `SYSTEM_UNAVAILABLE` requires the current OS
unavailable callback when the provider has already unbound. A missing service
alone never passes. WebView may produce no unavailable callback: with the same
ready/requested/enabled/focused/untouched/no-UI evidence, the driver records
`PLATFORM_NO_RESPONSE`, never provider rejection or an inferred callback. HTTP
is served as an empty local 404 and has no focusable field. All outcomes stay
distinct in the validation report.

## Recorded evidence — 2026-10-27

Environment: API 37 / Android 17 arm64 emulator, WebView 146.0.7680.177, Gboard.
Pre-fix production native code was compiled directly from baseline
`016dfca8bdbfe80367e961b050aa041d508cb338`. Synthetic cache, authentication and form data were
identical across the comparison.

| Form | Baseline | Fixed behavior |
| --- | --- | --- |
| Native username + password | `RESPONSE_OFFERED`, password count 1 | Full biometric/manual confirmation/dataset/field assertions pass |
| Native username only | `REJECTED`, password count 0, cache not checked | Full biometric/manual confirmation/dataset/field assertion passes |
| WebView username + password | `REJECTED`, password count 1, domains ambiguous | Full biometric/dataset/both-field assertions pass |
| WebView username only | `REJECTED`, password count 0, domains ambiguous | Full biometric/dataset/username assertion passes |

The real WebView container supplied an empty web-domain sentinel while both virtual
input nodes supplied the actual host. Counting the empty sentinel caused false
ambiguity. After correcting that parser behavior, the existing scheme-only HTTPS
visibility query still prevented the provider UID from reading the fixture's App
Link state (`NameNotFoundException`). The generic `android:host="*"` query restored
that independent OS lookup. An explicit fixture package was used temporarily to
isolate visibility, then removed before final verification.

This proves real Android callbacks, IME presentation, Keystore biometric auth,
selection and field handoff for these fixtures. It does not prove physical Samsung
behavior, third-party applications, Chrome's separate provider setting, app
unlock/cache publication from Flutter, or OEM biometric implementations. Existing
JVM and Flutter tests cover complementary boundaries. The opt-in CI gate below
provisions a separate synthetic emulator; its results must be reported for the
exact tested commit.

The WebView fixture uses `loadUrl` for the synthetic HTTPS document and the public
[`WebViewClient.shouldInterceptRequest`](https://developer.android.com/reference/android/webkit/WebViewClient#shouldInterceptRequest(android.webkit.WebView,android.webkit.WebResourceRequest))
callback to serve its local HTML. Only `https://fixture.invalid/` receives that
content; every other URL receives an empty local 404, never a network fallback.
The fixture has no Internet permission and never overrides `ViewStructure` origins.
`loadDataWithBaseURL` reported `domains=ZERO` on the API 35 CI image, even with a
matching history URL, so it did not establish the required WEB-origin gate.
Each WebView OS fill must observe `domains=ONE` and `origin=VERIFIED` in the
production provider's value-free snapshot before selection. A native association
or manual chooser cannot substitute for that gate. CI failures preserve only
allowlisted request classification enums in `request.json`.

## Cleanup

Restore the emulator's previous provider and keyboard setting, then uninstall only
`io.palladin.autofill.harness.provider` and `io.palladin.autofill.harness.form`.
Do not wipe an emulator or delete its profile. Build outputs and local tooling
state remain ignored; no APK, screenshot or cache is committed.

## Authoritative validation of a committed checkout

The provider Gradle module also compiles all native JVM tests directly from this
checkout's `android/app/src/test/kotlin/io/palladin/mobile/autofill`. Production
Kotlin, resources, manifest queries, JVM tests and APKs therefore share one source
authority. No temporary compiler script, copied production class or old jar is
used. Run the focused JVM gate with `:provider:testDebugUnitTest`.

After committing all intended changes, with the emulator unlocked and fingerprint
`1` enrolled:

```sh
python3 tool/android-autofill-harness/validate.py --serial emulator-5554 --gradle /path/to/gradle
```

This rejects a dirty checkout, runs Gradle `clean`, the native JVM suite and debug
APK build, installs those APKs, and runs the response and OS cases below. It checks
that the commit and clean state are unchanged afterwards. Successful evidence is
written to ignored `tool/android-autofill-harness/build/validation.json`: full Git
SHA, checkout path, APK SHA-256 digests, JVM test count and individual observed
outcomes. The prior provider and keyboard settings are restored in `finally`.
Do not edit source after this run and still attribute its evidence to a later SHA.

### Generic native compatibility fixtures

`native-username-hint` models the earlier iFirma static placeholder evidence using
plain text, a generated ID and no semantic hints; it is not a captured real form.
`native-login-opaque` tests same-parent structural recognition without a known
label. `native-username-manual` and its `-verified` variant require the public
manual request, biometrics and a separate **Fill username once** confirmation.
Their response inspections require exactly the original username target/value,
with no password target. Additional inspections reject WEB/password targets and
check cancellation. No Binance fixture or package-specific rule is included.

### Actual authentication response inspection

`exercise.py --inspect-response` starts the real `AutofillAuthenticationActivity`
for result from the synthetic launcher, using real Android View AutofillIds and
the real encrypted fixture/cache. It traverses `completeFill` for WEB and
`selectionResponse` for MANUAL_NATIVE after biometric authentication. For both
username-only and two-field requests it checks the returned **actual FillResponse**:
one dataset with both a RemoteViews fallback and supported inline content (original
spec, username/host/logo), exactly the intended field IDs, exactly the corresponding value count,
and the expected synthetic username/password in each field. The four native/web
login and username-only inspections also run with absent and unsupported inline
requests; those must return the same fields with a dropdown and no inline content. Only a boolean result
leaves the in-memory assertion. This is complementary to the separate real
service → keyboard → biometric → OS field-handoff test; it does not replace it.

Android hides the response getters from ordinary applications. Only this inspection
case temporarily sets the selected emulator's `hidden_api_policy=1` to inspect the
returned object through reflection, restoring the previous setting in `finally`
even on failure. This does not alter any product origin/cache/authentication gate.
The subsequent full OS flows require the original/default policy restored.
Physical device serials and Python `-O` are rejected. Zero-target WEB and MANUAL_NATIVE requests traverse the authenticated activity
paths and assert cancellation with **no FillResponse**. HTTP and missing-scheme
inspection requests also assert cancellation with **no FillResponse**.

### Negative form coverage and baseline reproduction

The synthetic forms include search, OTP, password confirmation, hidden, disabled,
and non-text-container fields. Explicit manual Autofill requests capture a real
AssistStructure even when an ordinary focus event does not automatically request
credentials. Unsupported/insecure framework behavior is never reported as a
successful provider rejection.

The container fixture focuses and explicitly requests the noneditable `TextView` itself; it asserts `AUTOFILL_TYPE_NONE`, `TYPE_NULL`, focus and unchanged label. It must not add an unrelated editable probe: Android omits autofill hints for type-NONE views (`View.onProvideStructure`), so such a probe would instead test the intentionally supported, separately confirmed unknown-username flow. On API35, requesting this focused type-NONE view produces no callback or response. The driver reports this narrowly as `PLATFORM_INELIGIBLE`, requiring the exact focused TextView, explicit type-NONE evidence, current request, unchanged label and no UI/authentication; it does not call this provider rejection. Other native no-callback cases require the current framework null-password proof below or remain failures. JVM tests retain the boundary for custom structures that explicitly report excluded credential metadata.

On baseline `ca6bb9719386bdbf7986346a3b2bb1aadd661654`, the actual provider incorrectly
offered a response for native confirmation/hidden/disabled fields and WebView
search/confirmation/disabled fields. Native search/OTP/container and WebView
OTP/hidden fixtures already rejected. These are behavioral RED observations,
not source-string assertions. The current native JVM tests cover malformed and
missing scheme metadata and eligibility boundaries that cannot be emitted by a
particular WebView version.

On the recorded WebView, an HTTP `loadDataWithBaseURL` form produced no provider
callback even after an explicit manual request. The historical runner reported that separate
outcome as `FRAMEWORK_SUPPRESSED`; it must not be cited as proof that the production
service rejected an HTTP AssistStructure. The actual activity HTTP/missing-scheme
negative response tests and native scheme-policy JVM regressions cover the
application boundary. HTTPS metadata observed in the real framework had
`webScheme=https`, text Autofill type, enabled state and visible state.

## Presentation regression preview

The debug-only `PresentationPreviewActivity` applies the production RemoteViews
and constructs the production AndroidX inline content without opening the cache
or asking for biometric authentication. Run each combination of `language` (`en`,
`pl`) and `night` (`false`, `true`):

```sh
adb -s emulator-5556 shell am start -S -n io.palladin.autofill.harness.provider/io.palladin.mobile.PresentationPreviewActivity --es language pl --ez night true
```

`validate.py` runs all four previews through `presentation.py`, records their
assertion results, and saves screenshots under ignored `build/presentation/`.
The activity checks localized inline title and accessibility description, icon
presence, exact synthetic username/label/host values, single-line ellipsis,
duplicate-label suppression, and a decorative credential logo excluded from
accessibility. It renders the real dropdown layouts at 130% font scale, including
long synthetic strings, and displays `presentationVerified=true` only after every
assertion passes. Capture the rendered screen for light/dark visual review; no
real data is used. This verifies content/layout independently of keyboard policy;
it does not prove Gboard or Samsung Keyboard will display an inline suggestion.
Physical-device QA must still check both keyboards, light/dark modes, EN/PL,
TalkBack, large fonts, and dropdown fallback when inline is unavailable or ignored.

## Opt-in CI runtime gate

The normal PR job does not build APKs. With explicit CI/emulator authorization,
dispatch `test.yml` on the intended feature branch with `autofill_presentations=true`.
This opt-in job uses an isolated API 35 x86_64 AVD with KVM and the default IME.
It runs UI-driver regressions and invokes `validate.py --prepare-ci` on the clean
committed checkout. The validator compiles only the synthetic provider/form APKs,
runs native JVM tests and four localized presentation checks, then creates a
synthetic PIN and enrolls fingerprint 1 through the real Android Settings flow.
Only after enrollment does it seed the biometric-bound cache and run the complete
response/OS matrix. The complete validation is bounded to 25 minutes (each case still has its own 180-second deadline); the original 15-minute whole-run budget was exhausted by the expanded 41-case matrix. A Settings failure therefore preserves the rendered previews. No Flutter APK, account, real credential or production signing is involved.

Artifacts retain the commit identity, emulator startup diagnostics, synthetic
enrollment/presentation screenshots, bounded synthetic handoff failure diagnostics,
and successful `validation.json` including APK
hashes and observed case outcomes. A failed or partial run never creates a
successful validation report. This CI gate does not establish physical Gboard,
Samsung Keyboard or third-party application compatibility.

The CI runtime uses Android's supported `-gpu software` mode. `swiftshader_indirect` was deprecated in emulator 36.4.9 ([Android graphics acceleration documentation](https://developer.android.com/studio/run/emulator-acceleration)). Two 37.2.12 runs lost ADB transport with EGL errors; that correlation alone does not establish a renderer or memory root cause. Cleanup records process/ADB state and aggregate memory counters before stopping the synthetic emulator, preserving the original test result.

### Synthetic inspector failure diagnostics

Direct-response inspection failures may include `inspector.json`, containing only bounded lifecycle phase enums, exception class/stack symbols and line numbers for at most three cause levels and twelve frames per level (never exception messages, file names or values), plus up to three Android process-exit reason/status pairs scoped to the inspected process. The debug harness owns these files and the diagnostic intent; no production application code is changed. OS handoffs never collect this file, since their provider process does not execute the inspector and could otherwise expose stale evidence from a prior case. Capture happens after the original failure screenshot, preserves the original failure, and never makes a failed assertion pass. It does not collect logcat or raw Activity/framework dumps. Use only the disposable emulator with synthetic records.

### Disposable emulator configuration isolation

Both AutoFill and save CI jobs disable bulk DeviceConfig synchronization with the
public shell command `cmd device_config set_sync_disabled_for_tests until_reboot`
and verify the returned mode before cases run. This applies only to each job's
fresh disposable AVD and resets on reboot; it does not alter application policy,
field classification, timeouts or acceptance assertions.

A local API 35 reproduction showed a valid authenticated inline response being
shown, followed 1.7 seconds later by a framework service refresh and session
destruction. A controlled update of `autofill/compat_mode_allowed_packages`
reproduced the same sequence: active response and visible chip disappeared, then
the exact original setting was restored. Android 15's
[`AutofillManagerServiceImpl.updateLocked`](https://android.googlesource.com/platform/frameworks/base/+/refs/tags/android-15.0.0_r1/services/autofill/java/com/android/server/autofill/AutofillManagerServiceImpl.java)
removes all sessions before updating the service. Concurrent bulk configuration
callbacks make background synchronization a candidate trigger, but the exact
spontaneous key change was not logged. Earlier cloud failures lack this lifecycle
evidence and are not claimed to share the proven local cause. Configuration
isolation makes the synthetic test environment stable; it is not a product fix
or permission to ignore a missing dataset.

### API 35 null password responses

Android 15's [`Session.onFillRequestSuccess` and `processNullResponseLocked`](https://android.googlesource.com/platform/frameworks/base/+/refs/tags/android-15.0.0_r1/services/autofill/java/com/android/server/autofill/Session.java)
retain a password-input session after a successful null response and omit the
unavailable callback. The native OTP fixture reproduced this behavior: both
requests reached the provider, and the framework reported a null password
response while the field remained empty and no suggestion/authentication appeared.

The driver reports `SYSTEM_NULL_PASSWORD` only from a bounded, memory-only API35
framework dump: one exact fixture session created after the current case's
conservative elapsed-time boundary, active/not destroyed, no stored response,
and the unique latest request ordinal with the exact fixture/provider identities,
`TYPE=SUCCESS(10)`, `NUM_DATASETS=-1`, and both manual/password flags. In this
platform source, `-1` is assigned only for a successful null response; errors and
timeouts use different request types. Earlier successful requests cannot excuse
a newer pending or failed request. Existing focused/requested/unchanged/no-UI and
no-authentication assertions remain mandatory. No request, stale session, wrong
provider, ambiguous metadata or another platform version cannot establish this
outcome. Only the outcome enum is retained; raw dumps and credential values are
never written to evidence files. This is an OS null response, not inferred parser
rejection. JVM regressions independently verify excluded-field classification.

Presentation setup may dismiss one exact Android-owned “Pixel Launcher isn't
responding” dialog using the same recognizer as the save harness. A screenshot
is retained before the dismissal and `presentation/setup.json` records
`dismissedLauncherAnr=true`. The existing three observations and deadlines are
unchanged; the real locale/theme assertion must subsequently appear. A second
Launcher ANR, or any provider, System UI or unknown ANR, remains a failure.
This handles a documented disposable-emulator boot obstruction, not an
application crash or a failed presentation assertion.

### Renderer investigation limit

The bounded renderer comparison at `ab5b20fbb37cd4f606bab038640a7c6c0738e279`
was inconclusive: both fresh Linux x86 emulators retained ADB connectivity but
failed before the repeated handoffs. The software run observed an unavailable
cache after an asynchronous seed launch; the swiftshader run offered a response
but exposed no accessible unlock row. It does not prove a renderer fix. The
experimental probe was removed rather than becoming an alternative acceptance
path. Full validation retains all original cases and the later regressions below; local API 35
ARM64 evidence must identify its emulator version and clean source SHA, and must
not be described as a successful Linux x86 run.

### Native direct-handoff regressions

On API31+, `--handoff-check repeat` clears synthetic fields without canceling the
framework session, then requires a new biometric prompt and selection before
filling again. `cancel-biometric`, `cancel-picker`, `cancel-confirmation` and
`revoke` assert empty fields. The revoke scenario uses a receiver compiled only
into this isolated debug provider to commit the real cache revocation while the
confirmation remains foreground. It is absent from the production manifest.
The authoritative matrix runs revoke last because it deliberately invalidates
the synthetic cache. No scenario uses real credentials or logs field values.

Observed physical metadata regressions: [Binance virtual username](observed-binance.md).
Static association evidence without a device trace: [Dietly](observed-dietly.md).

### Exact-host credential-delegation regressions

API31+ adds DAL and app-WebView result-contract cases to the existing matrix. `--mode web-username
--dal-proof valid` uses a second strictly local WebView document at
`https://example.com/`; the form APK has no OS-verified association for that host.
Its content is intercepted locally, never fetched. The provider's merged manifest
explicitly removes the library-contributed INTERNET permission.

The debug-only `SyntheticCredentialAssociation` substitutes only the successful
network-proof step: it reads the real installed form APK identity and puts that
exact key into the production process-memory proof cache. It does not bypass the
production verifier, parser, service, biometric Activity, lease or final dataset
checks. Response inspection requires the original username-only IDs and synthetic
value, no password, and the expected exact-host presentation. The actual OS case
requires Service → biometric authentication → returned credential selection →
field equality. Cancellation and expiring the proof while the biometric prompt
is open must leave all fields empty. A test-only receiver changes the proof's
monotonic timestamp for expiration; there is no production injection API.

Web verification controls hide the IME through `InputMethodManager` before
publishing the DOM equality result so the result remains accessible below the
controls. WebView repeat validation clears the focused synthetic input through
keyboard select-all/delete: assigning the DOM value and dispatching an input
event does not notify Android's virtual-field value tracking. It then explicitly
refocuses the field and requires a new unlock action and biometric prompt in the
same framework session.

Expired and wrong-signer proof inspectors require rejection before authentication;
they invoke the Activity/verifier directly, not a network fallback. Actual HTTPS,
DNS/address, MIME/body/JSON and deadline behavior is covered separately by native
JVM tests. Every synthetic launcher also executes valid and malformed statements
through the production parser on the device's actual JsonReader before cache seed.
This split does not claim that a live merchant endpoint or physical keyboard was
tested. The API31+ authoritative matrix now contains 59 cases. It additionally checks
same-session WebView repeat authentication, picker cancellation, proof expiry
after authentication, revoke before selection, and browser-source legacy
FillResponse results (using the installed system Chrome identity only in the
response inspector; no live browser page or network).

## Original task return regression

`verify_task_return.py` uses two isolated APKs and the production
`completeAutoFillResult` helper. A synthetic requester starts a result owner in
its own task; that owner opens an existing provider picker task. The script
asserts exactly one successful result and the original requester foreground.
It never reads credentials or changes the selected AutoFill service, and rejects
physical-device serials.

After building both debug APKs, run on a disposable emulator:

```sh
python3 tool/android-autofill-harness/verify_task_return.py --serial emulator-5556
python3 tool/android-autofill-harness/verify_task_return.py --serial emulator-5556 --home-behind-picker
```

The second layout explicitly places Home behind the picker using a harness-only
flag. This reproduces the task ordering observed on Samsung: backgrounding the
picker returns to Home instead of the original requester. The unmodified API 35
layout did not reproduce that OEM ordering. Production uses only the live
original result owner's task ID and `moveTaskToFront(taskId, 0)`, followed by the
original `setResult`/`finish`; it never launches a guessed target package.

Add `--password-only` to inspect the production SourceAuth result builder with
one original password field and no username target. It asserts an ephemeral
Dataset containing exactly that original field and the synthetic password, then
checks the original receiver/task return. Like the existing response inspector,
this temporarily enables hidden API inspection only on the disposable emulator
and restores its prior policy in `finally`; production uses no hidden APIs.

### Two-step virtual-field authentication session

`python3 tool/android-autofill-harness/verify_virtual_session.py --serial emulator-5556`
uses an isolated dropdown-only synthetic AutofillService and the production field
parser, `sourceAutofillResult`, and task-return helper. It starts a username
partition, switches to a new password virtual ID in the same Activity, and asserts
two contexts, password-only result targeting, and actual Android `View.autofill`
application of exactly one synthetic value. Both direct authentication and a
separate opaque picker task must pass after an eight-second selection delay.
The test asserts that the requester stays visible under direct translucent
authentication and actually stops under the separate opaque picker. This probes the public virtual-view contract;
it is not a Binance-specific fixture or proof of Samsung/WebView compatibility.
The service never connects to Palladin or reads a credential store.

The initial fast, translucent probes passed on API 35. The stronger delayed
probe also passes on API 36: direct authentication records zero stops, while
the opaque picker records a stopped requester with one stop before selection;
both receive exactly one correct password fill. This rules out an ordinary
stop and delayed cross-task return alone as sufficient causes. A real WebView attempt
on this emulator supplied only its container, without virtual input children,
so it did not reach authentication and is not a regression result. On the S22
(API 36), the independently observed Binance process reported
`onAuthenticationResult` with an inactive/no-session state after the result
handoff. Android 16 AOSP checks this state before reading the returned dataset:
[AutofillManager.java](https://android.googlesource.com/platform/frameworks/base/+/refs/heads/android16-release/core/java/android/view/autofill/AutofillManager.java).
The reset trigger remains unproven; passing virtual-view tests do not establish
that the physical failure is fixed. No field-classification or origin-policy
change follows from this evidence.

`--application-context-manager` deliberately tests an invalid requester integration:
the form requests through `applicationContext.getSystemService(AutofillManager)`
instead of its Activity's manager. The test asserts the managers differ, the
field is not filled, and the Activity's result callback reports `NO_SESSION`
while the server session survives. The normal invocation uses the Activity
context and must fill. Both use the same parser, IDs and result builder; this
negative is not an origin bypass or a Binance-specific workaround.

Android 16 source at `99b01a65cc4c104933788b3143285ab6bae65827` explains the split:
[SystemServiceRegistry](https://android.googlesource.com/platform/frameworks/base/+/99b01a65cc4c104933788b3143285ab6bae65827/core/java/android/app/SystemServiceRegistry.java)
caches the manager per ContextImpl;
[Application](https://android.googlesource.com/platform/frameworks/base/+/99b01a65cc4c104933788b3143285ab6bae65827/core/java/android/app/Application.java)
can supply the current Activity as its AutoFill client;
[AutofillClientController](https://android.googlesource.com/platform/frameworks/base/+/99b01a65cc4c104933788b3143285ab6bae65827/core/java/android/view/autofill/AutofillClientController.java)
dispatches the authentication result to the Activity's manager. This establishes
a generic reproduction, not proof of the construction context inside Binance.


### Package visibility from the provider UID

`verify_package_visibility.py --adb /path/to/adb --serial DEVICE --provider DEBUG_PACKAGE --target TARGET_PACKAGE`
checks that a target installed for Android user0 is visible from the debuggable
provider UID, with the provider's own package as a positive run-as control.
It records only booleans, never APK paths, installed-app lists or app data.
On S22 Android16, Debug35 saw itself and Chrome but not `nl.degiro.trader`;
DEGIRO's first fresh request parsed username1/password1 but was rejected with
QUERY_UNAVAILABLE. The production manifest now also queries MAIN/LAUNCHER apps,
so applications without HTTP(S) intent filters can be inspected. No package-specific
allowlist or QUERY_ALL_PACKAGES is introduced; origin/consent/signature checks
remain separate. This regression tests real Package Manager behavior, not XML text.
The command requires an installed target and debug provider; it is not an
end-to-end fill assertion. DEGIRO APK and user data are not copied or inspected.
