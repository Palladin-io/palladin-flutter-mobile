import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/domain/entities/custom_field.dart';
import 'package:mobile_palladin/features/vault/presentation/widgets/custom_fields_editor.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

void main() {
  testWidgets('saves custom field labels in NFC within the grant label limit', (
    tester,
  ) async {
    List<CustomField>? emitted;
    bool? emittedValid;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          // The Entry form rebuilds the editor on every change.
          body: StatefulBuilder(
            builder: (context, setState) => CustomFieldsEditor(
              initial: [
                CustomField.text(
                  id: '11111111-2222-4333-8444-555555555555',
                  label: 'Old',
                  value: 'synthetic',
                ),
              ],
              onChanged: (fields, valid) => setState(() {
                emitted = fields;
                emittedValid = valid;
              }),
            ),
          ),
        ),
      ),
    );
    final labelField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.maxLength == CustomField.maxAgentFieldLabel,
    );
    expect(CustomField.maxAgentFieldLabel, 128);
    await tester.enterText(labelField.first, 'Café');
    await tester.pump();
    expect(emitted?.single.label, 'Café');

    // 65 emoji are 65 graphemes but 130 UTF-16 code units.
    await tester.enterText(labelField.first, '\u{1F511}' * 65);
    await tester.pump();
    expect(emittedValid, isFalse);
    expect(find.text('Use at most 128 characters.'), findsOneWidget);
  });
}
