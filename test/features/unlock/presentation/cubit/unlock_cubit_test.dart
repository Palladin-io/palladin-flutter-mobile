import 'dart:async';
import 'dart:typed_data';

import 'package:bloc_test/bloc_test.dart';
import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:mobile_palladin/core/storage/biometric_key_store.dart';
import 'package:mobile_palladin/core/utils/app_auth_prompt.dart';
import 'package:mobile_palladin/features/unlock/data/datasources/account_remote_datasource.dart';
import 'package:mobile_palladin/features/onboarding/data/services/default_vault_provisioner.dart';
import 'package:mobile_palladin/features/unlock/data/models/account_response.dart';
import 'package:mobile_palladin/features/unlock/data/services/unlock_crypto_service.dart';
import 'package:mobile_palladin/features/unlock/data/services/identity_kdf_service.dart';
import 'package:mobile_palladin/features/unlock/domain/unlock_exceptions.dart';
import 'package:mobile_palladin/features/unlock/presentation/cubit/unlock_cubit.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../support/vector_helpers.dart';

class _MockAccountDatasource extends Mock implements AccountRemoteDatasource {}

class _MockCryptoService extends Mock implements UnlockCryptoService {}

class _MockKeyStore extends Mock implements BiometricKeyStore {}

class _MigratingKeyStore extends _MockKeyStore
    implements VerifiedBiometricKeyMigration {}

class _MockDefaultVaultProvisioner extends Mock
    implements DefaultVaultProvisioner {}

void main() {
  late _MockAccountDatasource datasource;
  late _MockCryptoService crypto;
  late _MockKeyStore keyStore;
  late _MockDefaultVaultProvisioner defaultVaultProvisioner;

  late core.SecretKeyHandle masterKey;
  late core.SecretKeyHandle privateKey;
  final accountResponse = const AccountResponse(
    userId: '00112233-4455-6677-8899-aabbccddeeff',
    salt: 'c2FsdC1pcy1zaXh0ZWVuISE=', // 16 bytes of arbitrary base64
    encryptedPrivateKey: 'ZW5jcnlwdGVk',
    kdf: IdentityKdfMetadata(
      securityVersion: 2,
      minimumSecurityVersion: 2,
      profileId: IdentityKdfProfileV2.id,
      kdfSalt: 'AAECAwQFBgcICQoLDA0ODw',
      credentialRevision: 1,
      privateKeyWrapRevision: 1,
    ),
  );
  const copy = BiometricPromptCopy(
    promptTitle: 'title',
    enrollTitle: 'enroll',
    accessTitle: 'access',
    cancelLabel: 'cancel',
  );

  setUpAll(() {
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(testMasterKey(0));
    registerFallbackValue(copy);
    registerFallbackValue(accountResponse.kdf!);
  });

  setUp(() {
    privateKey = testMemberPrivateKey(0xBB);
    masterKey = testMasterKey(0xAA);
    datasource = _MockAccountDatasource();
    when(
      () => datasource.getUnlockAccount(),
    ).thenAnswer((_) async => accountResponse);
    crypto = _MockCryptoService();
    keyStore = _MockKeyStore();
    when(() => keyStore.generation).thenReturn(0);
    defaultVaultProvisioner = _MockDefaultVaultProvisioner();
    // Legacy-key purge runs on every password unlock — default it to a no-op.
    when(() => keyStore.purgeLegacyRawKey()).thenAnswer((_) async {});
  });

  /// Default enrollment stubs: device supports biometric storage and nothing
  /// is enrolled yet. Password unlock must not request enrollment.
  void stubEnrollmentReady() {
    when(() => keyStore.isEnrolled()).thenAnswer((_) async => false);
    when(() => keyStore.canStore()).thenAnswer((_) async => true);
    when(
      () => keyStore.enroll(
        any(),
        any(),
        expectedGeneration: any(named: 'expectedGeneration'),
      ),
    ).thenAnswer((_) async {});
  }

  void stubPasswordUnlockSuccess() {
    when(
      () => datasource.getUnlockAccount(),
    ).thenAnswer((_) async => accountResponse);
    when(
      () => crypto.deriveAndDecrypt(
        masterPassword: any(named: 'masterPassword'),
        accountId: any(named: 'accountId'),
        kdf: any(named: 'kdf'),
        encryptedPrivateKeyBase64: any(named: 'encryptedPrivateKeyBase64'),
        accountSecret: any(named: 'accountSecret'),
      ),
    ).thenAnswer(
      (_) async => UnlockResult(masterKey: masterKey, privateKey: privateKey),
    );
  }

  UnlockCubit buildCubit() => UnlockCubit(
    datasource: datasource,
    cryptoService: crypto,
    keyStore: keyStore,
    defaultVaultProvisioner: defaultVaultProvisioner,
  );

  test(
    'biometric prompt overlaps fresh account latency without early unlock',
    () {
      fakeAsync((clock) {
        final events = <String>[];
        when(() => keyStore.unlockKey(any())).thenAnswer((_) async {
          events.add('prompt');
          await Future<void>.delayed(const Duration(seconds: 5));
          return Uint8List(32);
        });
        when(() => datasource.getUnlockAccount()).thenAnswer((_) async {
          events.add('account');
          await Future<void>.delayed(const Duration(seconds: 2));
          return accountResponse;
        });
        when(
          () => crypto.decryptWithMasterKey(
            masterKey: any(named: 'masterKey'),
            encryptedPrivateKeyBase64: any(named: 'encryptedPrivateKeyBase64'),
          ),
        ).thenAnswer((call) async {
          events.add('decrypt');
          return _sameMasterKey(call, testMemberPrivateKey());
        });
        final cubit = buildCubit();
        unawaited(cubit.unlockWithBiometrics(copy: copy));
        clock.elapse(const Duration(seconds: 2));
        expect(cubit.state, isA<UnlockLoading>());
        expect(events.where((event) => event == 'decrypt'), isEmpty);
        clock.elapse(const Duration(seconds: 3));
        expect(
          cubit.state,
          isA<UnlockSuccess>(),
          reason: '5s prompt and 2s account must overlap, not take 7s',
        );
        expect(events, ['prompt', 'account', 'decrypt']);
        unawaited(cubit.close());
        clock.flushMicrotasks();
      });
    },
  );

  test(
    'successful biometric still waits for account authority and rejects 401',
    () async {
      final account = Completer<AccountResponse>();
      final recovered = Uint8List.fromList(List.filled(32, 41));
      when(() => keyStore.unlockKey(any())).thenAnswer((_) async => recovered);
      when(
        () => datasource.getUnlockAccount(),
      ).thenAnswer((_) => account.future);
      final cubit = buildCubit();
      final unlock = cubit.unlockWithBiometrics(copy: copy);
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state, isA<UnlockLoading>());
      verify(() => keyStore.unlockKey(any())).called(1);
      verify(() => datasource.getUnlockAccount()).called(1);
      verifyNever(
        () => crypto.decryptWithMasterKey(
          masterKey: any(named: 'masterKey'),
          encryptedPrivateKeyBase64: any(named: 'encryptedPrivateKeyBase64'),
        ),
      );
      final request = RequestOptions(path: '/api/account');
      account.completeError(
        DioException(
          requestOptions: request,
          response: Response<dynamic>(requestOptions: request, statusCode: 401),
          type: DioExceptionType.badResponse,
        ),
      );
      await unlock;
      expect(
        cubit.state,
        isA<UnlockFailed>().having(
          (state) => state.error,
          'error',
          isA<SessionExpiredException>(),
        ),
      );
      expect(recovered, everyElement(0));
      await cubit.close();
    },
  );

  test(
    'auth-prompt hold covers only the OS prompt, not account work',
    () async {
      final prompt = Completer<Uint8List?>();
      final account = Completer<AccountResponse>();
      when(() => keyStore.unlockKey(any())).thenAnswer((_) => prompt.future);
      when(
        () => datasource.getUnlockAccount(),
      ).thenAnswer((_) => account.future);
      final cubit = buildCubit();
      final unlock = cubit.unlockWithBiometrics(copy: copy);
      await Future<void>.delayed(Duration.zero);
      expect(AppAuthPrompt.active.value, 1);

      prompt.complete(Uint8List(32));
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state, isA<UnlockLoading>());
      expect(AppAuthPrompt.active.value, 0);

      account.completeError(
        DioException(
          requestOptions: RequestOptions(path: '/api/account'),
          type: DioExceptionType.connectionTimeout,
        ),
      );
      await unlock.timeout(const Duration(seconds: 1));
      expect(AppAuthPrompt.active.value, 0);
    },
  );

  for (final accountFailsFirst in [true, false]) {
    test(
      'biometric cancellation does not await or leak pending account failure: $accountFailsFirst',
      () async {
        final prompt = Completer<Uint8List?>();
        final account = Completer<AccountResponse>();
        when(() => keyStore.unlockKey(any())).thenAnswer((_) => prompt.future);
        when(
          () => datasource.getUnlockAccount(),
        ).thenAnswer((_) => account.future);
        final cubit = buildCubit();
        final unlock = cubit.unlockWithBiometrics(copy: copy);
        await Future<void>.delayed(Duration.zero);
        verify(() => datasource.getUnlockAccount()).called(1);
        void failAccount() => account.completeError(
          DioException(
            requestOptions: RequestOptions(path: '/api/account'),
            type: DioExceptionType.connectionTimeout,
          ),
        );
        if (accountFailsFirst) {
          failAccount();
          await Future<void>.delayed(Duration.zero);
          expect(cubit.state, isA<UnlockLoading>());
        }
        prompt.completeError(
          const BiometricAuthException(BiometricAuthFailureReason.canceled),
        );
        await unlock.timeout(const Duration(seconds: 1));
        expect(
          cubit.state,
          isA<UnlockFailed>().having(
            (state) => state.error,
            'error',
            isA<BiometricAuthFailedException>(),
          ),
        );
        if (!accountFailsFirst) failAccount();
        await Future<void>.delayed(Duration.zero);
        verifyNever(
          () => crypto.decryptWithMasterKey(
            masterKey: any(named: 'masterKey'),
            encryptedPrivateKeyBase64: any(named: 'encryptedPrivateKeyBase64'),
          ),
        );
        await cubit.close();
      },
    );
  }

  for (final closeCubit in [true, false]) {
    test(
      '${closeCubit ? 'disposed' : 'cleared'} unlock wipes keys after delayed KDF',
      () async {
        stubPasswordUnlockSuccess();
        stubEnrollmentReady();
        final entered = Completer<void>();
        final release = Completer<void>();
        final mk = testMasterKey(42);
        final pk = testMemberPrivateKey(43);
        when(
          () => crypto.deriveAndDecrypt(
            masterPassword: any(named: 'masterPassword'),
            accountId: any(named: 'accountId'),
            kdf: any(named: 'kdf'),
            encryptedPrivateKeyBase64: any(named: 'encryptedPrivateKeyBase64'),
            accountSecret: any(named: 'accountSecret'),
          ),
        ).thenAnswer((_) async {
          entered.complete();
          await release.future;
          return UnlockResult(masterKey: mk, privateKey: pk);
        });
        final cubit = buildCubit();
        final unlocking = cubit.unlock('dummy');
        await entered.future;
        if (closeCubit) {
          await cubit.close();
        } else {
          when(() => keyStore.generation).thenReturn(1);
        }
        release.complete();
        await unlocking;
        verifyNever(
          () => keyStore.enroll(
            any(),
            any(),
            expectedGeneration: any(named: 'expectedGeneration'),
          ),
        );
        expect(mk.isDisposed, isTrue);
        expect(pk.isDisposed, isTrue);
        if (!closeCubit) await cubit.close();
      },
    );
  }
  for (final phase in ['read', 'account', 'decrypt']) {
    test(
      'biometric cleanup during $phase denies late success and wipes keys',
      () async {
        final entered = Completer<void>();
        final release = Completer<void>();
        final recovered = Uint8List.fromList(List.filled(32, 41));
        core.SecretKeyHandle? resultMK;
        final resultPK = testMemberPrivateKey(43);
        Future<void> pause(String stage) async {
          if (stage == phase) {
            entered.complete();
            await release.future;
          }
        }

        when(() => keyStore.unlockKey(any())).thenAnswer((_) async {
          await pause('read');
          return recovered;
        });
        when(() => datasource.getUnlockAccount()).thenAnswer((_) async {
          await pause('account');
          return accountResponse;
        });
        when(
          () => crypto.decryptWithMasterKey(
            masterKey: any(named: 'masterKey'),
            encryptedPrivateKeyBase64: any(named: 'encryptedPrivateKeyBase64'),
          ),
        ).thenAnswer((call) async {
          await pause('decrypt');
          final result = _sameMasterKey(call, resultPK);
          resultMK = result.masterKey;
          return result;
        });
        final cubit = buildCubit();
        final operation = cubit.unlockWithBiometrics(copy: copy);
        await entered.future;
        when(() => keyStore.generation).thenReturn(1);
        release.complete();
        await operation;
        expect(cubit.state, isNot(isA<UnlockSuccess>()));
        expect(recovered, everyElement(0));
        if (phase == 'decrypt') {
          expect(resultMK?.isDisposed, isTrue);
          expect(resultPK.isDisposed, isTrue);
        }
        await cubit.close();
      },
    );
  }
  for (final failure in ['none', 'unwrap', 'migration']) {
    test(
      'legacy biometric migration is committed only after verified unwrap: $failure',
      () async {
        final migrating = _MigratingKeyStore();
        keyStore = migrating;
        final events = <String>[];
        final recovered = Uint8List.fromList(List.filled(32, 21));
        core.SecretKeyHandle? resultMK;
        final resultPK = testMemberPrivateKey(23);
        when(() => migrating.generation).thenReturn(0);
        when(
          () => migrating.unlockKey(any()),
        ).thenAnswer((_) async => recovered);
        when(() => migrating.discardPendingMigration()).thenAnswer((_) async {
          events.add('discard');
        });
        when(
          () => migrating.commitVerifiedKey(
            any(),
            expectedGeneration: any(named: 'expectedGeneration'),
          ),
        ).thenAnswer((_) async {
          events.add('migrate');
          if (failure == 'migration') {
            throw const BiometricKeyCleanupException();
          }
        });
        when(
          () => datasource.getUnlockAccount(),
        ).thenAnswer((_) async => accountResponse);
        when(
          () => crypto.decryptWithMasterKey(
            masterKey: any(named: 'masterKey'),
            encryptedPrivateKeyBase64: any(named: 'encryptedPrivateKeyBase64'),
          ),
        ).thenAnswer((call) async {
          events.add('unwrap');
          if (failure == 'unwrap') throw const WrongMasterPasswordException();
          final result = _sameMasterKey(call, resultPK);
          resultMK = result.masterKey;
          return result;
        });
        final cubit = buildCubit();
        await cubit.unlockWithBiometrics(copy: copy);
        expect(
          events,
          failure == 'unwrap'
              ? ['unwrap', 'discard']
              : ['unwrap', 'migrate', 'discard'],
        );
        expect(
          cubit.state,
          failure == 'none' ? isA<UnlockSuccess>() : isA<UnlockFailed>(),
        );
        expect(recovered, everyElement(0));
        if (failure == 'migration') {
          expect(resultMK?.isDisposed, isTrue);
          expect(resultPK.isDisposed, isTrue);
        }
        await cubit.close();
      },
    );
  }
  for (final outcome in [
    'success',
    'wrong-password',
    'stale-request',
    'capture-invalid',
  ]) {
    test(
      'password request authorization follows successful crypto only: $outcome',
      () async {
        final events = <String>[];
        final mk = testMasterKey(31);
        final pk = testMemberPrivateKey(32);
        when(() => datasource.getUnlockAccount()).thenAnswer((_) async {
          events.add('account');
          return accountResponse;
        });
        when(
          () => crypto.deriveAndDecrypt(
            masterPassword: any(named: 'masterPassword'),
            accountId: any(named: 'accountId'),
            kdf: any(named: 'kdf'),
            encryptedPrivateKeyBase64: any(named: 'encryptedPrivateKeyBase64'),
          ),
        ).thenAnswer((_) async {
          events.add('crypto');
          if (outcome == 'wrong-password') {
            throw const WrongMasterPasswordException();
          }
          return UnlockResult(masterKey: mk, privateKey: pk);
        });
        final cubit = UnlockCubit(
          datasource: datasource,
          cryptoService: crypto,
          keyStore: keyStore,
          defaultVaultProvisioner: defaultVaultProvisioner,
          captureRequestAuthorization: () {
            events.add('capture');
            if (outcome == 'capture-invalid') {
              throw StateError('Request ended');
            }
            return () async {
              events.add('authorize');
              if (outcome == 'stale-request') throw StateError('Request ended');
            };
          },
        );
        await cubit.unlock('synthetic');
        expect(
          events,
          outcome == 'capture-invalid'
              ? ['capture']
              : outcome == 'wrong-password'
              ? ['capture', 'account', 'crypto']
              : ['capture', 'account', 'crypto', 'authorize'],
        );
        expect(
          cubit.state,
          outcome == 'success' ? isA<UnlockSuccess>() : isA<UnlockFailed>(),
        );
        if (outcome == 'stale-request') {
          expect(mk.isDisposed, isTrue);
          expect(pk.isDisposed, isTrue);
        }
        await cubit.close();
      },
    );
  }
  group('UnlockCubit', () {
    test('initial state is UnlockInitial', () {
      final cubit = buildCubit();
      expect(cubit.state, isA<UnlockInitial>());
      cubit.close();
    });

    blocTest<UnlockCubit, UnlockState>(
      'password unlock fails before crypto when account setup is incomplete',
      build: () {
        when(
          () => datasource.getUnlockAccount(),
        ).thenAnswer((_) async => const AccountResponse(userId: 'account-id'));
        return buildCubit();
      },
      act: (cubit) => cubit.unlock('pw'),
      expect: () => [
        isA<UnlockLoading>(),
        isA<UnlockFailed>().having(
          (state) => state.error,
          'error',
          isA<UnsupportedIdentityKdfException>(),
        ),
      ],
      verify: (_) {
        verifyNever(
          () => crypto.deriveAndDecrypt(
            masterPassword: any(named: 'masterPassword'),
            accountId: any(named: 'accountId'),
            kdf: any(named: 'kdf'),
            encryptedPrivateKeyBase64: any(named: 'encryptedPrivateKeyBase64'),
            accountSecret: any(named: 'accountSecret'),
          ),
        );
      },
    );

    blocTest<UnlockCubit, UnlockState>(
      'password unlock succeeds without starting biometric enrollment',
      build: () {
        stubEnrollmentReady();
        stubPasswordUnlockSuccess();
        return buildCubit();
      },
      act: (cubit) => cubit.unlock('Correct Horse Battery 9!'),
      expect: () => [
        isA<UnlockLoading>().having(
          (s) => s.viaBiometrics,
          'biometric progress',
          false,
        ),
        isA<UnlockSuccess>()
            .having((s) => s.viaBiometrics, 'viaBiometrics', false)
            .having((s) => s.masterKey, 'masterKey', masterKey)
            .having((s) => s.privateKey, 'privateKey', privateKey),
      ],
      verify: (_) {
        verifyNever(
          () => keyStore.enroll(
            any(),
            any(),
            expectedGeneration: any(named: 'expectedGeneration'),
          ),
        );
      },
    );

    blocTest<UnlockCubit, UnlockState>(
      'unlock provisions a pending default vault before exposing keys',
      build: () {
        stubPasswordUnlockSuccess();
        when(
          () => defaultVaultProvisioner.isRequired,
        ).thenAnswer((_) async => true);
        when(
          () => defaultVaultProvisioner.ensureFromPrivateKey(
            privateKey: any(named: 'privateKey'),
            name: any(named: 'name'),
          ),
        ).thenAnswer((_) async {});
        return buildCubit();
      },
      act: (cubit) => cubit.unlock('pw', defaultVaultName: 'Personal'),
      expect: () => [isA<UnlockLoading>(), isA<UnlockSuccess>()],
      verify: (_) {
        verify(
          () => defaultVaultProvisioner.ensureFromPrivateKey(
            privateKey: privateKey,
            name: 'Personal',
          ),
        ).called(1);
      },
    );

    test(
      'unlock keeps a known pending vault retry and zeroes dropped keys',
      () async {
        final droppedMasterKey = testMasterKey(0xCC);
        final droppedPrivateKey = testMemberPrivateKey(0xDD);
        when(
          () => datasource.getUnlockAccount(),
        ).thenAnswer((_) async => accountResponse);
        when(
          () => crypto.deriveAndDecrypt(
            masterPassword: any(named: 'masterPassword'),
            accountId: any(named: 'accountId'),
            kdf: any(named: 'kdf'),
            encryptedPrivateKeyBase64: any(named: 'encryptedPrivateKeyBase64'),
            accountSecret: any(named: 'accountSecret'),
          ),
        ).thenAnswer(
          (_) async => UnlockResult(
            masterKey: droppedMasterKey,
            privateKey: droppedPrivateKey,
          ),
        );
        when(
          () => defaultVaultProvisioner.isRequired,
        ).thenAnswer((_) async => true);
        when(
          () => defaultVaultProvisioner.ensureFromPrivateKey(
            privateKey: any(named: 'privateKey'),
            name: any(named: 'name'),
          ),
        ).thenThrow(Exception('backend unavailable'));
        final cubit = buildCubit();

        await cubit.unlock('pw', defaultVaultName: 'Personal');

        expect(cubit.state, isA<UnlockFailed>());
        expect(droppedMasterKey.isDisposed, isTrue);
        expect(droppedPrivateKey.isDisposed, isTrue);
        await cubit.close();
      },
    );

    blocTest<UnlockCubit, UnlockState>(
      'unlock purges the legacy raw MK even when the device cannot store a '
      'biometric key during the upgrade path',
      build: () {
        when(() => keyStore.isEnrolled()).thenAnswer((_) async => false);
        when(() => keyStore.canStore()).thenAnswer((_) async => false);
        stubPasswordUnlockSuccess();
        return buildCubit();
      },
      act: (cubit) => cubit.unlock('pw'),
      expect: () => [isA<UnlockLoading>(), isA<UnlockSuccess>()],
      verify: (_) {
        verify(() => keyStore.purgeLegacyRawKey()).called(1);
        verifyNever(
          () => keyStore.enroll(
            any(),
            any(),
            expectedGeneration: any(named: 'expectedGeneration'),
          ),
        );
      },
    );

    blocTest<UnlockCubit, UnlockState>(
      'unlock emits [Loading, Failed] on wrong master password',
      build: () {
        when(
          () => datasource.getUnlockAccount(),
        ).thenAnswer((_) async => accountResponse);
        when(
          () => crypto.deriveAndDecrypt(
            masterPassword: any(named: 'masterPassword'),
            accountId: any(named: 'accountId'),
            kdf: any(named: 'kdf'),
            encryptedPrivateKeyBase64: any(named: 'encryptedPrivateKeyBase64'),
            accountSecret: any(named: 'accountSecret'),
          ),
        ).thenThrow(const WrongMasterPasswordException());
        return buildCubit();
      },
      act: (cubit) => cubit.unlock('wrong'),
      expect: () => [
        isA<UnlockLoading>(),
        isA<UnlockFailed>().having(
          (s) => s.error,
          'error',
          isA<WrongMasterPasswordException>(),
        ),
      ],
      verify: (_) {
        verifyNever(
          () => keyStore.enroll(
            any(),
            any(),
            expectedGeneration: any(named: 'expectedGeneration'),
          ),
        );
      },
    );

    blocTest<UnlockCubit, UnlockState>(
      'unlock emits Failed(SessionExpiredException) on a 401 from getAccount',
      build: () {
        when(() => datasource.getUnlockAccount()).thenThrow(
          DioException(
            requestOptions: RequestOptions(path: '/api/account'),
            response: Response<dynamic>(
              requestOptions: RequestOptions(path: '/api/account'),
              statusCode: 401,
            ),
          ),
        );
        return buildCubit();
      },
      act: (cubit) => cubit.unlock('pw'),
      expect: () => [
        isA<UnlockLoading>(),
        isA<UnlockFailed>().having(
          (s) => s.error,
          'error',
          isA<SessionExpiredException>(),
        ),
      ],
      verify: (_) {
        verifyNever(
          () => keyStore.enroll(
            any(),
            any(),
            expectedGeneration: any(named: 'expectedGeneration'),
          ),
        );
      },
    );

    blocTest<UnlockCubit, UnlockState>(
      'unlock is a no-op on empty password',
      build: buildCubit,
      act: (cubit) => cubit.unlock(''),
      expect: () => const <UnlockState>[],
      verify: (_) {
        verifyNever(() => datasource.getUnlockAccount());
      },
    );

    blocTest<UnlockCubit, UnlockState>(
      'unlockWithBiometrics emits Failed when no MK is enrolled',
      build: () {
        when(() => keyStore.unlockKey(any())).thenAnswer((_) async => null);
        return buildCubit();
      },
      act: (cubit) => cubit.unlockWithBiometrics(copy: copy),
      expect: () => [
        isA<UnlockLoading>(),
        isA<UnlockFailed>().having(
          (s) => s.error,
          'error',
          isA<BiometricKeyMissingException>(),
        ),
      ],
    );

    blocTest<UnlockCubit, UnlockState>(
      'unlockWithBiometrics emits Failed when the OS auth is cancelled',
      build: () {
        when(() => keyStore.unlockKey(any())).thenThrow(
          const BiometricAuthException(BiometricAuthFailureReason.canceled),
        );
        return buildCubit();
      },
      act: (cubit) => cubit.unlockWithBiometrics(copy: copy),
      expect: () => [
        isA<UnlockLoading>(),
        isA<UnlockFailed>().having(
          (s) => s.error,
          'error',
          isA<BiometricAuthFailedException>(),
        ),
      ],
    );

    blocTest<UnlockCubit, UnlockState>(
      'unlockWithBiometrics maps an unavailable enclave to key-missing',
      build: () {
        when(() => keyStore.unlockKey(any())).thenThrow(
          const BiometricAuthException(BiometricAuthFailureReason.unavailable),
        );
        return buildCubit();
      },
      act: (cubit) => cubit.unlockWithBiometrics(copy: copy),
      expect: () => [
        isA<UnlockLoading>(),
        isA<UnlockFailed>().having(
          (s) => s.error,
          'error',
          isA<BiometricKeyMissingException>(),
        ),
      ],
    );

    blocTest<UnlockCubit, UnlockState>(
      'unlockWithBiometrics emits Success with viaBiometrics=true on happy path',
      build: () {
        when(
          () => keyStore.unlockKey(any()),
        ).thenAnswer((_) async => Uint8List.fromList(List.filled(32, 0xAA)));
        when(
          () => datasource.getUnlockAccount(),
        ).thenAnswer((_) async => accountResponse);
        when(
          () => crypto.decryptWithMasterKey(
            masterKey: any(named: 'masterKey'),
            encryptedPrivateKeyBase64: any(named: 'encryptedPrivateKeyBase64'),
          ),
        ).thenAnswer((call) async => _sameMasterKey(call, privateKey));
        return buildCubit();
      },
      act: (cubit) => cubit.unlockWithBiometrics(copy: copy),
      expect: () => [
        isA<UnlockLoading>().having(
          (s) => s.viaBiometrics,
          'biometric progress',
          true,
        ),
        isA<UnlockSuccess>()
            .having((s) => s.viaBiometrics, 'viaBiometrics', true)
            .having((s) => s.privateKey, 'privateKey', privateKey),
      ],
    );
  });
  for (final outcome in ['success', 'request-ended', 'locked', 'disposed']) {
    test('async request binding precedes account crypto: $outcome', () async {
      final binding = Completer<Future<void> Function()?>();
      final events = <String>[];
      when(() => datasource.getUnlockAccount()).thenAnswer((_) async {
        events.add('account');
        return accountResponse;
      });
      when(
        () => crypto.deriveAndDecrypt(
          masterPassword: any(named: 'masterPassword'),
          accountId: any(named: 'accountId'),
          kdf: any(named: 'kdf'),
          encryptedPrivateKeyBase64: any(named: 'encryptedPrivateKeyBase64'),
        ),
      ).thenAnswer((_) async {
        events.add('crypto');
        return UnlockResult(
          masterKey: testMasterKey(),
          privateKey: testMemberPrivateKeyFrom(Uint8List(32)),
        );
      });
      final cubit = UnlockCubit(
        datasource: datasource,
        cryptoService: crypto,
        keyStore: keyStore,
        defaultVaultProvisioner: defaultVaultProvisioner,
        captureRequestAuthorization: () => binding.future,
      );
      final unlocking = cubit.unlock('synthetic');
      await Future<void>.delayed(Duration.zero);
      expect(events, isEmpty);
      if (outcome == 'locked') when(() => keyStore.generation).thenReturn(1);
      if (outcome == 'disposed') await cubit.close();
      if (outcome == 'request-ended') {
        binding.completeError(StateError('Request ended'));
      } else {
        binding.complete(() async => events.add('authorize'));
      }
      await unlocking;
      expect(
        events,
        outcome == 'success' ? ['account', 'crypto', 'authorize'] : isEmpty,
      );
      if (outcome == 'success') expect(cubit.state, isA<UnlockSuccess>());
      if (outcome == 'request-ended') expect(cubit.state, isA<UnlockFailed>());
      if (!cubit.isClosed) await cubit.close();
    });
  }
}

/// Mirrors `decryptWithMasterKey`, which moves the caller's handle into the
/// result instead of copying it.
UnlockResult _sameMasterKey(Invocation call, core.SecretKeyHandle privateKey) =>
    UnlockResult(
      masterKey: call.namedArguments[#masterKey] as core.SecretKeyHandle,
      privateKey: privateKey,
    );
