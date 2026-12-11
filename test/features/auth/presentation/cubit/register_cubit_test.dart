import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/storage/account_secret_store.dart';
import 'package:mobile_palladin/core/storage/secure_token_storage.dart';
import 'package:mobile_palladin/features/auth/data/datasources/password_auth_remote_datasource.dart';
import 'package:mobile_palladin/features/auth/data/models/password_session_model.dart';
import 'package:mobile_palladin/features/auth/data/models/register_request.dart';
import 'package:mobile_palladin/features/auth/data/services/password_auth_crypto_service.dart';
import 'package:mobile_palladin/features/auth/presentation/cubit/register_cubit.dart';
import 'package:mobile_palladin/features/unlock/data/datasources/account_remote_datasource.dart';
import 'package:mobile_palladin/features/unlock/data/models/account_response.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../support/vector_helpers.dart';

class _Datasource extends Mock implements PasswordAuthRemoteDatasource {}

class _Crypto extends Mock implements PasswordAuthCryptoService {}

class _Tokens extends Mock implements SecureTokenStorage {}

class _Secrets extends Mock implements AccountSecretStore {}

class _Accounts extends Mock implements AccountRemoteDatasource {}

const _accountId = '00112233-4455-4677-8899-aabbccddeeff';

void main() {
  setUpAll(() {
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(
      RegisterRequest(
        accountId: _accountId,
        email: 'member@example.invalid',
        displayName: 'member',
        preferredLanguage: 'en',
        authCredential: '',
        kdfSalt: Uint8List(0),
        recoverySalt: Uint8List(0),
        publicKey: Uint8List(0),
        encryptedPrivateKey: Uint8List(0),
        encryptedPrivateKeyByRecovery: Uint8List(0),
      ),
    );
  });

  test(
    'a registered account reaches the Emergency Kit when storing the Secret Key fails',
    () async {
      final datasource = _Datasource();
      final crypto = _Crypto();
      final tokens = _Tokens();
      final secrets = _Secrets();
      final accounts = _Accounts();
      when(accounts.getAccount).thenAnswer(
        (_) async =>
            const AccountResponse(userId: _accountId, memberKeyVersion: 3),
      );
      final secret = Uint8List.fromList(List.filled(32, 4));
      when(
        () => crypto.buildRegistrationMaterial(
          password: any(named: 'password'),
          recoveryMnemonic: any(named: 'recoveryMnemonic'),
        ),
      ).thenAnswer(
        (_) async => RegistrationCryptoMaterial(
          accountId: _accountId,
          authCredential: 'credential',
          kdfSalt: Uint8List(16),
          recoverySalt: Uint8List(16),
          publicKey: Uint8List(1216),
          encryptedPrivateKey: Uint8List(72),
          encryptedPrivateKeyByRecovery: Uint8List(72),
          masterKey: testMasterKey(1),
          privateKey: testMemberPrivateKeyFrom(
            Uint8List.fromList(List.filled(32, 2)),
          ),
          accountSecret: secret,
        ),
      );
      when(() => datasource.register(any())).thenAnswer(
        (_) async => const PasswordSessionModel(
          accessToken: 'access',
          refreshToken: 'refresh',
          userId: _accountId,
          isOnboarded: true,
          emailVerified: false,
        ),
      );
      when(
        () => tokens.saveTokens(
          accessToken: any(named: 'accessToken'),
          refreshToken: any(named: 'refreshToken'),
          userId: any(named: 'userId'),
          isOnboarded: any(named: 'isOnboarded'),
        ),
      ).thenAnswer((_) async {});
      when(() => tokens.setAuthProvider(any())).thenAnswer((_) async {});
      when(
        () => tokens.setDefaultVaultProvisioned(any()),
      ).thenAnswer((_) async {});
      when(
        () => secrets.write(any(), any()),
      ).thenThrow(Exception('keychain unavailable'));
      final cubit = RegisterCubit(
        datasource: datasource,
        cryptoService: crypto,
        tokenStorage: tokens,
        accountSecrets: secrets,
        accountDatasource: accounts,
      );

      await cubit.submitCredentials(
        email: 'member@example.invalid',
        password: 'correct horse battery staple',
      );
      await cubit.completeRegistration(preferredLanguage: 'en');

      expect(cubit.state.step, RegisterStep.emergencyKit);
      expect(cubit.state.error, isNull);
      expect(cubit.emergencyKitSecret, List.filled(32, 4));
      cubit.acknowledgeEmergencyKit();
      expect(cubit.state.unlockKeys?.memberKeyVersion, 3);
      await cubit.close();
      expect(secret, everyElement(0));
    },
  );
}
