import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/data/import/import_engine.dart';
import 'package:mobile_palladin/features/vault/data/import/import_models.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/import_wizard_state.dart';
import 'package:mobile_palladin/features/vault/presentation/widgets/import_preview_list.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

void main() {
  testWidgets('a skipped passkey shows its reason and cannot be selected', (
    tester,
  ) async {
    final parsed = (ImportEngine.parse(
      Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'folders': <Object>[],
            'items': [
              {
                'type': 1,
                'name': 'Fjord Travel',
                'login': {
                  'fido2Credentials': [
                    {'keyAlgorithm': 'ECDSA', 'keyCurve': 'P-384'},
                    {'keyAlgorithm': 'ECDSA', 'keyCurve': 'P-256', 'counter': '2'},
                  ],
                },
              },
            ],
          }),
        ),
      ),
    ) as ImportParsed).result;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ImportPreviewList(
            state: ImportWizardPreview(
              format: parsed.format,
              items: [
                for (final entry in parsed.entries)
                  ImportPreviewItem(parsed: entry),
              ],
              skippedCount: 0,
              conflictStrategy: ImportConflictStrategy.rename,
            ),
            onToggle: (_) {},
            onStrategy: (_) {},
            onImport: () {},
          ),
        ),
      ),
    );

    expect(
      find.text('Skipped - unsupported algorithm (ECDSA P-384)'),
      findsOneWidget,
    );
    expect(
      find.text('Skipped - used on one device (counter is not zero)'),
      findsOneWidget,
    );
    expect(find.byType(Checkbox), findsNothing);
  });
}
