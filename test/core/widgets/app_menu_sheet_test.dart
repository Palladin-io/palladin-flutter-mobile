import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/theme/app_spacing.dart';
import 'package:mobile_palladin/core/widgets/app_menu_sheet.dart';

void main() {
  testWidgets('a menu opened from a shell tab has no navigation-inset gap', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          // A shell tab's nested Navigator reserves the bottom navigation.
          body: MediaQuery(
            data: const MediaQueryData(padding: EdgeInsets.only(bottom: 120)),
            child: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute(
                builder: (context) => TextButton(
                  onPressed: () => showAppMenuSheet<int>(
                    context: context,
                    items: const [
                      AppMenuItem(value: 1, icon: Icons.science, label: 'One'),
                    ],
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    final rowBottom = tester.getBottomLeft(find.byType(InkWell).last).dy;
    final sheetBottom = tester.getBottomLeft(find.byType(SafeArea).last).dy;
    expect(sheetBottom - rowBottom, AppSpacing.sm);
  });
}
