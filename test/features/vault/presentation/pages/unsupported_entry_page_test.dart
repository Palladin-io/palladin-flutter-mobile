import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/edit_entry_cubit.dart';
import 'package:mobile_palladin/features/vault/presentation/pages/entry_detail_page.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';
import 'package:mocktail/mocktail.dart';

class _Cubit extends MockCubit<EditEntryState> implements EditEntryCubit {}

void main() {
  testWidgets('an unsupported Entry offers only an update hint and Delete', (
    tester,
  ) async {
    final cubit = _Cubit();
    whenListen(
      cubit,
      const Stream<EditEntryState>.empty(),
      initialState: const EditEntryInitial(),
    );
    when(
      () => cubit.deleteEntry(vaultId: 'vault', entryId: 'entry'),
    ).thenAnswer((_) async {});
    getIt.registerFactory<EditEntryCubit>(() => cubit);
    addTearDown(getIt.reset);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => EntryDetailPage.push(
              context,
              showSharing: true,
              entry: EntryEntity(
                id: 'entry',
                vaultId: 'vault',
                label: 'Company VPN',
                type: EntryType.unsupported,
                createdAt: DateTime.utc(2026),
                updatedAt: DateTime.utc(2026),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Company VPN'), findsOneWidget);
    expect(find.text('Update the app to open this Entry.'), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(find.byIcon(Icons.share_outlined), findsNothing);

    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    verifyNever(() => cubit.deleteEntry(vaultId: 'vault', entryId: 'entry'));
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextButton).last,
      ),
    );
    await tester.pumpAndSettle();
    verify(
      () => cubit.deleteEntry(vaultId: 'vault', entryId: 'entry'),
    ).called(1);
  });
}
