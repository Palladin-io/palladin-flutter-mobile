import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/approval/presentation/widgets/grant_methods_selector.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant_method.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

void main() {
  Future<List<List<GrantMethod>>> pumpSelector(
    WidgetTester tester, {
    required List<GrantMethod> value,
    List<GrantMethod>? allowed,
  }) async {
    final changes = <List<GrantMethod>>[];
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: GrantMethodsSelector(
            value: value,
            allowed: allowed,
            onChanged: changes.add,
          ),
        ),
      ),
    );
    return changes;
  }

  testWidgets('All selects the explicit set of every channel', (tester) async {
    final changes = await pumpSelector(tester, value: const []);
    await tester.tap(find.text('Select delivery'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(find.text('The agent sees the secret'), findsNWidgets(1));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(changes.single, kGrantMethodsDisplayOrder);
    expect(
      serializeGrantMethods(changes.single),
      'Get, Exec, Inject, Hermes, Playwright',
    );
  });

  testWidgets('summarises every channel as All and warns about Direct', (
    tester,
  ) async {
    await pumpSelector(tester, value: kGrantMethodsDisplayOrder);
    expect(find.text('All'), findsOneWidget);
    expect(find.text('The agent sees the secret'), findsOneWidget);
  });

  testWidgets('a restricted request hides All and disables other channels', (
    tester,
  ) async {
    final changes = await pumpSelector(
      tester,
      value: const [GrantMethod.inject, GrantMethod.hermes],
      allowed: const [GrantMethod.inject, GrantMethod.hermes],
    );
    expect(find.text('Palladin extension, Hermes'), findsOneWidget);
    await tester.tap(find.text('Palladin extension, Hermes'));
    await tester.pumpAndSettle();

    expect(find.text('All'), findsNothing);
    await tester.tap(find.text('Direct'));
    await tester.pumpAndSettle();
    expect(find.text('The agent sees the secret'), findsNothing);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(changes.single, const [GrantMethod.inject, GrantMethod.hermes]);
  });
}
