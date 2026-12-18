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
  for (final (openAgentsTab, showSharing) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    testWidgets('a passkey has no Agents or Sharing tab '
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
                type: EntryType.passkey,
                createdAt: DateTime.utc(2026),
                updatedAt: DateTime.utc(2026),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Passkey · alice@example.com'), findsOneWidget);
      expect(find.byType(Tab), findsNWidgets(3));
      for (final tab in ['Details', 'Logs', 'History']) {
        expect(find.text(tab), findsOneWidget, reason: tab);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
