import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/edit_entry_cubit.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/entry_agents_cubit.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/entry_history_cubit.dart';
import 'package:mobile_palladin/features/vault/presentation/pages/entry_detail_page.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

class _Auth extends MockBloc<AuthEvent, AuthState> implements AuthBloc {}

class _Edit extends MockCubit<EditEntryState> implements EditEntryCubit {}

class _Agents extends MockCubit<EntryAgentsState> implements EntryAgentsCubit {}

class _History extends MockCubit<EntryHistoryState>
    implements EntryHistoryCubit {}

void main() {
  for (final (type, openAgentsTab, showSharing, subtitle, tabs) in [
    for (final (agents, sharing) in [
      (false, false),
      (true, false),
      (false, true),
    ])
      (
        EntryType.passkey,
        agents,
        sharing,
        'Passkey · alice@example.com',
        ['Details', 'Logs', 'History'],
      ),
    (
      EntryType.bankAccount,
      true,
      false,
      null,
      ['Details', 'Sharing', 'Logs', 'History'],
    ),
  ]) {
    testWidgets('a ${type.name} shows only its tabs '
        '(agents=$openAgentsTab, sharing=$showSharing)', (tester) async {
      final auth = _Auth();
      final edit = _Edit();
      final agents = _Agents();
      final history = _History();
      whenListen(
        auth,
        const Stream<AuthState>.empty(),
        initialState: const AuthUnauthenticated(),
      );
      whenListen(
        edit,
        const Stream<EditEntryState>.empty(),
        initialState: const EditEntryRevealing(),
      );
      whenListen(
        history,
        const Stream<EntryHistoryState>.empty(),
        initialState: const EntryHistoryState(),
      );
      getIt
        ..registerFactory<EditEntryCubit>(() => edit)
        ..registerFactory<EntryAgentsCubit>(() => agents)
        ..registerFactory<EntryHistoryCubit>(() => history);
      addTearDown(getIt.reset);

      await tester.pumpWidget(
        BlocProvider<AuthBloc>.value(
          value: auth,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: EntryDetailPage(
              openAgentsTab: openAgentsTab,
              showSharing: showSharing,
              entry: EntryEntity(
                id: 'entry',
                vaultId: 'vault',
                label: 'Example',
                username: 'alice@example.com',
                type: type,
                createdAt: DateTime.utc(2026),
                updatedAt: DateTime.utc(2026),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      if (subtitle != null) expect(find.text(subtitle), findsOneWidget);
      expect(find.byType(Tab), findsNWidgets(tabs.length));
      for (final tab in tabs) {
        expect(find.text(tab), findsOneWidget, reason: tab);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
