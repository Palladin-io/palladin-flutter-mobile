import 'dart:typed_data';

import '../../../../support/vector_helpers.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/entry_v2_contracts.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_v2_contracts.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/key_entry_creation_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_plaintext_codec.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';
import 'package:mobile_palladin/features/vault/domain/exceptions/entry_exceptions.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _VaultCrypto extends Mock implements VaultCryptoService {}

class _EntryCrypto extends Mock implements EntryV2CryptoService {}

void main() {
  const vaultId = '22222233-4455-4677-8899-aabbccddeeff';
  const entryId = '33333344-5566-4788-99aa-bbccddeeff00';
  String? lockAt;
  late VaultSessionStore sessions;
  late core.SecretKeyHandle memberKey;
  late _Entries entries;
  late _Vaults vaults;
  late _VaultCrypto vaultCrypto;
  late _EntryCrypto entryCrypto;
  late AutoFillMutationNotifier autoFillMutationNotifier;
  late List<AutoFillMutationAction> autoFillActions;
  late core.SecretKeyHandle vaultKey;
  late core.SecretKeyHandle discoveryKey;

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
    lockAt = null;
    memberKey = testSessionMemberKey(
      fill: 0,
      organizationId: '00112233-4455-4677-8899-aabbccddeeff',
    );
    sessions = VaultSessionStore()..setMemberPrivateKey(memberKey);
    entries = _Entries();
    vaults = _Vaults();
    vaultCrypto = _VaultCrypto();
    entryCrypto = _EntryCrypto();
    autoFillMutationNotifier = AutoFillMutationNotifier();
    autoFillActions = [];
    final subscription = autoFillMutationNotifier.changes.listen(
      autoFillActions.add,
    );
    addTearDown(subscription.cancel);
    vaultKey = testVaultKey(4);
    discoveryKey = testVaultDiscoveryKey(5);
    when(
      () => vaults.getEncryptedVault(vaultId),
    ).thenAnswer((_) async => {'opaque': true});
    when(() => entries.issueCreationChallenge(vaultId)).thenAnswer((_) async {
      if (lockAt == 'challenge') sessions.clear();
      return entryId;
    });
    when(
      () => vaultCrypto.openVaultProjection(
        json: any(named: 'json'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
      ),
    ).thenAnswer((_) async {
      if (lockAt == 'open') sessions.clear();
      return OpenedVaultProjection(
        organizationId: '00112233-4455-4677-8899-aabbccddeeff',
        vaultId: vaultId,
        vaultKey: vaultKey,
        vaultDiscoveryKey: discoveryKey,
        metadata: const MemberVaultMetadata(
          name: 'Vault',
          description: null,
          icon: null,
          color: null,
          grantMode: 'full',
        ),
        epoch: const VaultKeyEpochModel(
          vaultKeyVersion: 4,
          vdkVersion: 5,
          agentMessageKeyVersion: 1,
          manifestSigningKeyVersion: 1,
        ),
        memberKeyGeneration: 3,
        wrapper: const MemberVaultKeyWrapperMetadata(
          wrapperSuiteId: 'x',
          wrappedKeyVersion: 4,
          memberKeyGeneration: 3,
          recipientKeyVersion: 1,
          recipientFingerprint: 'fp',
        ),
      );
    });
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
    ).thenAnswer((_) async {
      if (lockAt == 'seal') sessions.clear();
      return const EntryEnvelopeBundleModel(
        entryKey: {'descriptor': 'entry'},
        memberIndex: {'descriptor': 'index'},
        memberSecret: {'descriptor': 'secret'},
        agentDiscovery: {'descriptor': 'discovery'},
      );
    });
    when(
      () => entries.createCanonicalEntry(
        vaultId,
        any(),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    ).thenAnswer((_) async {});
  });

  KeyEntryCreationService service() => KeyEntryCreationService(
    sessions: sessions,
    entries: entries,
    vaults: vaults,
    vaultCrypto: vaultCrypto,
    entryCrypto: entryCrypto,
    autoFillMutationNotifier: autoFillMutationNotifier,
  );

  test('lock during Vault fetch prevents challenge and create', () async {
    when(() => vaults.getEncryptedVault(vaultId)).thenAnswer((_) async {
      sessions.clear();
      return {'opaque': true};
    });
    await expectLater(
      service().create(
        vaultId: vaultId,
        label: 'Synthetic',
        description: '',
        icon: '',
        content: {'type': 'KEY', 'value': 'synthetic'},
        memberPrivateKey: memberKey,
      ),
      throwsA(isA<StateError>()),
    );
    verifyNever(() => entries.issueCreationChallenge(vaultId));
    verifyNever(
      () => entries.createCanonicalEntry(
        vaultId,
        any(),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    );
  });

  for (final stage in ['challenge', 'open', 'seal', 'invalidation']) {
    test('lock during $stage prevents encrypted create', () async {
      lockAt = stage;
      if (stage == 'invalidation') {
        autoFillMutationNotifier.attachHandler((action) async {
          if (action == AutoFillMutationAction.invalidate) sessions.clear();
        });
        addTearDown(autoFillMutationNotifier.detachHandler);
      }
      await expectLater(
        service().create(
          vaultId: vaultId,
          label: 'Synthetic',
          description: '',
          icon: '',
          content: {'type': 'KEY', 'value': 'synthetic'},
          memberPrivateKey: memberKey,
        ),
        throwsA(isA<StateError>()),
      );
      verifyNever(
        () => entries.createCanonicalEntry(
          vaultId,
          any(),
          isSessionCurrent: any(named: 'isSessionCurrent'),
        ),
      );
      if (stage == 'open' || stage == 'seal' || stage == 'invalidation') {
        expect(vaultKey.isDisposed, isTrue);
        expect(discoveryKey.isDisposed, isTrue);
      }
    });
  }

  test('source revoked during cache invalidation blocks create', () async {
    var verified = true;
    autoFillMutationNotifier.attachHandler((action) async {
      if (action == AutoFillMutationAction.invalidate) verified = false;
    });
    addTearDown(autoFillMutationNotifier.detachHandler);
    await expectLater(
      service().createCredential(
        vaultId: vaultId,
        label: 'Synthetic',
        description: '',
        icon: '',
        content: {
          'type': 'CREDENTIAL',
          'username': 'synthetic',
          'password': 'synthetic',
        },
        memberPrivateKey: memberKey,
        exposeUsername: false,
        exposeDomain: false,
        validateOperation: () async => verified,
      ),
      throwsA(isA<StateError>()),
    );
    verifyNever(
      () => entries.createCanonicalEntry(
        vaultId,
        any(),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    );
  });

  test('stale caller key cannot adopt a newly unlocked session', () async {
    await expectLater(
      service().create(
        vaultId: vaultId,
        label: 'Synthetic',
        description: '',
        icon: '',
        content: {'type': 'KEY', 'value': 'synthetic'},
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32)..fillRange(0, 32, 7),
          organizationId: '00112233-4455-4677-8899-aabbccddeeff',
        ),
      ),
      throwsA(isA<StateError>()),
    );
    verifyNever(() => vaults.getEncryptedVault(vaultId));
  });

  test('uses canonical projection opener and Entry v2 sealer', () async {
    final privateKey = testSessionMemberKey(
      fill: 9,
      organizationId: '00112233-4455-4677-8899-aabbccddeeff',
    );
    sessions.setMemberPrivateKey(privateKey);
    await service().create(
      vaultId: vaultId,
      label: 'Production API',
      description: '',
      icon: 'key',
      content: {'type': 'KEY', 'value': 'super-secret'},
      memberPrivateKey: privateKey,
    );
    final request =
        verify(
              () => entries.createCanonicalEntry(
                vaultId,
                captureAny(),
                isSessionCurrent: any(named: 'isSessionCurrent'),
              ),
            ).captured.single
            as Map<String, Object?>;
    expect(request['entryId'], entryId);
    expect(request.containsKey('entryType'), isFalse);
    expect(request.toString(), isNot(contains('super-secret')));
    verify(
      () => entryCrypto.seal(
        entryId: entryId,
        organizationId: any(named: 'organizationId'),
        vaultId: vaultId,
        revision: 1,
        vaultKeyVersion: 4,
        vdkVersion: 5,
        memberKeyGeneration: 3,
        operation: 1,
        secret: any(named: 'secret'),
        vaultKey: any(named: 'vaultKey'),
        vaultDiscoveryKey: any(named: 'vaultDiscoveryKey'),
      ),
    ).called(1);
    expect(privateKey.isDisposed, isFalse);
    expect(vaultKey.isDisposed, isTrue);
    expect(discoveryKey.isDisposed, isTrue);
    expect(autoFillActions, [
      AutoFillMutationAction.invalidate,
      AutoFillMutationAction.rebuild,
    ]);
  });

  test(
    'lost response retries the byte-identical canonical transition',
    () async {
      final requests = <Object?>[];
      var attempt = 0;
      when(
        () => entries.createCanonicalEntry(
          vaultId,
          any(),
          isSessionCurrent: any(named: 'isSessionCurrent'),
        ),
      ).thenAnswer((call) async {
        requests.add(call.positionalArguments[1]);
        if (attempt++ == 0) {
          throw DioException(
            requestOptions: RequestOptions(path: '/entries'),
            type: DioExceptionType.connectionError,
          );
        }
      });
      await service().create(
        vaultId: vaultId,
        label: 'Key',
        description: '',
        icon: '',
        content: {'type': 'KEY', 'value': 'secret'},
        memberPrivateKey: memberKey,
      );
      expect(requests, hasLength(2));
      expect(identical(requests[0], requests[1]), isTrue);
      verify(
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
      ).called(1);
      expect(autoFillActions, [
        AutoFillMutationAction.invalidate,
        AutoFillMutationAction.rebuild,
      ]);
    },
  );

  test('failed cache invalidation prevents the remote create', () async {
    autoFillMutationNotifier.attachHandler((action) async {
      if (action == AutoFillMutationAction.invalidate) {
        throw StateError('native clear failed');
      }
    });
    addTearDown(autoFillMutationNotifier.detachHandler);

    await expectLater(
      service().create(
        vaultId: vaultId,
        label: 'Key',
        description: '',
        icon: '',
        content: {'type': 'KEY', 'value': 'secret'},
        memberPrivateKey: memberKey,
      ),
      throwsA(
        isA<EntryException>().having(
          (error) => error.kind,
          'kind',
          EntryErrorKind.networkError,
        ),
      ),
    );

    verifyNever(
      () => entries.createCanonicalEntry(
        vaultId,
        any(),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    );
    expect(autoFillActions, [AutoFillMutationAction.invalidate]);
  });

  test('ambiguous create failure leaves AutoFill invalidated', () async {
    when(
      () => entries.createCanonicalEntry(
        vaultId,
        any(),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    ).thenThrow(
      DioException(
        requestOptions: RequestOptions(path: '/entries'),
        type: DioExceptionType.connectionError,
      ),
    );

    await expectLater(
      service().create(
        vaultId: vaultId,
        label: 'Key',
        description: '',
        icon: '',
        content: {'type': 'KEY', 'value': 'secret'},
        memberPrivateKey: memberKey,
      ),
      throwsA(isA<DioException>()),
    );

    verify(
      () => entries.createCanonicalEntry(
        vaultId,
        any(),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    ).called(2);
    expect(autoFillActions, [AutoFillMutationAction.invalidate]);
  });

  test('malformed credential fails before challenge or crypto', () async {
    await expectLater(
      service().createCredential(
        vaultId: vaultId,
        label: 'Bad',
        description: '',
        icon: '',
        content: {'type': 'CREDENTIAL', 'username': 'u'},
        memberPrivateKey: memberKey,
        exposeUsername: true,
        exposeDomain: true,
      ),
      throwsFormatException,
    );
    expect(autoFillActions, isEmpty);
    verifyNever(() => entries.issueCreationChallenge(vaultId));
    verifyNever(
      () => vaultCrypto.openVaultProjection(
        json: any(named: 'json'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
      ),
    );
  });

  test(
    'retired dedicated card fields fail before challenge or crypto',
    () async {
      for (final retired in const {
        'securityCode': '123',
        'pin': '4321',
      }.entries) {
        await expectLater(
          service().createCreditCard(
            vaultId: vaultId,
            label: 'Legacy card',
            description: '',
            icon: '',
            content: {
              'type': 'CREDIT_CARD',
              'cardholderName': 'Ada Lovelace',
              'cardNumber': '4242424242424242',
              'expiryMonth': '12',
              'expiryYear': '2030',
              retired.key: retired.value,
            },
            memberPrivateKey: memberKey,
          ),
          throwsFormatException,
        );
      }
      verifyNever(() => entries.issueCreationChallenge(vaultId));
      verifyNever(
        () => vaultCrypto.openVaultProjection(
          json: any(named: 'json'),
          memberPrivateKey: any(named: 'memberPrivateKey'),
          memberKeyVersion: any(named: 'memberKeyVersion'),
          organizationId: any(named: 'organizationId'),
          vaultId: any(named: 'vaultId'),
        ),
      );
    },
  );

  test(
    'persists create-form Discovery choices in the first revision',
    () async {
      await service().createCredential(
        vaultId: vaultId,
        label: 'Mailbox',
        description: 'Operations account',
        icon: '',
        content: {
          'type': 'CREDENTIAL',
          'username': '',
          'password': '',
          'fields': [
            {
              'id': 'ABCDEF12-3456-4789-ABCD-123456789ABC',
              'label': 'Google',
              'type': 'palladin.signin.v2',
              'value': {
                'provider': 'google',
                'account': 'synthetic@example.test',
                'entry': null,
              },
            },
            {
              'id': '44444455-6677-4889-9aab-ccddeeff0011',
              'label': 'Future',
              'type': 'future.v9',
              'value': {'opaque': true},
            },
          ],
          'url': 'https://mail.example.com/login',
        },
        memberPrivateKey: memberKey,
        exposeUsername: true,
        exposeDomain: false,
        discoverDescription: true,
        signInDiscovery: {'ABCDEF12-3456-4789-ABCD-123456789ABC': true},
      );

      final secret =
          verify(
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
              ).captured.single
              as MemberSecret;

      expect(
        secret.content.customFields.first.fieldId,
        'custom:ABCDEF12-3456-4789-ABCD-123456789ABC',
      );
      expect(secret.content.customFields.last.value, {'opaque': true});
      expect(
        secret.agentFieldAccess['custom:ABCDEF12-3456-4789-ABCD-123456789ABC'],
        AgentFieldAccess.discovery,
      );
      expect(
        secret.agentFieldAccess['custom:44444455-6677-4889-9aab-ccddeeff0011'],
        AgentFieldAccess.never,
      );
      final discovery = VaultPlaintextCodec.agentDiscovery(secret).toString();
      expect(discovery, contains('signInMethods'));
      expect(discovery, isNot(contains('synthetic@example.test')));
      expect(secret.agentFieldAccess['agentLabel'], AgentFieldAccess.discovery);
      expect(
        secret.agentFieldAccess['description'],
        AgentFieldAccess.discovery,
      );
      expect(
        secret.agentFieldAccess['credential.username'],
        AgentFieldAccess.discovery,
      );
      expect(
        secret.agentFieldAccess['credential.urlDomain'],
        AgentFieldAccess.never,
      );
    },
  );

  test('keeps credit-card custom text fields runtime-only', () async {
    const customId = '44444455-6677-4889-9aab-ccddeeff0011';
    await service().createCreditCard(
      vaultId: vaultId,
      label: 'Travel card',
      description: '',
      icon: '',
      content: {
        'type': 'CREDIT_CARD',
        'cardholderName': 'Patryk',
        'cardNumber': '4111111111111111',
        'cvv': '012',
        'expiryMonth': '12',
        'expiryYear': '2030',
        'fields': [
          {
            'id': customId,
            'label': 'Account number',
            'type': 'text',
            'value': 'private-account-number',
            'agentVisible': true,
          },
        ],
      },
      memberPrivateKey: memberKey,
    );

    final secret =
        verify(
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
            ).captured.single
            as MemberSecret;

    expect(secret.content.toJson()['cvv'], '012');
    expect(secret.agentFieldAccess['creditCard.cvv'], AgentFieldAccess.never);
    expect(
      MemberIndex.fromJson(VaultPlaintextCodec.memberIndex(secret)).toString(),
      isNot(contains('012')),
    );
    expect(
      secret.agentFieldAccess['custom:$customId'],
      AgentFieldAccess.onGrantRuntime,
    );
    expect(
      VaultPlaintextCodec.agentDiscovery(secret).toString(),
      isNot(contains('private-account-number')),
    );
  });

  test('creates a bank account no Agent can see', () async {
    await service().createBankAccount(
      vaultId: vaultId,
      label: 'Household',
      description: 'Shared account',
      icon: '',
      content: {
        'type': 'BANK_ACCOUNT',
        'iban': 'PL61109010140000071219812874',
        'bic': 'WBKPPLPP',
        'fields': [
          {
            'id': '44444455-6677-4889-9aab-ccddeeff0011',
            'label': 'Branch',
            'type': 'text',
            'value': '7',
            'agentVisible': true,
          },
        ],
      },
      memberPrivateKey: memberKey,
    );

    final secret =
        verify(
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
            ).captured.single
            as MemberSecret;

    // The core refuses an invalid document, so this also checks the contract.
    final index = VaultPlaintextCodec.memberIndex(secret);
    expect(index['username'], 'PL61 •••• 2874');
    expect(secret.discoverable, isFalse);
    expect(secret.agentLabel, isNull);
    expect(secret.agentFieldAccess.values.toSet(), {AgentFieldAccess.never});
    expect(secret.content.toJson()['accountHolder'], isNull);
    expect(VaultPlaintextCodec.agentDiscovery(secret), isNull);
  });

  test('Agent visibility of custom fields is Discovery access only', () async {
    const visibleId = '44444455-6677-4889-9aab-ccddeeff0021';
    const hiddenId = '44444455-6677-4889-9aab-ccddeeff0022';
    const concealedId = '44444455-6677-4889-9aab-ccddeeff0023';
    await service().createCredential(
      vaultId: vaultId,
      label: 'Synthetic',
      description: '',
      icon: '',
      content: {
        'type': 'CREDENTIAL',
        'username': 'synthetic',
        'password': 'synthetic',
        'fields': [
          {
            'id': visibleId,
            'label': 'Tenant',
            'type': 'text',
            'value': 'visible-tenant',
            'agentVisible': true,
          },
          {
            'id': hiddenId,
            'label': 'Region',
            'type': 'text',
            'value': 'hidden-region',
          },
          {
            'id': concealedId,
            'label': 'PIN',
            'type': 'concealed',
            'value': 'synthetic-pin',
            'agentVisible': true,
          },
        ],
      },
      exposeUsername: false,
      exposeDomain: false,
      memberPrivateKey: memberKey,
    );

    final secret =
        verify(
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
            ).captured.single
            as MemberSecret;

    expect(
      secret.agentFieldAccess['custom:$visibleId'],
      AgentFieldAccess.discovery,
    );
    expect(
      secret.agentFieldAccess['custom:$hiddenId'],
      AgentFieldAccess.onGrantValue,
    );
    expect(
      secret.agentFieldAccess['custom:$concealedId'],
      AgentFieldAccess.onGrantValue,
    );
    expect(
      MemberIndex.fromJson(
        VaultPlaintextCodec.memberIndex(secret),
      ).customIndex.map((field) => field.id),
      ['custom:$visibleId', 'custom:$hiddenId'],
    );
    expect(
      VaultPlaintextCodec.agentDiscovery(secret).toString(),
      allOf(contains('visible-tenant'), isNot(contains('synthetic-pin'))),
    );
  });

  group('TOTP field value', () {
    final seed = 'A' * 32;

    Future<void> createWith(Object value) => service().createCredential(
      vaultId: vaultId,
      label: 'Synthetic',
      description: '',
      icon: '',
      content: {
        'type': 'CREDENTIAL',
        'username': 'synthetic',
        'password': 'synthetic',
        'fields': [
          {
            'id': '44444455-6677-4899-aabb-ccddeeff0011',
            'label': '2FA',
            'type': 'totp',
            'value': value,
          },
        ],
      },
      memberPrivateKey: memberKey,
      exposeUsername: false,
      exposeDomain: false,
    );

    void expectCreated(int times) => verify(
      () => entries.createCanonicalEntry(
        vaultId,
        any(),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    ).called(times);

    test('accepts a configuration map within the Grant contract', () async {
      await createWith({
        'secret': seed,
        'algorithm': 'SHA1',
        'digits': 6,
        'period': 30,
        'issuer': 'Synthetic',
      });
      expectCreated(1);
    });

    test('rejects a map that Grant payload v2 cannot issue', () async {
      await expectLater(
        createWith({
          'secret': seed,
          'algorithm': 'SHA1',
          'digits': 7,
          'period': 30,
        }),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            'Malformed TOTP',
          ),
        ),
      );
      verifyNever(
        () => entries.createCanonicalEntry(
          vaultId,
          any(),
          isSessionCurrent: any(named: 'isSessionCurrent'),
        ),
      );
    });

    test('accepts an 80-bit seed and rejects a 72-bit seed', () async {
      Map<String, Object> config(String secret) => {
        'secret': secret,
        'algorithm': 'SHA1',
        'digits': 6,
        'period': 30,
      };
      await createWith(config(seed.substring(0, 16)));
      expectCreated(1);
      // 15 symbols with zero unused bits: canonical Base32, only too short.
      await expectLater(
        createWith(config('${seed.substring(0, 14)}A')),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            'Malformed TOTP',
          ),
        ),
      );
      verifyNever(
        () => entries.createCanonicalEntry(
          vaultId,
          any(),
          isSessionCurrent: any(named: 'isSessionCurrent'),
        ),
      );
    });

    test('still accepts an otpauth URI', () async {
      await createWith('otpauth://totp/Synthetic?secret=$seed&digits=6');
      expectCreated(1);
    });
  });
}
