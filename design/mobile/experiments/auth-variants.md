# Authentication visual comparison

Run `python3 design/mobile/build_auth_variants.py`, then open
`http://127.0.0.1:5461/auth-compare.html` using the existing preview server.
The builder patches disposable copies of actual Flutter components. It does
not connect to the backend or change the default product source.

## Current selection

- Dark A: broad shield-centered light; unchanged by the light experiments.
- Light A1: the subtle sandy middle tone from the shared authenticated
  `AppColors.canvasGradient(Brightness.light)`, used as a uniform base.
  A visible white radial bloom is centered on the shield, with white panel
  particles layered above it. The previous particle-only variants were too
  uniform. The bloom uses alpha stops 98%, 84%, 36%, 0% at radii 0, 18%, 52%, 100%.
- Light variants: A bloom 560dp / grain 720dp, B bloom 760dp / grain 960dp,
  C bloom 980dp / grain 1200dp. Dark is unchanged.

`panel-grain.png` is a browser rasterization of the web panel's canonical
`public/textures/brand-grain.svg` at 256px, displayed as a repeating 180dp tile.
The decorative 1400dp layer is anchored in BrandHero. Inputs remain opaque.

The wordmark loads local `landing-page/assets/social/Inter.ttf` from the sibling
root repository before rendering, with weight 800 and -0.01em tracking matching
the web declaration. The extension uses a platform-dependent system-font stack.

Login and unlock, light and dark, are available in the comparison. These are
local design fixtures; adopting the selected recipe in default product components
is a separate step from building the comparison.

## Grain contrast revision

The white bloom was still too subtle on the light base. The base panel grain
now fades in away from the shield (mask alpha 12.5%, 100%, 75% at radial
stops 0, 42%, 100%). A/B/C grain opacity is 32%/42%/52%; white bloom diameter
is 680/800/920dp. The sandy base and dark recipe remain unchanged.

## Selected blend

Restore the previous 16% panel grain and its outward fade. Keep revision 9
variant B upper bloom (800dp) and white particles (960dp, 85%). This is the
current light preview selection; dark is unchanged.
