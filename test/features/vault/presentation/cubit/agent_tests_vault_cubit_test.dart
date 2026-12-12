import 'dart:typed_data';

import '../../../../support/vector_helpers.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_tests_vault_seeder.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/key_entry_creation_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_entry_list_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_creation_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/agent_tests_vault_cubit.dart';

class _Creator extends Mock implements VaultCreator {}

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _VaultCrypto extends Mock implements VaultCryptoService {}

class _EntryCrypto extends Mock implements EntryV2CryptoService {}

class _Index extends Mock implements OnlineMemberEntryListLoader {}

void main() {
  setUpAll(() => registerFallbackValue(Uint8List(0)));

  test(
    'failure is reported and the borrowed key stays with its owner',
    () async {
      final creator = _Creator();
      core.SecretKeyHandle? usedKey;
      when(
        () => creator.create(
          name: any(named: 'name'),
          memberPrivateKey: any(named: 'memberPrivateKey'),
        ),
      ).thenAnswer((invocation) async {
        usedKey =
            invocation.namedArguments[#memberPrivateKey]
                as core.SecretKeyHandle;
        throw const FormatException('offline');
      });
      final cubit = AgentTestsVaultCubit(
        seeder: AgentTestsVaultSeeder(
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
        ),
      );
      addTearDown(cubit.close);
      final privateKey = testMemberPrivateKey(7);

      await cubit.ensure(privateKey: privateKey);

      expect(cubit.state, isA<AgentTestsVaultFailed>());
      expect(usedKey, same(privateKey));
      expect(privateKey.isDisposed, isFalse);
    },
  );
}
