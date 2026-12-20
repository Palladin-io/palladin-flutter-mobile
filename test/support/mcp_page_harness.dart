import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/core/permissions.dart';
import 'package:mobile_palladin/core/theme/app_theme.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/grants/domain/repositories/grants_repository.dart';
import 'package:mobile_palladin/features/grants/presentation/cubit/org_grants_cubit.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/mcp/domain/repositories/mcp_repository.dart';
import 'package:mobile_palladin/features/mcp/presentation/cubit/mcp_server_cubit.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/edit_entry_cubit.dart';
import 'package:mobile_palladin/features/vault/presentation/pages/entry_detail_page.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';
import 'package:mocktail/mocktail.dart';

import 'mcp_server_fixture.dart';
import 'vector_helpers.dart';

class MockMcpRepository extends Mock implements McpRepository {}

class MockGrantsRepository extends Mock implements GrantsRepository {}

class MockEditEntryCubit extends MockCubit<EditEntryState>
    implements EditEntryCubit {}

class MockAuthBloc extends MockBloc<AuthEvent, AuthState> implements AuthBloc {}

/// Opens an MCP server the way every list does, over a mocked repository.
class McpPageHarness {
  McpPageHarness({int permissions = Permissions.administratorRoleMask})
    : unlocked = AuthAuthenticated(
        userId: 'user',
        isOnboarded: true,
        isVaultLocked: false,
        privateKey: testMemberPrivateKey(),
        permissions: permissions,
      ) {
    registerFallbackValue(testMcpServer());
    registerFallbackValue(testMcpTool('tool'));
    whenListen(auth, authStates.stream, initialState: unlocked);
    whenListen(
      edit,
      const Stream<EditEntryState>.empty(),
      initialState: const EditEntryInitial(),
    );
    when(
      () => repository.repairGrants(any()),
    ).thenAnswer((_) async => const McpRepair());
    getIt
      ..registerFactory<EditEntryCubit>(() => edit)
      ..registerFactory<OrgGrantsCubit>(
        () => OrgGrantsCubit(repository: grants, mcp: repository),
      )
      ..registerSingleton<McpRepository>(repository)
      ..registerFactoryParam<McpServerCubit, EntryEntity, void>(
        (entry, _) => McpServerCubit(
          repository: repository,
          vaultId: entry.vaultId,
          entryId: entry.id,
          indexUpdates: updates.stream,
        ),
      );
    addTearDown(getIt.reset);
  }

  final AuthAuthenticated unlocked;
  final repository = MockMcpRepository();
  final grants = MockGrantsRepository();
  final edit = MockEditEntryCubit();
  final auth = MockAuthBloc();
  final authStates = StreamController<AuthState>.broadcast();
  final updates = StreamController<String>.broadcast();

  Future<void> open(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    EntryEntity? entry,
  }) async {
    tester.view
      ..physicalSize = const Size(390, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      BlocProvider<AuthBloc>.value(
        value: auth,
        child: MaterialApp(
          theme: AppTheme.dark(),
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  EntryDetailPage.push(context, entry: entry ?? testMcpEntry()),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }
}
