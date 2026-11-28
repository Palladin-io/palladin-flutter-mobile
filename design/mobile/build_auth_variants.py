"""Disposable auth experiments using the actual Flutter auth screens.

No product source is changed. Local font is copied from the landing reference.
"""
from pathlib import Path
import shutil
import subprocess
import tempfile
from build_entry_variants import ROOT, FLUTTER, replace

OUTPUT = ROOT / 'build/auth-variants'
FONT = ROOT.parent / 'claw-vault/landing-page/assets/social/Inter.ttf'

def main():
    with tempfile.TemporaryDirectory(prefix='palladin-auth-variants-') as temp:
        work = Path(temp)
        for folder in ('lib', 'assets', 'web', 'design'):
            shutil.copytree(ROOT / folder, work / folder)
        for file in ('pubspec.yaml', 'pubspec.lock', '.metadata', '.flutter-plugins-dependencies', 'l10n.yaml'):
            if (ROOT / file).exists():
                shutil.copy2(ROOT / file, work / file)
        (work / '.dart_tool').mkdir()
        for file in ('package_config.json', 'package_graph.json'):
            shutil.copy2(ROOT / '.dart_tool' / file, work / '.dart_tool' / file)
        shutil.copy2(FONT, work / 'assets/images/reference-inter.ttf')
        replace(work, 'design/mobile/main.dart', "import 'package:flutter/material.dart';", "import 'package:flutter/material.dart';\nimport 'package:flutter/services.dart';")
        replace(work, 'design/mobile/main.dart', '  PreviewBinding();', "  PreviewBinding();\n  await (FontLoader('PalladinReference')..addFont(rootBundle.load('assets/images/reference-inter.ttf'))).load();")
        replace(work, 'design/mobile/main.dart', 'themeMode: context.watch<ThemeCubit>().state', "themeMode: Uri.base.queryParameters['theme'] == 'light' ? ThemeMode.light : ThemeMode.dark")
        replace(work, 'design/mobile/bootstrap.dart', 'PreviewAuth() : super(demoSession())', "PreviewAuth() : super(Uri.base.queryParameters['screen'] == 'login' ? const AuthUnauthenticated() : demoSession(locked: true))")
        shutil.copy2(ROOT / 'design/mobile/experiments/panel-grain.png', work / 'assets/images/panel-grain.png')
        hero = 'lib/core/widgets/brand_hero.dart'
        replace(work, hero, "import 'package:google_fonts/google_fonts.dart';", "import 'dart:ui' show FontVariation;")
        replace(work, hero, 'style: GoogleFonts.inter(', "style: TextStyle(\n              fontFamily: 'PalladinReference',\n              fontVariations: const [FontVariation('wght', 800)],")
        replace(work, hero, 'width: 360,\n              height: 360,\n              top: (72 - 360) / 2,', "width: 840,\n              height: 840,\n              top: (72 - 840) / 2,")
        replace(work, hero, "            Image.asset('assets/images/logo.png', height: 72),", """            if (Theme.of(context).brightness == Brightness.light)
              Positioned(
                width: 1400, height: 1400, top: (72 - 1400) / 2,
                child: IgnorePointer(child: Opacity(
                  opacity: 0.16,
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (rect) => const RadialGradient(
                      colors: [Colors.white, Color(0x40FFFFFF)],
                      stops: [0.12, 1], radius: 0.5,
                    ).createShader(rect),
                    child: Image.asset('assets/images/panel-grain.png', repeat: ImageRepeat.repeat, scale: 256 / 180, alignment: Alignment.topLeft),
                  ),
                )),
              ),
            if (Theme.of(context).brightness == Brightness.light)
              Positioned(
                width: Uri.base.queryParameters['variant'] == 'a' ? 680 : Uri.base.queryParameters['variant'] == 'b' ? 800 : 920,
                height: Uri.base.queryParameters['variant'] == 'a' ? 680 : Uri.base.queryParameters['variant'] == 'b' ? 800 : 920,
                top: (72 - (Uri.base.queryParameters['variant'] == 'a' ? 680 : Uri.base.queryParameters['variant'] == 'b' ? 800 : 920)) / 2,
                child: IgnorePointer(child: DecoratedBox(
                  decoration: BoxDecoration(gradient: RadialGradient(
                    radius: 0.5,
                    colors: [
                      AppColors.onBrandRed.withValues(alpha: 0.98),
                      AppColors.onBrandRed.withValues(alpha: 0.84),
                      AppColors.onBrandRed.withValues(alpha: 0.36),
                      AppColors.onBrandRed.withValues(alpha: 0),
                    ],
                    stops: const [0, 0.18, 0.52, 1],
                  )),
                )),
              ),
            if (Theme.of(context).brightness == Brightness.light)
              Positioned(
                width: Uri.base.queryParameters['variant'] == 'c' ? 1200 : Uri.base.queryParameters['variant'] == 'b' ? 960 : 720,
                height: Uri.base.queryParameters['variant'] == 'c' ? 1200 : Uri.base.queryParameters['variant'] == 'b' ? 960 : 720,
                top: (72 - (Uri.base.queryParameters['variant'] == 'c' ? 1200 : Uri.base.queryParameters['variant'] == 'b' ? 960 : 720)) / 2,
                child: IgnorePointer(child: Opacity(
                  opacity: Uri.base.queryParameters['variant'] == 'a' ? 0.65 : Uri.base.queryParameters['variant'] == 'b' ? 0.85 : 1,
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (rect) => const RadialGradient(
                      radius: 0.5,
                      colors: [Colors.white, Color(0xBFFFFFFF), Color(0x00FFFFFF)],
                      stops: [0, 0.35, 1],
                    ).createShader(rect),
                    child: ColorFiltered(
                      // White particles use the panel texture's luminance as alpha.
                      colorFilter: const ColorFilter.matrix([
                        0, 0, 0, 0, 255,
                        0, 0, 0, 0, 255,
                        0, 0, 0, 0, 255,
                        0.2126, 0.7152, 0.0722, 0, 0,
                      ]),
                      child: Image.asset('assets/images/panel-grain.png', repeat: ImageRepeat.repeat, scale: 256 / 180, alignment: Alignment.topLeft),
                    ),
                  ),
                )),
              ),
            Image.asset('assets/images/logo.png', height: 72),""")
        colors = 'lib/core/theme/app_colors.dart'
        path = work / colors
        text = path.read_text()
        start = text.index('  static RadialGradient authShieldBloom(')
        end = text.index('\n  static Color canvasGrain', start)
        text = text[:start] + '''  static RadialGradient authShieldBloom(Brightness b) {
    final variant = 'a';
    final dark = b == Brightness.dark;
    return RadialGradient(
      radius: 0.5,
      colors: [
        onBrandRed.withValues(alpha: dark ? (variant == 'a' ? 0.09 : variant == 'b' ? 0.055 : 0.025) : 0.0),
        transparent,
      ],
    );
  }
''' + text[end:]
        path.write_text(text)
        background = work / 'lib/core/widgets/auth_brand_layout.dart'
        text = background.read_text().replace("import 'app_canvas_background.dart';", "import '../theme/app_colors.dart';\nimport 'brand_grain_surface.dart';")
        text = text.replace('Widget build(BuildContext context) => AppCanvasBackground(child: child);', '''Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final variant = Uri.base.queryParameters['variant'] ?? 'a';
    final base = dark ? AppColors.darkBackground : AppColors.onBrandRed;
    final Gradient background;
    if (dark) {
      background = LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft, colors: [AppColors.mobileSurface, base]);
    } else {
      final sand = AppColors.canvasGradient(Brightness.light).colors[1];
      background = LinearGradient(colors: [sand, sand]);
    }
    return DecoratedBox(
      decoration: BoxDecoration(gradient: background),
      child: Stack(children: [
        if (dark) Positioned.fill(child: BrandGrainOverlay(grain: AppColors.onSurface(Theme.of(context).brightness).withValues(alpha: 0.065))),
        child,
      ]),
    );
  }''')
        background.write_text(text)
        replace(work, 'lib/features/unlock/presentation/pages/unlock_page.dart',
            'borderColor: hasError ? AppColors.brandRed : null,',
            'borderColor: hasError ? AppColors.brandRed : Theme.of(context).brightness == Brightness.light ? AppColors.inputBorder(Brightness.light) : null,')
        replace(work, 'lib/features/auth/presentation/widgets/auth_brand_header.dart',
            'textColor: AppColors.onSurfaceSubtle(brightness)',
            'textColor: AppColors.onSurfaceMuted(brightness)')

        OUTPUT.mkdir(parents=True, exist_ok=True)
        with (OUTPUT / 'build.log').open('w') as log:
            subprocess.run([FLUTTER, 'build', 'web', '--no-pub', '-t', 'design/mobile/main.dart', '--base-href', '/variants/auth/', '--output', str(OUTPUT / 'app')], cwd=work, stdout=log, stderr=subprocess.STDOUT, check=True)
        subprocess.run(['python3', str(ROOT / 'design/mobile/prepare_preview.py'), str(OUTPUT / 'app')], check=True)
        shutil.copytree(OUTPUT / 'app', ROOT / 'build/mobile-preview/variants/auth', dirs_exist_ok=True)
        shutil.copy2(ROOT / 'design/mobile/public/auth-compare.html', ROOT / 'build/mobile-preview/auth-compare.html')
        print('http://127.0.0.1:5461/auth-compare.html')

if __name__ == '__main__':
    main()
