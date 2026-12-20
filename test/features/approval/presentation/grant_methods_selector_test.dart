import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/approval/presentation/widgets/grant_methods_selector.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant_method.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

void main() {
  final directWarning = find.textContaining(
    'The agent sees the secret',
    findRichText: true,
  );

  Future<List<List<GrantMethod>>> pumpSelector(
    WidgetTester tester, {
    required List<GrantMethod> value,
    List<GrantMethod> requested = const [],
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
            requested: requested,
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
    expect(
      find.textContaining('The agent sees the secret', findRichText: true),
      findsNWidgets(1),
    );
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(changes.single, kGrantMethodsDisplayOrder);
    expect(
      serializeGrantMethods(changes.single),
      'Get, Exec, Inject, Hermes, Playwright',
    );
  });

  testWidgets(
    'summarises every channel as All with a collapsed Direct warning',
    (tester) async {
      await pumpSelector(tester, value: kGrantMethodsDisplayOrder);
      expect(find.text('All'), findsOneWidget);
      expect(directWarning, findsNothing);

      await tester.tap(find.byTooltip('Show warning'));
      await tester.pumpAndSettle();
      expect(directWarning, findsOneWidget);

      await tester.tap(find.byTooltip('Hide warning'));
      await tester.pumpAndSettle();
      expect(directWarning, findsNothing);
    },
  );

  testWidgets('deselecting Direct hides the toggle and reselecting starts '
      'collapsed', (tester) async {
    await pumpSelector(tester, value: const [GrantMethod.get]);
    await tester.tap(find.byTooltip('Show warning'));
    await tester.pumpAndSettle();
    expect(directWarning, findsOneWidget);

    await pumpSelector(tester, value: const [GrantMethod.inject]);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Show warning'), findsNothing);
    expect(find.byTooltip('Hide warning'), findsNothing);
    expect(directWarning, findsNothing);

    await pumpSelector(tester, value: const [GrantMethod.get]);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Show warning'), findsOneWidget);
    expect(directWarning, findsNothing);
  });

  testWidgets('in a restricted request All selects exactly the requested set', (
    tester,
  ) async {
    const requested = [GrantMethod.inject, GrantMethod.hermes];
    final changes = await pumpSelector(
      tester,
      value: const [GrantMethod.inject],
      requested: requested,
    );
    await tester.tap(find.text('Palladin extension'));
    await tester.pumpAndSettle();

    expect(find.text('Every method the agent requested.'), findsOneWidget);
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(changes.single, requested);
  });

  testWidgets('a restricted summary lists the channels instead of All', (
    tester,
  ) async {
    await pumpSelector(
      tester,
      value: const [GrantMethod.inject, GrantMethod.hermes],
      requested: const [GrantMethod.inject, GrantMethod.hermes],
    );
    expect(find.text('All'), findsNothing);
    expect(find.text('Palladin extension, Hermes'), findsOneWidget);
  });

  testWidgets('the approver can add a channel the agent did not request', (
    tester,
  ) async {
    final changes = await pumpSelector(
      tester,
      value: const [GrantMethod.inject],
      requested: const [GrantMethod.inject],
    );
    await tester.tap(find.text('Palladin extension'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Script'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(changes.single, [GrantMethod.inject, GrantMethod.exec]);
  });
}
