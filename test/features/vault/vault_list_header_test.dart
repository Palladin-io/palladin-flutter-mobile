import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/shell/presentation/pages/app_shell.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/vault_list_cubit.dart';
import 'package:mobile_palladin/features/vault/presentation/pages/vault_list_page.dart';
import 'package:mobile_palladin/features/vault/presentation/widgets/vault_library_switch.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/vector_helpers.dart';

class _AuthBloc extends Mock implements AuthBloc {}

class _VaultListCubit extends Mock implements VaultListCubit {}

void main() {
  tearDown(getIt.reset);

  testWidgets('the Vault list offers no overflow menu', (tester) async {
    final auth = _AuthBloc();
    when(() => auth.state).thenReturn(
      AuthAuthenticated(
        userId: 'u1',
        isOnboarded: true,
        isVaultLocked: false,
        privateKey: testMemberPrivateKeyFrom(Uint8List(32)),
      ),
    );
    when(() => auth.stream).thenAnswer((_) => const Stream.empty());
    final vaults = _VaultListCubit();
    when(() => vaults.state).thenReturn(
      VaultListLoaded([
        VaultEntity(
          id: 'v1',
          name: 'Personal',
          grantMode: GrantMode.granular,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
          entryCount: 0,
          activeGrantCount: 0,
          memberCount: 1,
        ),
      ]),
    );
    when(() => vaults.stream).thenAnswer((_) => const Stream.empty());
    when(() => vaults.loadIfNeeded(any())).thenAnswer((_) async {});
    when(vaults.lock).thenReturn(null);
    getIt.registerSingleton<VaultListCubit>(vaults);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppShellScope(
          openSettingsDrawer: () {},
          setBottomNavHidden: (_) {},
          setFab: (_, _) {},
          clearFab: (_) {},
          child: BlocProvider<AuthBloc>.value(
            value: auth,
            child: const VaultListPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Personal'), findsOneWidget);
    expect(find.byType(VaultLibrarySwitch), findsOneWidget);
    expect(find.byIcon(Icons.more_vert), findsNothing);
  });
}
