import 'dart:async';
import 'dart:typed_data';

import '../../../../support/vector_helpers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/entry_v2_contracts.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_v2_contracts.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_test_derivations.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_tests_vault_seeder.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/key_entry_creation_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_entry_list_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_creation_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';

class _Creator extends Mock implements VaultCreator {}

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _VaultCrypto extends Mock implements VaultCryptoService {}

class _EntryCrypto extends Mock implements EntryV2CryptoService {}

class _Index extends Mock implements OnlineMemberEntryListLoader {}

final _memberKey = testSessionMemberKey(
  fill: 0,
  organizationId: '00112233-4455-4677-8899-aabbccddeeff',
);

void main() {
  const vaultId = '22222233-4455-4677-8899-aabbccddeeff';
  late _Creator creator;
  late _Entries entries;
  late _EntryCrypto entryCrypto;
  late _Index index;
  late AgentTestsVaultSeeder seeder;

  VaultEntity vault(String name) => VaultEntity(
    id: vaultId,
    name: name,
    grantMode: GrantMode.granular,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    entryCount: 0,
    activeGrantCount: 0,
    memberCount: 1,
  );

  setUpAll(() {
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(
      MemberSecret(
        entryType: VaultEntryType.key,
        memberLabel: 'fallback',
        agentLabel: 'fallback',
        description: null,
        icon: null,
        color: null,
        discoverable: true,
        content: const KeySecretContent(
          value: '',
          notes: null,
          customFields: [],
        ),
        agentFieldAccess: const {
          'memberLabel': AgentFieldAccess.never,
          'agentLabel': AgentFieldAccess.discovery,
          'description': AgentFieldAccess.never,
          'icon': AgentFieldAccess.never,
          'color': AgentFieldAccess.never,
          'entryType': AgentFieldAccess.discovery,
          'key.value': AgentFieldAccess.onGrantValue,
          'notes': AgentFieldAccess.onGrantValue,
        },
      ),
    );
  });

  setUp(() {
    creator = _Creator();
    entries = _Entries();
    entryCrypto = _EntryCrypto();
    index = _Index();
    final vaults = _Vaults();
    final vaultCrypto = _VaultCrypto();
    var entryNumber = 0;
    when(
      () => creator.create(
        name: any(named: 'name'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    ).thenAnswer(
      (invocation) async => vault(invocation.namedArguments[#name] as String),
    );
    when(
      () => vaults.getEncryptedVault(vaultId),
    ).thenAnswer((_) async => {'opaque': true});
    when(() => entries.issueCreationChallenge(vaultId)).thenAnswer(
      (_) async => '33333344-5566-4788-99aa-bbccddeeff0${entryNumber++}',
    );
    when(
      () => vaultCrypto.openVaultProjection(
        json: any(named: 'json'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
      ),
    ).thenAnswer(
      (_) async => OpenedVaultProjection(
        organizationId: '00112233-4455-4677-8899-aabbccddeeff',
        vaultId: vaultId,
        vaultKey: testVaultKey(4),
        vaultDiscoveryKey: testVaultDiscoveryKey(5),
        metadata: const MemberVaultMetadata(
          name: 'Agent Tests',
          description: null,
          icon: null,
          color: null,
          grantMode: 'granular',
        ),
        epoch: const VaultKeyEpochModel(
          vaultKeyVersion: 1,
          vdkVersion: 1,
          agentMessageKeyVersion: 1,
          manifestSigningKeyVersion: 1,
        ),
        memberKeyGeneration: 1,
        wrapper: const MemberVaultKeyWrapperMetadata(
          wrapperSuiteId: 'x',
          wrappedKeyVersion: 1,
          memberKeyGeneration: 1,
          recipientKeyVersion: 1,
          recipientFingerprint: 'fp',
        ),
      ),
    );
    when(
      () => entryCrypto.seal(
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
        entryId: any(named: 'entryId'),
        revision: any(named: 'revision'),
        vaultKeyVersion: any(named: 'vaultKeyVersion'),
        vdkVersion: any(named: 'vdkVersion'),
        memberKeyGeneration: any(named: 'memberKeyGeneration'),
        operation: any(named: 'operation'),
        secret: any(named: 'secret'),
        vaultKey: any(named: 'vaultKey'),
        vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
      ),
    ).thenAnswer(
      (_) async => const EntryEnvelopeBundleModel(
        entryKey: {'descriptor': 'entry'},
        memberIndex: {'descriptor': 'index'},
        memberSecret: {'descriptor': 'secret'},
        agentDiscovery: {'descriptor': 'discovery'},
      ),
    );
    when(
      () => entries.createCanonicalEntry(
        vaultId,
        any(),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    ).thenAnswer((_) async {});
    seeder = AgentTestsVaultSeeder(
      vaults: creator,
      entries: KeyEntryCreationService(
        sessions: VaultSessionStore()..setMemberPrivateKey(_memberKey),
        entries: entries,
        vaults: vaults,
        vaultCrypto: vaultCrypto,
        entryCrypto: entryCrypto,
        autoFillMutationNotifier: AutoFillMutationNotifier(),
      ),
      index: index,
    );
  });

  List<MemberSecret> sealedSecrets() => verify(
    () => entryCrypto.seal(
      organizationId: any(named: 'organizationId'),
      vaultId: any(named: 'vaultId'),
      entryId: any(named: 'entryId'),
      revision: any(named: 'revision'),
      vaultKeyVersion: any(named: 'vaultKeyVersion'),
      vdkVersion: any(named: 'vdkVersion'),
      memberKeyGeneration: any(named: 'memberKeyGeneration'),
      operation: any(named: 'operation'),
      secret: captureAny(named: 'secret'),
      vaultKey: any(named: 'vaultKey'),
      vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
    ),
  ).captured.cast<MemberSecret>();

  test('without a Vault creates it and both Entries client-side', () async {
    expect(await seeder.ensure(memberPrivateKey: _memberKey), vaultId);

    verifyNever(
      () => index.loadOnline(
        vaultId: any(named: 'vaultId'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    );
    verify(
      () => creator.create(
        name: 'Agent Tests',
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    ).called(1);
    final secrets = sealedSecrets();
    expect(secrets, hasLength(2));

    final login = secrets[0];
    expect(login.memberLabel, 'Test login');
    final credential = login.content as CredentialSecretContent;
    expect(credential.username, AgentTestDerivations.username);
    expect(credential.url, AgentTestDerivations.loginUrl);
    expect(credential.notes, AgentTestsVaultSeeder.credentialNotes);
    expect(AgentTestDerivations.isValidPassword(credential.password), isTrue);
    expect(credential.totp, isNull);
    final totp = credential.customFields.single;
    expect(totp.label, '2FA');
    expect(totp.kind, 'totp');
    expect(totp.value, {
      'secret': AgentTestDerivations.totpSecret(credential.password),
      'algorithm': 'SHA1',
      'digits': 6,
      'period': 30,
      'issuer': 'Palladin Tests',
      'account': AgentTestDerivations.username,
    });
    expect(
      login.agentFieldAccess[totp.fieldId],
      AgentFieldAccess.onGrantDerived,
    );

    final apiKey = secrets[1];
    expect(apiKey.memberLabel, 'Test API key');
    final key = apiKey.content as KeySecretContent;
    expect(key.value, matches(RegExp(r'^owl-exec-[a-hjkmnp-z2-9]{24}$')));
    expect(key.notes, AgentTestsVaultSeeder.keyNotes);
  });

  test('Vault creation failure creates no Entries', () async {
    when(
      () => creator.create(
        name: any(named: 'name'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    ).thenThrow(const FormatException('offline'));

    await expectLater(
      seeder.ensure(memberPrivateKey: _memberKey),
      throwsFormatException,
    );
    verifyNever(() => entries.issueCreationChallenge(any()));
  });

  test('automatic and manual creation share one run', () async {
    final pending = Completer<VaultEntity>();
    when(
      () => creator.create(
        name: any(named: 'name'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    ).thenAnswer((_) => pending.future);

    final automatic = seeder.ensure(memberPrivateKey: _memberKey);
    final manual = seeder.ensure(memberPrivateKey: _memberKey);
    pending.complete(vault('Agent Tests'));

    expect(await manual, await automatic);
    verify(
      () => creator.create(
        name: any(named: 'name'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    ).called(1);
    expect(sealedSecrets(), hasLength(2));

    await seeder.ensure(memberPrivateKey: _memberKey);
    verify(
      () => creator.create(
        name: any(named: 'name'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    ).called(1);
  });

  test('a default-Vault request is consumed exactly once', () async {
    final requests = <void>[];
    final subscription = seeder.requests.listen(requests.add);
    addTearDown(subscription.cancel);

    expect(seeder.takeRequest(), isFalse);
    seeder.requestAfterDefaultVault();
    expect(requests, hasLength(1));
    expect(seeder.takeRequest(), isTrue);
    expect(seeder.takeRequest(), isFalse);
  });

  test('finds only the English Vault name', () {
    expect(AgentTestsVaultSeeder.findVaultId([vault('Personal')]), isNull);
    expect(AgentTestsVaultSeeder.findVaultId([vault('Agent Tests')]), vaultId);
    expect(AgentTestsVaultSeeder.findVaultId([vault('Testy agentów')]), isNull);
  });

  group('existing Vault', () {
    MemberIndexEntry indexed(
      EntryType type,
      String label, {
      MemberEntryState state = MemberEntryState.active,
    }) => MemberIndexEntry(
      entryId: '$label-id',
      entryType: type.index,
      memberLabel: label,
      searchFields: const [],
      revision: '1',
      state: state,
    );

    void arrangeIndex(List<MemberIndexEntry> rows) => when(
      () => index.loadOnline(
        vaultId: vaultId,
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    ).thenAnswer((_) async => rows);

    Future<String> ensureExisting() =>
        seeder.ensure(memberPrivateKey: _memberKey, existingVaultId: vaultId);

    test('creates only the missing Entry', () async {
      arrangeIndex([indexed(EntryType.credential, 'Test login')]);

      expect(await ensureExisting(), vaultId);

      verifyNever(
        () => creator.create(
          name: any(named: 'name'),
          memberPrivateKey: any(named: 'memberPrivateKey'),
        ),
      );
      expect(sealedSecrets().single.memberLabel, 'Test API key');
    });

    test('no online sync aborts the repair without creating', () async {
      when(
        () => index.loadOnline(
          vaultId: vaultId,
          memberPrivateKey: any(named: 'memberPrivateKey'),
        ),
      ).thenThrow(StateError('offline'));

      await expectLater(ensureExisting(), throwsStateError);

      verifyNever(() => entries.issueCreationChallenge(any()));
      verifyNever(
        () => creator.create(
          name: any(named: 'name'),
          memberPrivateKey: any(named: 'memberPrivateKey'),
        ),
      );
    });

    test('complete Vault creates nothing', () async {
      arrangeIndex([
        indexed(EntryType.credential, 'Test login'),
        indexed(EntryType.key, 'Test API key'),
      ]);

      expect(await ensureExisting(), vaultId);

      verifyNever(() => entries.issueCreationChallenge(any()));
    });

    test('a wrong type, other label or archived Entry is missing', () async {
      arrangeIndex([
        indexed(EntryType.key, 'Test login'),
        indexed(EntryType.key, 'Test API key ', state: MemberEntryState.active),
        indexed(
          EntryType.key,
          'Test API key',
          state: MemberEntryState.archived,
        ),
      ]);

      await ensureExisting();

      expect(sealedSecrets().map((secret) => secret.memberLabel), [
        'Test login',
        'Test API key',
      ]);
    });
  });
}
