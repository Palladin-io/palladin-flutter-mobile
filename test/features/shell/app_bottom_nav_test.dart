import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/widgets/brand_grain_surface.dart';
import 'package:mobile_palladin/features/shell/presentation/widgets/app_bottom_nav.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('navbar retains grain in $brightness without blocking tabs', (
      tester,
    ) async {
      int? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            bottomNavigationBar: AppBottomNav(
              currentIndex: AppBottomNav.tabHome,
              onTap: (index) => selected = index,
            ),
          ),
        ),
      );
      final grain = find.descendant(
        of: find.byType(AppBottomNav),
        matching: find.byType(BrandGrainOverlay),
      );
      expect(grain, findsOneWidget);
      expect(tester.getSize(grain).height, greaterThan(0));
      expect(
        tester.getRect(grain).bottom,
        tester.getRect(find.byType(AppBottomNav)).bottom,
      );
      await tester.tap(find.text('Entries'));
      expect(selected, AppBottomNav.tabEntries);
    });
  }

  testWidgets(
    'library item is Entries with a key icon and remains the first slot',
    (tester) async {
      int? selected;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            bottomNavigationBar: AppBottomNav(
              currentIndex: AppBottomNav.tabEntries,
              onTap: (index) => selected = index,
            ),
          ),
        ),
      );
      expect(find.text('Entries'), findsOneWidget);
      expect(find.text('Vaults'), findsNothing);
      expect(find.byIcon(Icons.key), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Entries')).dx,
        lessThan(tester.getTopLeft(find.text('Agents')).dx),
      );
      await tester.tap(find.text('Entries'));
      expect(selected, AppBottomNav.tabEntries);
      expect(find.text('Settings'), findsOneWidget);
    },
  );
}
