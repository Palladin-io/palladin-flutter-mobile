import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_entry_list_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/entry_archive_cubit.dart';
import 'package:mobile_palladin/features/vault/presentation/pages/entry_archive_page.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

class _Index extends Mock implements MemberIndexReader {}

class _Sync extends Mock implements MemberEntryListLoader {}

class _Restorer extends Mock implements EntryArchiveRestorer {}

class _Auth extends Mock implements AuthBloc {}

MemberIndexEntry _archived(String id, int type, String? icon) =>
    MemberIndexEntry(
      entryId: id,
      entryType: type,
      memberLabel: id,
      searchFields: const [],
      revision: '1',
      state: MemberEntryState.archived,
      iconReference: icon,
    );

void main() {
  testWidgets('Archive shows the chosen built-in icon or the type icon', (
    tester,
  ) async {
    final index = _Index();
    when(() => index.entries('vault')).thenReturn([
      _archived('Cloud login', 1, 'builtin:cloud'),
      _archived('Plain login', 1, null),
      _archived('Deploy script', 2, null),
    ]);
    final cubit = EntryArchiveCubit(
      vaultId: 'vault',
      index: index,
      sync: _Sync(),
      restorer: _Restorer(),
    )..loadLocal();
    addTearDown(cubit.close);
    final auth = _Auth();
    when(() => auth.state).thenReturn(const AuthUnauthenticated());
    when(() => auth.stream).thenAnswer((_) => const Stream<AuthState>.empty());

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<AuthBloc>.value(value: auth),
          BlocProvider<EntryArchiveCubit>.value(value: cubit),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: EntryArchivePage(vaultId: 'vault'),
        ),
      ),
    );

    Finder iconIn(String label, IconData icon) => find.descendant(
      of: find.ancestor(of: find.text(label), matching: find.byType(Row)).last,
      matching: find.byIcon(icon),
    );
    expect(iconIn('Cloud login', Icons.cloud), findsOneWidget);
    expect(iconIn('Plain login', Icons.lock), findsOneWidget);
    expect(iconIn('Deploy script', Icons.terminal), findsOneWidget);
  });
}
