import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/agents/domain/agent_guardians.dart';
import 'package:mobile_palladin/features/agents/presentation/guardians/guardian_rows.dart';
import 'package:mobile_palladin/features/agents/presentation/guardians/guardian_sheets.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

Widget _host(Widget child) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);

void main() {
  testWidgets('a new preview disables Confirm until it completes', (
    tester,
  ) async {
    final ready = <bool>[];
    Widget footer(Future<RevokedAccess> preview) => _host(
      PreviewGatedFooter(
        preview: preview,
        actions: (previewReady) {
          ready.add(previewReady);
          return const SizedBox();
        },
      ),
    );

    await tester.pumpWidget(footer(Future.value(noRevokedAccess)));
    await tester.pump();
    expect(ready.last, isTrue);

    final next = Completer<RevokedAccess>();
    await tester.pumpWidget(footer(next.future));
    expect(ready.last, isFalse);

    next.complete(noRevokedAccess);
    await tester.pumpAndSettle();
    expect(ready.last, isTrue);
  });

  testWidgets('a person without a resolved name keeps a neutral avatar', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(const GuardianAvatar(person: (id: 'user-1', name: ''))),
    );

    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.person_outline), findsOneWidget);
  });
}
