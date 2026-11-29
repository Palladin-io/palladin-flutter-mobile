import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/theme/app_colors.dart';
import 'package:mobile_palladin/core/widgets/brand_grain_surface.dart';

Future<void> mountGrain(
  WidgetTester tester,
  Brightness brightness, {
  bool shield = false,
  Size size = const Size(240, 360),
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Center(
        child: RepaintBoundary(
          key: const ValueKey('decoration'),
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: ColoredBox(
              color: AppColors.cardFill(brightness),
              child: BrandGrainOverlay(
                grain: AppColors.canvasGrain(brightness),
                bloom: AppColors.navigationBloom(brightness),
                centeredAtShield: shield,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 150)),
  );
  await tester.pumpAndSettle();
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(BrandGrainOverlay),
      matching: find.byType(CustomPaint),
    ),
  );
  expect(
    (Canvas canvas) => paint.painter!.paint(canvas, size),
    paintsExactlyCountTimes(#saveLayer, 0),
  );
}

// A single shader rounds once; the reference rounded both intermediate layers.
// Permit at most two 8-bit rounding steps per channel, never a missing/blurred texture.
class _RoundingComparator extends LocalFileComparator {
  _RoundingComparator(super.testFile);
  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    Future<Uint8List> pixels(Uint8List bytes) async {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      try {
        return (await frame.image.toByteData())!.buffer.asUint8List();
      } finally {
        frame.image.dispose();
        codec.dispose();
      }
    }

    final expected = await pixels(
      Uint8List.fromList(await getGoldenBytes(golden)),
    );
    final actual = await pixels(imageBytes);
    if (expected.length != actual.length) return false;
    for (var i = 0; i < expected.length; i++) {
      if ((expected[i] - actual[i]).abs() > 2) {
        return super.compare(imageBytes, golden);
      }
    }
    return true;
  }
}

void main() {
  final original = goldenFileComparator;
  setUpAll(() {
    goldenFileComparator = _RoundingComparator(
      Uri.parse('test/core/widgets/brand_grain_rendering_test.dart'),
    );
  });
  tearDownAll(() => goldenFileComparator = original);
  for (final brightness in Brightness.values) {
    for (final shield in [false, true]) {
      testWidgets('retains $brightness texture and bloom, shield=$shield', (
        tester,
      ) async {
        await mountGrain(tester, brightness, shield: shield);
        await expectLater(
          find.byKey(const ValueKey('decoration')),
          matchesGoldenFile('goldens/grain_${brightness.name}_$shield.png'),
        );
      });
    }
  }
  testWidgets('retains crisp grain at device pixel ratio 3', (tester) async {
    await mountGrain(tester, Brightness.dark);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('decoration')),
    );
    final image = await boundary.toImage(pixelRatio: 3);
    try {
      await expectLater(image, matchesGoldenFile('goldens/grain_dark_3x.png'));
    } finally {
      image.dispose();
    }
  });
  testWidgets('theme and geometry changes update an existing shader', (
    tester,
  ) async {
    await mountGrain(tester, Brightness.dark);
    await mountGrain(
      tester,
      Brightness.light,
      shield: true,
      size: const Size(360, 240),
    );
    await mountGrain(tester, Brightness.light, shield: true);
    await expectLater(
      find.byKey(const ValueKey('decoration')),
      matchesGoldenFile('goldens/grain_light_true.png'),
    );
    await tester.pumpWidget(const SizedBox());
    await mountGrain(tester, Brightness.dark);
    await expectLater(
      find.byKey(const ValueKey('decoration')),
      matchesGoldenFile('goldens/grain_dark_false.png'),
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'warm decoration does not allocate an offscreen composition layer',
    (tester) async {
      await mountGrain(tester, Brightness.dark);
      final paint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(BrandGrainOverlay),
          matching: find.byType(CustomPaint),
        ),
      );
      expect(
        (Canvas canvas) => paint.painter!.paint(canvas, const Size(240, 360)),
        paintsExactlyCountTimes(#saveLayer, 0),
      );
    },
  );
}
