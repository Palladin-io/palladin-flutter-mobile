import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/theme/app_colors.dart';
import 'package:mobile_palladin/core/theme/app_spacing.dart';
import 'package:mobile_palladin/features/auth/presentation/widgets/oauth_button.dart';

void main() {
  testWidgets('buttons use the app glass outline surface', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: OAuthButton(
            label: 'Resend email',
            icon: const Icon(Icons.mail),
          ),
        ),
      ),
    );

    final button = tester.widget<OutlinedButton>(find.byType(OutlinedButton));
    expect(
      button.style?.backgroundColor?.resolve(<WidgetState>{
        WidgetState.disabled,
      }),
      AppColors.cardFill(Brightness.dark),
    );
    expect(
      tester.getSize(find.byType(OAuthButton)).height,
      AppSpacing.controlHeight,
    );
  });

  testWidgets('labels use the primary button typography', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Column(
          children: [
            OAuthButton(label: 'Resend email', icon: Icon(Icons.mail)),
          ],
        ),
      ),
    );

    final text = tester.widget<Text>(find.text('Resend email'));
    expect(text.style?.fontSize, 13);
    expect(text.style?.fontWeight, FontWeight.w600);
    expect(text.style?.height, isNull);
  });

  testWidgets('label stays on the button axis independently of the icon', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              child: OAuthButton(
                label: 'Resend email',
                icon: const Icon(Icons.mail),
                onPressed: () {},
              ),
            ),
          ),
        ),
      ),
    );

    expect(
      tester.getCenter(find.text('Resend email')).dx,
      closeTo(tester.getCenter(find.byType(OAuthButton)).dx, 0.1),
    );
  });
}
