import 'dart:typed_data';

import '../../../support/vector_helpers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_tests_vault_seeder.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/key_entry_creation_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_entry_list_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_creation_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:mobile_palladin/features/vault/presentation/agent_tests_auto_seed.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/vault_list_cubit.dart';

class _AuthBloc extends Mock implements AuthBloc {}

class _VaultListCubit extends Mock implements VaultListCubit {}

class _Creator extends Mock implements VaultCreator {}

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _VaultCrypto extends Mock implements VaultCryptoService {}

class _EntryCrypto extends Mock implements EntryV2CryptoService {}

class _Index extends Mock implements OnlineMemberEntryListLoader {}

void main() {
  setUpAll(() => registerFallbackValue(Uint8List(0)));

  test('a Vault created before an Entry failed is still listed', () async {
    final auth = _AuthBloc();
    final vaults = _VaultListCubit();
    final creator = _Creator();
    final privateKey = testMemberPrivateKeyFrom(
      Uint8List.fromList(List.filled(32, 7)),
    );
    when(() => auth.state).thenReturn(
      AuthAuthenticated(
        userId: 'u1',
        isOnboarded: true,
        isVaultLocked: false,
        privateKey: privateKey,
      ),
    );
    when(() => vaults.loadVaults(any())).thenAnswer((_) async {});
    when(
      () => creator.create(
        name: any(named: 'name'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    ).thenAnswer(
      (_) async => VaultEntity(
        id: 'v2',
        name: AgentTestsVaultSeeder.vaultName,
        grantMode: GrantMode.granular,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        entryCount: 0,
        activeGrantCount: 0,
        memberCount: 1,
      ),
    );
    // No unlocked Member session is installed, so the first Entry fails.
    final seeder = AgentTestsVaultSeeder(
      vaults: creator,
      entries: KeyEntryCreationService(
        sessions: VaultSessionStore(),
        entries: _Entries(),
        vaults: _Vaults(),
        vaultCrypto: _VaultCrypto(),
        entryCrypto: _EntryCrypto(),
        autoFillMutationNotifier: AutoFillMutationNotifier(),
      ),
      index: _Index(),
    )..requestAfterDefaultVault();

    await AgentTestsAutoSeed(seeder: seeder, auth: auth, vaults: vaults).run();

    verify(
      () => creator.create(
        name: AgentTestsVaultSeeder.vaultName,
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    ).called(1);
    verify(() => vaults.loadVaults(privateKey)).called(1);
    expect(seeder.takeRequest(), isFalse);
  });
}
