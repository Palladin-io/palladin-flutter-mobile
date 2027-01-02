import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/features/onboarding/presentation/widgets/onboarding_text_field.dart';
import 'package:mobile_palladin/features/vault/data/services/key_entry_creation_service.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/create_entry_cubit.dart';
import 'package:mobile_palladin/features/vault/presentation/pages/add_entry_page.dart';
import 'package:mobile_palladin/features/vault/presentation/widgets/entry_form_widgets.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

class _MockEntryCreator extends Mock implements CanonicalEntryCreator {}

void main() {
  setUp(() async {
    await getIt.reset();
    final creator = _MockEntryCreator();
    getIt.registerFactory<CreateEntryCubit>(
      () => CreateEntryCubit(keyCreationService: creator),
    );
  });

  tearDown(() => getIt.reset());

  testWidgets(
    'applying TOTP to an incomplete entry reports that it is not saved',
    (tester) async {
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AddEntryPage(vaultId: 'vault'),
        ),
      );
      final add = find.text(l10n.totpAdd);
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      final sheet = find.byType(BottomSheet);
      await tester.enterText(
        find.descendant(of: sheet, matching: find.byType(TextField)).first,
        'JBSWY3DPEHPK3PXP',
      );
      await tester.tap(
        find.descendant(of: sheet, matching: find.text(l10n.entrySaveAction)),
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.totpEntryIncomplete), findsOneWidget);
      expect(find.text(l10n.totpAdd), findsNothing);
      expect(find.byType(AddEntryPage), findsOneWidget);
    },
  );

  testWidgets('shows the explicitly selected Vault in the form header', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AddEntryPage(vaultId: 'work-vault', vaultName: 'Work'),
      ),
    );
    expect(find.text('Work'), findsOneWidget);
    final appBar = tester.widget<AppBar>(find.byType(AppBar));
    expect(appBar.centerTitle, isFalse);
    expect(appBar.titleSpacing, 0);
  });

  testWidgets('card number and CVV are independently masked', (tester) async {
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));

    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AddEntryPage(vaultId: 'vault'),
      ),
    );

    await tester.tap(find.text(l10n.entryTypeCredential));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.entryTypeCreditCard).last);
    await tester.pumpAndSettle();

    Finder field(String label) => find.byWidgetPredicate(
      (widget) => widget is OnboardingTextField && widget.label == label,
    );
    Finder input(String label) =>
        find.descendant(of: field(label), matching: find.byType(TextField));
    Finder toggle(String label) => find.descendant(
      of: field(label),
      matching: find.byType(EntryObscureToggle),
    );
    bool isObscured(String label) =>
        tester.widget<TextField>(input(label)).obscureText;

    final cardNumber = l10n.entryCardNumberLabel;

    expect(isObscured(cardNumber), isTrue);
    expect(isObscured(l10n.entryCvvLabel), isTrue);
    await tester.enterText(input(l10n.entryCvvLabel), '012');
    expect(find.text('PIN (optional)'), findsNothing);

    await tester.ensureVisible(toggle(cardNumber));
    await tester.tap(toggle(cardNumber));
    await tester.pump();
    expect(isObscured(cardNumber), isFalse);
    expect(isObscured(l10n.entryCvvLabel), isTrue);
    await tester.ensureVisible(toggle(l10n.entryCvvLabel));
    await tester.tap(toggle(l10n.entryCvvLabel));
    await tester.pump();
    expect(isObscured(l10n.entryCvvLabel), isFalse);
  });
  testWidgets('a pasted IBAN is grouped and a wrong one shows an error', (
    tester,
  ) async {
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AddEntryPage(vaultId: 'vault'),
      ),
    );
    await tester.tap(find.text(l10n.entryTypeCredential));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.entryTypeBankAccount).last);
    await tester.pumpAndSettle();

    Finder finder(String label) => find.byWidgetPredicate(
      (widget) => widget is OnboardingTextField && widget.label == label,
    );
    OnboardingTextField field(String label) => tester.widget(finder(label));
    final iban = find.descendant(
      of: finder(l10n.entryIbanLabel),
      matching: find.byType(TextField),
    );
    await tester.enterText(iban, 'pl61109010140000071219812875');
    await tester.pump();
    expect(find.text('PL61 1090 1014 0000 0712 1981 2875'), findsOneWidget);
    expect(field(l10n.entryIbanLabel).feedbackVisible, isTrue);

    await tester.enterText(iban, 'pl61 1090 10140000071219812874');
    await tester.pump();
    expect(find.text('PL61 1090 1014 0000 0712 1981 2874'), findsOneWidget);
    expect(field(l10n.entryIbanLabel).feedbackVisible, isFalse);
    expect(find.byIcon(Icons.smart_toy_outlined), findsNothing);
    expect(find.text(l10n.totpAdd), findsNothing);
    expect(find.text(l10n.entryUrlLabel), findsNothing);
  });

  testWidgets(
    'OAuth-only creation adds distinct accounts and last removal restores validation',
    (tester) async {
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AddEntryPage(vaultId: 'vault'),
        ),
      );
      final label = find.byWidgetPredicate(
        (widget) =>
            widget is OnboardingTextField &&
            widget.hintText == l10n.entryLabelHint,
      );
      await tester.enterText(
        find.descendant(of: label, matching: find.byType(TextField)),
        'Synthetic service',
      );
      Future<void> add(String account) async {
        final add = find.byKey(const ValueKey('sign-in-method-add'));
        await tester.ensureVisible(add);
        await tester.tap(add);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('sign-in-method-provider')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(l10n.signInProviderGoogle).last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.descendant(
            of: find.byKey(const ValueKey('sign-in-method-account')),
            matching: find.byType(TextField),
          ),
          account,
        );
        await tester.tap(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.text(l10n.entrySaveAction),
          ),
        );
        await tester.pumpAndSettle();
      }

      await add('first@example.test');
      expect(
        tester.widget<EntrySaveButton>(find.byType(EntrySaveButton)).onPressed,
        isNotNull,
      );
      await add('second@example.test');
      expect(find.text('first@example.test'), findsOneWidget);
      expect(find.text('second@example.test'), findsOneWidget);
      for (var remaining = 2; remaining > 0; remaining--) {
        final edit = find
            .byWidgetPredicate(
              (widget) =>
                  widget is IconButton &&
                  widget.key.toString().contains('sign-in-method-edit-'),
            )
            .first;
        await tester.ensureVisible(edit);
        await tester.tap(edit);
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const ValueKey('sign-in-method-remove')),
        );
        await tester.tap(find.byKey(const ValueKey('sign-in-method-remove')));
        await tester.pumpAndSettle();
      }
      expect(
        tester.widget<EntrySaveButton>(find.byType(EntrySaveButton)).onPressed,
        isNull,
      );
      expect(find.text(l10n.entrySignInMethodNotSet), findsNothing);
      await add('third@example.test');
      final type = find.text(l10n.entryTypeCredential);
      await tester.ensureVisible(type);
      await tester.tap(type);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.entryTypeKey).last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sign-in-method-add')), findsNothing);
      expect(
        tester.widget<EntrySaveButton>(find.byType(EntrySaveButton)).onPressed,
        isNull,
      );
    },
  );
}
