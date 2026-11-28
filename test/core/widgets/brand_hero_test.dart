import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/theme/app_colors.dart';
import 'package:mobile_palladin/core/theme/app_spacing.dart';
import 'package:mobile_palladin/core/widgets/brand_hero.dart';

void main() {
  testWidgets('uses the approved mobile brand lockup proportions', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          textTheme: const TextTheme(
            headlineSmall: TextStyle(fontFamily: 'BrandInter'),
          ),
        ),
        home: const Scaffold(body: BrandHero(textColor: AppColors.onBrandRed)),
      ),
    );

    final image = tester.widget<Image>(
      find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.image is AssetImage &&
            (widget.image as AssetImage).assetName == 'assets/images/logo.png',
      ),
    );
    final heroColumn = tester.widget<Column>(
      find
          .descendant(of: find.byType(BrandHero), matching: find.byType(Column))
          .first,
    );
    final gap = heroColumn.children.whereType<SizedBox>().single;
    final wordmark = tester.widget<RichText>(find.byType(RichText));
    final style = wordmark.text.style!;

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.image is ExactAssetImage &&
            (widget.image as ExactAssetImage).assetName ==
                'assets/images/panel-grain.png',
      ),
      findsNWidgets(2),
    );
    expect(image.height, 72);
    expect(gap.height, AppSpacing.xxl + AppSpacing.xs);
    expect(style.fontFamily, 'PalladinBrand');
    expect(style.fontSize, 28);
    expect(style.fontWeight, FontWeight.w800);
    expect(style.letterSpacing, -0.28);
  });
}
