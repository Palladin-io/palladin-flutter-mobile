import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/theme/app_colors.dart';
import 'package:mobile_palladin/core/widgets/auth_brand_layout.dart';
import 'package:mobile_palladin/core/widgets/brand_grain_surface.dart';
import 'package:mobile_palladin/core/widgets/brand_hero.dart';

void main() {
  testWidgets(
    'light auth canvas and shield lighting stay stable when keyboard resizes form',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      const capture = ValueKey('auth-capture');
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.light),
          home: const RepaintBoundary(
            key: capture,
            child: Scaffold(
              body: AuthBrandBackground(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      SizedBox(height: 96),
                      BrandHero(textColor: AppColors.darkBackground),
                      SizedBox(height: 120),
                      TextField(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<List<int>> upperPixels() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(capture),
        );
        final image = await boundary.toImage();
        try {
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          return data.buffer.asUint8List().sublist(0, 390 * 180 * 4);
        } finally {
          image.dispose();
        }
      }

      await tester.runAsync(() async {
        final context = tester.element(find.byType(BrandHero));
        await precacheImage(
          const AssetImage('assets/images/logo.png'),
          context,
        );
        await precacheImage(
          const AssetImage('assets/images/panel-grain.png'),
          context,
        );
      });
      await tester.pumpAndSettle();
      final before = await tester.runAsync(upperPixels);
      final shield = find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is AssetImage &&
            (w.image as AssetImage).assetName == 'assets/images/logo.png',
      );
      final shieldBefore = tester.getRect(shield);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(tester.getRect(shield), shieldBefore);
      expect(
        await tester.runAsync(upperPixels),
        before,
        reason:
            'Keyboard must resize form, not recolor the canvas around the shield',
      );
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(await tester.runAsync(upperPixels), before);
    },
  );

  for (final keyboard in [0.0, 300.0]) {
    testWidgets(
      'light shield decoration is independent of form viewport clipping with keyboard $keyboard',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        addTearDown(tester.view.reset);
        const capture = ValueKey('clip-capture');
        Future<List<int>> render(
          bool narrowViewport, {
          double scroll = 0,
        }) async {
          const content = Column(
            children: [
              SizedBox(height: 96),
              BrandHero(textColor: AppColors.darkBackground),
              SizedBox(height: 900),
            ],
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(brightness: Brightness.light),
              home: RepaintBoundary(
                key: capture,
                child: Scaffold(
                  body: AuthBrandBackground(
                    child: narrowViewport
                        ? const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 35),
                            child: SingleChildScrollView(child: content),
                          )
                        : const SingleChildScrollView(
                            child: Padding(
                              padding: EdgeInsets.symmetric(horizontal: 35),
                              child: content,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          );
          await tester.runAsync(() async {
            final context = tester.element(find.byType(BrandHero));
            await precacheImage(
              const AssetImage('assets/images/logo.png'),
              context,
            );
            await precacheImage(
              const AssetImage('assets/images/panel-grain.png'),
              context,
            );
          });
          await tester.pumpAndSettle();
          tester
              .state<ScrollableState>(find.byType(Scrollable))
              .position
              .jumpTo(scroll);
          await tester.pumpAndSettle();
          return (await tester.runAsync(() async {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(capture),
            );
            final image = await boundary.toImage();
            try {
              return (await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!.buffer.asUint8List().sublist(0, 390 * 180 * 4);
            } finally {
              image.dispose();
            }
          }))!;
        }

        final fullWidth = await render(false);
        final narrow = await render(true);
        final differences = [
          for (var i = 0; i < fullWidth.length; i++)
            if (fullWidth[i] != narrow[i]) i,
        ];
        expect(
          differences.take(10).toList(),
          isEmpty,
          reason:
              'Narrow auth forms must not cut the shield bloom/grain into a visible band',
        );
        final scrolled = await render(true, scroll: 80);
        for (var y = 0; y < 100; y++) {
          for (var x = 0; x < 30; x++) {
            for (var channel = 0; channel < 4; channel++) {
              final before = fullWidth[((y + 80) * 390 + x) * 4 + channel];
              final after = scrolled[(y * 390 + x) * 4 + channel];
              expect(
                (before - after).abs(),
                lessThanOrEqualTo(1),
                reason:
                    'Decoration must follow the scrolling shield, without moving the form outside its clip',
              );
            }
          }
        }
        expect(scrolled, isNot(fullWidth));
      },
    );
  }

  for (final brightness in Brightness.values) {
    testWidgets('auth uses the approved canvas in $brightness', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: const Scaffold(
            body: AuthBrandBackground(child: SizedBox.expand()),
          ),
        ),
      );

      expect(
        find.byType(BrandGrainOverlay),
        brightness == Brightness.dark ? findsOneWidget : findsNothing,
      );
      final background = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(AuthBrandBackground),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(
        (background.decoration as BoxDecoration).gradient,
        AppColors.authGradient(brightness),
      );
    });
  }

  testWidgets('caps auth content at 320px after the minimum side gutters', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: AuthContentWidth(
              child: ColoredBox(key: ValueKey('content'), color: Colors.red),
            ),
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byKey(const ValueKey('content'))).width, 320);
  });
}
