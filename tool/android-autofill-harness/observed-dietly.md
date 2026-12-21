# Dietly static association evidence (2026-11-30)

Report: tapping the email or password field in the native Dietly app does not
show the Android `autofill_unlock_label` ("Uzupełnij z Palladin.io"), so the
affected platform is Android. No device or request trace was available; this
note records independent static evidence only. No form values, credentials or
AssistStructure were captured, and no APK is redistributed.

## Android

Inspected `com.dietly.panel` 4.30.0 (499), minSdk 29, targetSdk 36, from
`https://d.apkpure.net/b/XAPK/com.dietly.panel?version=latest`.
Base APK SHA-256 `34a557b724d3784f7cfac689cce21de8676f9a94e78d323cadf46cabadea2b9d`;
v3 signer SHA-256
`a51388494bb5c1870120dd790e8bd013623d1113df11b7f6e03cff143696c277`, matching
the first fingerprint in first-party `https://dietly.pl/.well-known/assetlinks.json`.

- The UI is React Native (Hermes bytecode v98). There is no native SuperLogin
  SDK or login activity; the login form is rendered by React Native inputs.
- `MainActivity` declares `autoVerify` HTTPS App Links for `dietly.pl`,
  `www.dietly.pl` (path prefixes including `/logowanie`), `dietly.onelink.me`
  and `click.dietly.pl`. No filter matches an arbitrary HTTPS host, so the
  provider's all-host browser probe does not classify Dietly as a browser.
- `dietly.pl`, `dietly.onelink.me` and `click.dietly.pl` serve
  `handle_all_urls` statements for this package and signer. The
  `www.dietly.pl` statement URL answers 301 to the apex; App Link verification
  does not follow redirects, so `www.dietly.pl` is expected to stay unverified.
- None of the statements contains `delegate_permission/common.get_login_creds`.
  This is irrelevant to the native form: it reports no web domain and uses the
  package's verified hosts.

Expected policy result on Android 12+: `VERIFIED_NATIVE` with exactly the
verified hosts (normally `dietly.pl`, `dietly.onelink.me`, `click.dietly.pl`).
An Entry saved for `dietly.pl` is a candidate; an Entry saved only for
`www.dietly.pl` is not, and must not become one through `www` equivalence.
`nativeFormWithoutWebDomainUsesEveryVerifiedExactHost` already covers this
resolution. React Native email (`inputType` 33) and secure (`inputType` 129)
inputs are recognized by the unchanged parser, as in the observed iFirma trace.

Not proven statically: the actual login-screen props (`autoComplete`,
`importantForAutofill`, keyboard type and labels), whether the OS sends a fill
request at all, the device's actual App Link state, and the selected AutoFill
service. Hermes deduplicates strings, so string presence cannot attribute props
to the login screen. No code change is justified without that evidence.

## iOS

`https://dietly.pl/apple-app-site-association` (application/octet-stream) lists
only `applinks` for `R932AZ6Z85.org.ml.panel.mobile`. It has **no
`webcredentials`** section; `/.well-known/apple-app-site-association` is 404.
iOS therefore cannot associate the app with `dietly.pl`: QuickType has no
domain-matched Palladin identity, and the credential list is called with no
service identifiers. The existing authenticated manual list with an explicit
unverified-destination confirmation is the correct path. Inferring a domain from
the bundle ID or adding a Dietly rule would violate exact-origin policy.

## Android decision path

The bundle references only `aplikacja.dietly.pl/api` for sign-in and no external
identity host; the WebView is used for payment and terms pages. The login form is
therefore native: no `webDomain`, no web scheme. For that shape
`credentialAssociationHost` returns null (no network lookup or 3 s timeout), and
`AutofillOriginPolicy.resolve` never returns null: it yields `VERIFIED_NATIVE`
or, without verified hosts or with link handling disabled, `MANUAL_NATIVE`.
The service then offers the unlock dataset whenever at least one username or
password field is recognized. A missing label therefore has only three causes:

| `dumpsys` result | Cause | Next step |
|---|---|---|
| `NO_REQUEST` | Android did not call Palladin (inputs marked not important for autofill, app excluded, or another service selected) | Check `autofill_service`; nothing Palladin can fill without a request |
| `REJECTED`, `passwordCount=0` | Fields not recognized | Debug build field-role trace, then a parser fix with a regression test |
| `RESPONSE_OFFERED` | Response not displayed (inline keyboard presentation) | Record `inlineRequestPresent` and the keyboard in use |

## Device result (2026-11-30, SM-S908B, Android 16)

Values were not captured; the inputs were empty.

- `autofill_service` is Palladin; App Links verified for `dietly.pl`,
  `click.dietly.pl` and `dietly.onelink.me`, `www.dietly.pl` unverified.
- The focused email input is a `ReactEditText` (`inputType` 0x21, IME action
  Done, placeholder only). Focusing it created no Autofill session: the Dietly
  `AutofillManager` stayed disabled with no service client, so Palladin received
  no automatic request.
- A manual long-press Autofill request reached Palladin (`FLAGS=1`) and returned
  no datasets ("Nie można automatycznie uzupełnić treści"). The AssistStructure
  of that request ends at the React view `#e72` hosting a nested
  react-native-screens `ScreenStack`; the login screen and both inputs are
  absent from every window. Palladin therefore had no `AutofillId` it could fill.

Conclusion: the OS does not expose Dietly's login inputs to any Autofill
service. No Palladin parser or origin change can fill them. A fix belongs in
Dietly (nested native-stack/login inputs must be present and autofillable);
any Palladin fallback (for example accessibility-based filling) requires a
separate product and security decision.

## Device evidence commands

Android, after reproducing on the Dietly login screen (values left empty):

```sh
adb shell pm get-app-links com.dietly.panel
adb shell settings get secure autofill_service
adb shell dumpsys activity service io.palladin.mobile/io.palladin.mobile.autofill.PalladinAutofillService
```

The last command reports only the value-free result/origin/count snapshot. If
no request is recorded, the OS did not call the provider for that form; if it
reports `REJECTED` with zero passwords, a Debug build's field-role trace is the
next evidence. iOS: record whether the QuickType key/Passwords action appears on
the Dietly fields and whether choosing Palladin opens its manual list.
