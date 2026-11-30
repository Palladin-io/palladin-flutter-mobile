import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/shell/presentation/pages/app_shell.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_tests_vault_seeder.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/key_entry_creation_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_entry_list_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_creation_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/vault_list_cubit.dart';
import 'package:mobile_palladin/features/vault/presentation/pages/vault_list_page.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

class _AuthBloc extends Mock implements AuthBloc {}

class _VaultListCubit extends Mock implements VaultListCubit {}

class _Creator extends Mock implements VaultCreator {}

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _VaultCrypto extends Mock implements VaultCryptoService {}

class _EntryCrypto extends Mock implements EntryV2CryptoService {}

class _Index extends Mock implements OnlineMemberEntryListLoader {}

void main() {
  late _AuthBloc authBloc;
  late _VaultListCubit vaultListCubit;
  late _Creator creator;
  late _Index index;
  late StreamController<VaultListState> vaultStates;

  VaultEntity vault(String id, String name) => VaultEntity(
    id: id,
    name: name,
    grantMode: GrantMode.granular,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    entryCount: 0,
    activeGrantCount: 0,
    memberCount: 1,
  );

  setUpAll(() => registerFallbackValue(Uint8List(0)));

  setUp(() async {
    await getIt.reset();
    authBloc = _AuthBloc();
    vaultListCubit = _VaultListCubit();
    creator = _Creator();
    index = _Index();
    when(() => authBloc.state).thenReturn(
      AuthAuthenticated(
        userId: 'u1',
        isOnboarded: true,
        isVaultLocked: false,
        privateKey: Uint8List(32),
      ),
    );
    when(() => authBloc.stream).thenAnswer((_) => const Stream.empty());
    vaultStates = StreamController<VaultListState>.broadcast();
    addTearDown(vaultStates.close);
    when(() => vaultListCubit.stream).thenAnswer((_) => vaultStates.stream);
    when(
      () => vaultListCubit.loadVaults(any<Uint8List?>()),
    ).thenAnswer((_) async {});
    when(
      () => vaultListCubit.loadIfNeeded(any<Uint8List?>()),
    ).thenAnswer((_) async {});
    when(() => vaultListCubit.lock()).thenReturn(null);
    getIt.registerSingleton<VaultListCubit>(vaultListCubit);
    getIt.registerSingleton<AgentTestsVaultSeeder>(
      AgentTestsVaultSeeder(
        vaults: creator,
        entries: KeyEntryCreationService(
          sessions: VaultSessionStore(),
          entries: _Entries(),
          vaults: _Vaults(),
          vaultCrypto: _VaultCrypto(),
          entryCrypto: _EntryCrypto(),
          autoFillMutationNotifier: AutoFillMutationNotifier(),
        ),
        index: index,
      ),
    );
  });

  tearDown(() => getIt.reset());

  Future<void> pumpList(
    WidgetTester tester,
    List<VaultEntity> vaults, {
    bool disableAnimations = false,
  }) async {
    when(() => vaultListCubit.state).thenReturn(VaultListLoaded(vaults));
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => AppShellScope(
            openSettingsDrawer: () {},
            setBottomNavHidden: (_) {},
            setFab: (_, _) {},
            clearFab: (_) {},
            child: BlocProvider<AuthBloc>.value(
              value: authBloc,
              child: const VaultListPage(),
            ),
          ),
        ),
        GoRoute(
          path: '/vaults/:id',
          builder: (_, state) => Text('opened ${state.pathParameters['id']}'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: disableAnimations),
          child: child!,
        ),
      ),
    );
    await tester.pump();
  }

  double menuOpacity(WidgetTester tester) {
    final opacity = find.ancestor(
      of: find.byKey(const ValueKey('vault-library-menu')),
      matching: find.byType(Opacity),
    );
    return opacity.evaluate().isEmpty
        ? 1
        : tester.widget<Opacity>(opacity.first).opacity;
  }

  Future<void> runAction(WidgetTester tester) async {
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('vault-library-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.agentTestsCreateVault));
    await tester.pumpAndSettle();
  }

  MemberIndexEntry indexed(EntryType type, String label) => MemberIndexEntry(
    entryId: '$label-id',
    entryType: type.index,
    memberLabel: label,
    searchFields: const [],
    revision: '1',
    state: MemberEntryState.active,
  );

  testWidgets('complete Vault creates nothing and opens it', (tester) async {
    when(
      () => index.loadOnline(
        vaultId: 'v2',
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    ).thenAnswer(
      (_) async => [
        indexed(EntryType.credential, 'Test login'),
        indexed(EntryType.key, 'Test API key'),
      ],
    );
    await pumpList(tester, [
      vault('v1', 'Personal'),
      vault('v2', 'Agent Tests'),
    ]);

    await runAction(tester);

    verifyNever(
      () => creator.create(
        name: any(named: 'name'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    );
    verify(() => vaultListCubit.loadVaults(any<Uint8List?>())).called(1);
    expect(find.text('opened v2'), findsOneWidget);
  });

  testWidgets('failure refreshes the list and keeps the action', (
    tester,
  ) async {
    final created = vault('v2', 'Agent Tests');
    when(
      () => creator.create(
        name: any(named: 'name'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    ).thenAnswer((_) async => created);
    await pumpList(tester, [vault('v1', 'Personal')]);
    when(() => vaultListCubit.loadVaults(any<Uint8List?>())).thenAnswer((
      _,
    ) async {
      final refreshed = VaultListLoaded([vault('v1', 'Personal'), created]);
      when(() => vaultListCubit.state).thenReturn(refreshed);
      vaultStates.add(refreshed);
    });
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));

    // The Entry step fails because no unlocked Member session is installed.
    await runAction(tester);

    verify(
      () => creator.create(
        name: 'Agent Tests',
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    ).called(1);
    expect(find.text(l10n.vaultErrorUnknown), findsOneWidget);
    verify(() => vaultListCubit.loadVaults(any<Uint8List?>())).called(1);
    final menu = tester.widget<IconButton>(
      find.byKey(const ValueKey('vault-library-menu')),
    );
    expect(menu.onPressed, isNotNull);
  });

  testWidgets('the Vaults menu action slides and fades in', (tester) async {
    await pumpList(tester, [vault('v1', 'Personal')]);

    expect(menuOpacity(tester), lessThan(1));
    await tester.pumpAndSettle();
    expect(menuOpacity(tester), 1);
  });

  testWidgets('reduced motion shows the menu action immediately', (
    tester,
  ) async {
    await pumpList(tester, [vault('v1', 'Personal')], disableAnimations: true);

    expect(menuOpacity(tester), 1);
  });
}
