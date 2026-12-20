import 'package:flutter/material.dart';

/// Central color palette for Palladin.
///
/// All colors used across the app must reference this class.
/// Never use inline color literals outside of this file.
abstract final class AppColors {
  static const Color transparent = Color(0x00000000);
  // === Backgrounds ===

  /// Dark theme scaffold background — deep graphite.
  static const Color darkBackground = Color(0xFF15171B);

  /// Dark theme surface — elevated graphite.
  static const Color darkSurface = Color(0xFF191C20);

  /// Opaque graphite card surface shared with the panel.
  static const Color mobileSurface = Color(0xFF191C20);

  /// Light theme scaffold background — warm cream.
  static const Color lightBackground = Color(0xFFE8EAED);

  /// Opaque white surface for light cards and overlays.
  static const Color lightSurface = Color(0xFFFFFFFF);

  // === Brand ===

  /// Brand red — "Vault" wordmark and error states.
  static const Color brandRed = Color(0xFFE54645);

  /// Panel/extension primary action fill, separate from semantic brand text.
  static const Color primaryAction = Color(0xFFD43E3E);

  /// Foreground (text/icon) color used on top of [brandRed] surfaces —
  /// e.g. the destructive "Delete" CTA, the empty-state "New vault"
  /// button. Single source of truth so all red-on-cream contrast pairs
  /// share the same value.
  static const Color onBrandRed = Color(0xFFFFFFFF);

  /// Neutral light fill for the date/time picker dial — the picker is forced
  /// onto a white surface regardless of app theme, so the dial face needs a
  /// fixed light grey (dark numbers stay readable on it).
  static const Color pickerDialFill = Color(0xFFEDEDF2);

  /// Opaque base colour for the upload-button shimmer label. The brandRed
  /// gradient is painted over it via a `ShaderMask` (`BlendMode.srcIn`),
  /// so only its alpha channel matters — it must be fully opaque white for
  /// the gradient to show through at full saturation.
  static const Color shimmerForeground = Color(0xFFFFFFFF);

  /// FAB drop-shadow color — `brandRed` at 35% alpha. Mirrors the
  /// prototype's `box-shadow: 0 3px 10px rgba(229,70,69,0.35)`. Kept
  /// as a const (instead of `brandRed.withValues(...)`) so it can be
  /// used inside `const` `BoxShadow` lists.
  static const Color fabShadow = Color(0x59E54645);

  /// Restrained brand glow for enabled primary actions.
  static Color primaryGlow(Brightness b) => brandRed.withValues(alpha: 0.10);

  static Color navigationGrain(Brightness b) =>
      (b == Brightness.dark ? onBrandRed : darkBackground).withValues(
        alpha: b == Brightness.dark ? 0.02 : 0.04,
      );

  static Color navigationBloom(Brightness b) =>
      onBrandRed.withValues(alpha: b == Brightness.dark ? 0.07 : 0.65);

  /// FAB hairline border — `onBrandRed` at 20% alpha. Subtle white
  /// outline on the brand-red FAB that lifts it off the gradient
  /// backdrop. Kept as a const so the FAB's `BorderSide` can stay
  /// inline-const-friendly.
  static const Color fabBorder = Color(0x33FFFFFF);

  /// "Approve" green (`#2EC4B6`) — the solid teal-green used on the
  /// prototype's confirm CTAs (e.g. the dashboard "Register & Approve"
  /// button) and the agent-registration step accent. Matches the web
  /// prototype's approve token.
  static const Color approveGreen = Color(0xFF2EC4B6);

  /// Agent accent — violet (`#8B5CF6`). Tints the API-key onboarding step
  /// glyph; mirrors the web prototype's agent/key purple.
  static const Color agentPurple = Color(0xFF8B5CF6);

  /// Onboarding "active step" amber (`#F59E0B`) — border + glyph color of
  /// the currently-active checklist step (e.g. Enable notifications).
  static const Color onboardingStepAmber = Color(0xFFF59E0B);

  // === Text (dark mode) ===

  /// Primary text color in dark mode — warm cream (same hue as light background).
  static const Color textPrimary = Color(0xFFE8EAED);

  /// Secondary text color in dark mode — cool blue-gray.
  static const Color textSecondary = Color(0xFFB8C5D4);

  /// Tertiary / muted text color — `#8A95A6`, matching the web panel's
  /// `--cv-t3` token (both modes). Brighter than the old `#6B7A8E` so muted
  /// text / nav labels are legible on the dark gradient.
  static const Color textTertiary = Color(0xFF8A95A6);

  /// Mobile-prototype secondary text — warm sand (Astro `--t2`). Used
  /// for input labels and supporting copy on the vault screens.
  static const Color textSecondaryMobile = Color(0xFFB4B8C0);

  /// Mobile-prototype tertiary text — slate (Astro `--t3`). Used for
  /// meta lines, icon-buttons, and inactive controls on vault screens.
  static const Color textTertiaryMobile = Color(0xFF8A95A6);

  // === UI Components ===

  /// Peach color for "done" progress step dots.
  static const Color doneDot = Color(0xFFFFAB87);

  // === Onboarding / strength indicator ===

  /// Mid-strength color for the password strength meter — amber.
  static const Color strengthFair = Color(0xFFF4B942);

  /// Positive accent used for "correct" checkmarks during recovery
  /// word confirmation. Matches the prototype's `#10B981`.
  static const Color positiveAccent = Color(0xFF10B981);

  /// Warning banner background used on the recovery-key backup screen.
  static const Color warningBackground = Color(0x33E54645);

  /// Muted icon color — white at 60% opacity (visibility toggles, decorative icons on dark background).
  static const Color iconMuted = Color(0x99FFFFFF);

  /// Hint / placeholder text — white at 30% opacity.
  static const Color textHint = Color(0x4DFFFFFF);

  /// Faint index labels — white at 45% opacity (mnemonic word numbers).
  static const Color textHintFaint = Color(0x73FFFFFF);

  /// Secondary button border — white at 12% opacity.
  static const Color buttonBorder = Color(0x1FFFFFFF);

  // === Vault palette (mobile prototype) ===
  //
  // Picker swatches and tinted icon-circle colors used across the
  // vault list, vault detail and create-vault flows. Mirror the Astro
  // prototype's palette one-to-one so the app feels identical.

  /// Vault accent — peach (FFAB87).
  static const Color vaultPeach = Color(0xFFFFAB87);

  /// Vault accent — sky blue (60A5FA).
  static const Color vaultBlue = Color(0xFF60A5FA);

  /// Vault accent — violet (A78BFA).
  static const Color vaultViolet = Color(0xFFA78BFA);

  /// Muted slate used as a neutral icon background and for inactive chips.
  static const Color vaultSlate = Color(0xFF8A95A6);

  /// Hairline divider color used between rows inside cards.
  static const Color hairline = Color(0x14FFFFFF);

  // === Bottom navigation ===

  /// Opaque graphite base beneath the bottom navigation's grain.
  static const Color bottomNavBackground = Color(0xFF212429);

  /// Hairline border on top of the bottom nav — bumped from the
  /// prototype's `rgba(232, 234, 237, 0.06)` (~6%) to ~10% so the 1-px
  /// stroke actually reads against the graphite backdrop.
  static const Color bottomNavBorder = Color(0x1AE8EAED);

  // === Premium / billing ===

  /// Amber accent used for premium / upgrade gating — bursztynowy
  /// kolor "Pro" CTA na bottom sheecie. Tuned for dark mode (the app
  /// always runs `ThemeMode.dark`); the previous `#D4820A` was a
  /// light-mode value that read muddy against the navy background.
  static const Color premiumAmber = Color(0xFFF0C040);

  // === Dark background gradient ===
  //
  // 160deg gradient used as the background on every screen in dark mode.
  // Color stops kept here; use [darkBackgroundGradient] for the assembled
  // LinearGradient.
  static const Color onboardingGradientStart = Color(0xFF15171B);
  static const Color onboardingGradientMidTop = Color(0xFF212429);
  static const Color onboardingGradientMidBottom = Color(0xFF1A1D22);
  static const Color onboardingGradientEnd = Color(0xFF15171B);

  /// Assembled dark background — matches the web panel's authenticated
  /// background exactly: `linear-gradient(160deg, #15171B 0%, #212429 30%,
  /// #1A1D22 60%, #15171B 100%)` (see web `_authenticated.tsx` GRADIENTS).
  static const LinearGradient darkBackgroundGradient = LinearGradient(
    begin: Alignment(-0.34, -0.94),
    end: Alignment(0.34, 0.94),
    colors: [
      onboardingGradientStart,
      onboardingGradientMidTop,
      onboardingGradientMidBottom,
      onboardingGradientEnd,
    ],
    // Mid stops pushed lower than the web (0.3/0.6) so the brighter band sits
    // a bit further down on the taller mobile screen.
    stops: [0.0, 0.5, 0.8, 1.0],
  );

  // ── Light background gradient ────────────────────────────────────────
  //
  // 160deg gradient mirroring the Astro prototype's light-mode warm
  // cream/peach blend. Use [lightBackgroundGradient] directly or via
  // [backgroundGradient] for the brightness-aware helper.
  /// Assembled light-background gradient — matches the web panel exactly:
  /// `linear-gradient(160deg, #E8EAED 0%, #EDEFF2 35%, #E8EAED 65%, #F0F2F5
  /// 100%)` (see web `_authenticated.tsx` GRADIENTS).
  static const LinearGradient lightBackgroundGradient = LinearGradient(
    begin: Alignment(-0.34, -0.94),
    end: Alignment(0.34, 0.94),
    colors: [
      Color(0xFFE8EAED),
      Color(0xFFEDEFF2),
      Color(0xFFE8EAED),
      Color(0xFFF0F2F5),
    ],
    // Mid stops pushed lower than the web (0.35/0.65) for the taller screen.
    stops: [0.0, 0.5, 0.8, 1.0],
  );

  static const Color authLightPageStart = Color(0xFFF8FAFC);
  static const Color authLightPageMid = Color(0xFFF2F4F7);
  static const Color authLightPageEdge = Color(0xFFE9EDF2);
  static const Alignment authLightPageCenter = Alignment(0.44, -1);
  static const Alignment authLightGlowCenter = Alignment(0, -0.56);

  /// Shared mobile light surface: pale at the top-right origin with a soft
  /// neutral edge, avoiding a heavy gray lower half.
  static const RadialGradient authLightPageGradient = RadialGradient(
    center: authLightPageCenter,
    radius: 0.5,
    colors: [authLightPageStart, authLightPageMid, authLightPageEdge],
    stops: [0, 0.46, 1],
  );

  /// Landing-page logo light, anchored to the shield and dissolved into the
  /// grey page surface. The bright core is wider on mobile so the full shield
  /// sits inside the white part of the bloom.
  static const RadialGradient authLightLogoGlow = RadialGradient(
    center: authLightGlowCenter,
    radius: 0.5,
    colors: [
      Color(0x73FFFFFF),
      Color(0x6BFFFFFF),
      Color(0x59FFFFFF),
      Color(0x3DFFFFFF),
      Color(0x1FFFFFFF),
      Color(0x0AFFFFFF),
      Color(0x00FFFFFF),
    ],
    stops: [0, 0.16, 0.32, 0.48, 0.64, 0.82, 1],
  );

  /// Entry screens retain the more defined white-to-gray web login palette.
  static const RadialGradient authEntryLightPageGradient = RadialGradient(
    center: authLightPageCenter,
    radius: 0.5,
    colors: [authLightPageStart, Color(0xFFE3E7EC), Color(0xFFC8CDD6)],
    stops: [0, 0.46, 1],
  );
  static const RadialGradient authEntryLightLogoGlow = RadialGradient(
    center: authLightGlowCenter,
    radius: 0.5,
    colors: [
      Color(0xFAFFFFFF),
      Color(0xFAFFFFFF),
      Color(0xADFFFFFF),
      Color(0x29FFFFFF),
      Color(0x0EFFFFFF),
      Color(0x00FFFFFF),
    ],
    stops: [0, 0.14, 0.30, 0.44, 0.54, 0.68],
  );

  /// Brightness-aware background gradient — picks the dark or light
  /// gradient based on the current theme.
  static LinearGradient backgroundGradient(Brightness b) =>
      b == Brightness.dark ? darkBackgroundGradient : lightBackgroundGradient;

  static Color get darkAuthGrain => onBrandRed.withValues(alpha: 0.12);

  static LinearGradient canvasGradient(Brightness b) => LinearGradient(
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
    colors: b == Brightness.dark
        ? [darkBackground, mobileSurface, darkBackground]
        : [onBrandRed, const Color(0xFFF1F0ED), onBrandRed],
    stops: const [0, 0.55, 1],
  );

  static LinearGradient navigationGradient(
    Brightness brightness, {
    bool bottom = false,
  }) => LinearGradient(
    begin: bottom ? Alignment.bottomCenter : Alignment.topCenter,
    end: bottom ? Alignment.topCenter : Alignment.bottomCenter,
    colors: [
      brightness == Brightness.dark
          ? darkBackground
          : Color.alphaBlend(
              onSurface(brightness).withValues(alpha: 0.02),
              cardFill(brightness),
            ),
      cardFill(brightness),
    ],
  );

  static RadialGradient get navigationLogoGlow => RadialGradient(
    center: Alignment.topCenter,
    radius: 3.4,
    colors: [onBrandRed.withValues(alpha: 0.035), transparent],
  );

  static LinearGradient authGradient(Brightness b) => LinearGradient(
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
    colors: b == Brightness.dark
        ? [mobileSurface, darkBackground]
        : [canvasGradient(b).colors[1], canvasGradient(b).colors[1]],
  );

  static RadialGradient authShieldBloom(Brightness b) => RadialGradient(
    radius: 0.5,
    colors: b == Brightness.dark
        ? [onBrandRed.withValues(alpha: 0.09), transparent]
        : [
            onBrandRed.withValues(alpha: 0.98),
            onBrandRed.withValues(alpha: 0.84),
            onBrandRed.withValues(alpha: 0.36),
            onBrandRed.withValues(alpha: 0),
          ],
    stops: b == Brightness.dark ? const [0, 1] : const [0, 0.18, 0.52, 1],
  );

  static const authGrainMask = RadialGradient(
    colors: [onBrandRed, Color(0x40FFFFFF)],
    stops: [0.12, 1],
    radius: 0.5,
  );
  static const authWhiteGrainMask = RadialGradient(
    colors: [onBrandRed, Color(0xBFFFFFFF), Color(0x00FFFFFF)],
    stops: [0, 0.35, 1],
    radius: 0.5,
  );
  // Turn panel texture luminance into white-particle opacity.
  static const authWhiteGrainFilter = ColorFilter.matrix([
    0,
    0,
    0,
    0,
    255,
    0,
    0,
    0,
    0,
    255,
    0,
    0,
    0,
    0,
    255,
    0.2126,
    0.7152,
    0.0722,
    0,
    0,
  ]);

  static Color canvasGrain(Brightness b) =>
      onSurface(b).withValues(alpha: b == Brightness.dark ? 0.10 : 0.06);

  /// Existing dark-auth bloom retained independently from the light surface.
  static RadialGradient get darkAuthBrandGlow => RadialGradient(
    center: const Alignment(0, -0.2),
    radius: 0.85,
    colors: [onBrandRed.withValues(alpha: 0.1), transparent],
  );

  // ── Brightness-aware semantic colors ─────────────────────────────────
  //
  // Use Theme.of(context).brightness to pick the right variant.
  // Defined as static methods (not consts) because they depend on
  // the runtime brightness value.

  /// Primary text — cream in dark (`#E8EAED`), deep navy in light (`#15171B`).
  static Color onSurface(Brightness b) =>
      b == Brightness.dark ? textPrimary : darkBackground;

  /// Secondary / supporting text — `#B8C5D4` in dark, `#3D4E66` in light.
  static Color onSurfaceMuted(Brightness b) =>
      b == Brightness.dark ? textSecondary : const Color(0xFF3D4E66);

  /// Tertiary / placeholder text — `#6B7A8E` in dark, `#8A95A6` in light.
  static Color onSurfaceSubtle(Brightness b) =>
      b == Brightness.dark ? textTertiary : textTertiaryMobile;

  /// Change / write access — web `--cv-change` (`#FBBF24` dark, `#B45309` light).
  static Color change(Brightness b) =>
      b == Brightness.dark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);

  /// Opaque in both themes so canvas grain never shows through a field.
  static Color inputFill(Brightness b) =>
      b == Brightness.dark ? darkBackground : onBrandRed;

  /// Input border — `rgba(232, 234, 237,0.08)` in dark,
  /// `rgba(12, 14, 18,0.08)` in light.
  static Color inputBorder(Brightness b) =>
      b == Brightness.dark ? const Color(0x14E8EAED) : const Color(0x1415171B);

  /// Input text color — cream in dark, deep navy in light.
  static Color inputText(Brightness b) =>
      b == Brightness.dark ? textPrimary : darkBackground;

  /// Input hint / placeholder — slate (`#6B7A8E`) in dark,
  /// slate (`#8A95A6`) in light.
  static Color inputHint(Brightness b) =>
      b == Brightness.dark ? textTertiary : textTertiaryMobile;

  /// Opaque cards match the panel and extension; grain stays on the canvas.
  static Color cardFill(Brightness b) =>
      b == Brightness.dark ? mobileSurface : onBrandRed;

  static Color cardBorder(Brightness b) => onSurface(b).withValues(alpha: 0.10);

  /// Neutral OFF-state track for the compact [AppToggle] — a muted grey that
  /// reads clearly as "off" (not disabled) in both themes.
  static Color toggleTrackOff(Brightness b) =>
      b == Brightness.dark ? const Color(0x33E8EAED) : const Color(0x3315171B);

  /// Footer overlay on a glass card — nearly transparent navy tint in
  /// light mode (`rgba(12, 14, 18,0.015)`) and a nearly transparent cream
  /// tint in dark mode (`rgba(232, 234, 237,0.02)`). Used to subtly set the
  /// card footer apart from the main card body without introducing a
  /// distinct surface colour.
  static Color cardFooterOverlay(Brightness b) =>
      b == Brightness.dark ? const Color(0x05E8EAED) : const Color(0x0415171B);

  /// Bottom navigation stays opaque beneath its decorative grain.
  static Color navBackground(Brightness b) =>
      b == Brightness.dark ? bottomNavBackground : onBrandRed;

  /// Bottom nav top border — `rgba(232, 234, 237,0.06)` in dark,
  /// `rgba(12, 14, 18,0.06)` in light.
  static Color navBorder(Brightness b) =>
      b == Brightness.dark ? const Color(0x0FE8EAED) : const Color(0x0F15171B);

  /// Opaque surface for sheets and drawers above the textured canvas.
  static Color modalBackground(Brightness b) =>
      b == Brightness.dark ? mobileSurface : onBrandRed;

  /// The light settings drawer is a clean white surface without a tint.
  static Color drawerBackground(Brightness b) =>
      b == Brightness.dark ? mobileSurface : onBrandRed;

  /// Card / elevated surface — kept for back-compat with code paths that
  /// expect a fully opaque tile (refresh indicators, dropdown menus).
  /// New surfaces use [cardFill] + [cardBorder].
  static Color cardSurface(Brightness b) =>
      b == Brightness.dark ? mobileSurface : lightSurface;

  /// Premium / billing accent — `#F0C040` in dark, `#D4820A` in light.
  /// Mirrors the prototype's `--cv-premium-amber` token across themes.
  static Color premium(Brightness b) =>
      b == Brightness.dark ? premiumAmber : const Color(0xFFD4820A);

  /// Icon in default (non-interactive) state.
  static Color iconDefault(Brightness b) =>
      b == Brightness.dark ? textSecondary : const Color(0xFF5A6478);

  /// Drop-shadow tint for floating overlays (autocomplete dropdowns,
  /// popovers). Slightly stronger in dark mode where the overlay sits on
  /// a darker backdrop and needs more separation. Black at 30% (dark) /
  /// 15% (light) keeps the lift subtle without a hard edge.
  static Color dropdownShadow(Brightness b) =>
      b == Brightness.dark ? const Color(0x4D000000) : const Color(0x26000000);
}
